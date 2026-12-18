"""Local webcam emotion detector -> real-time MIDI -> SuperCollider.

Captures frames from your local webcam with OpenCV, averages DeepFace
(`emotion`, `age`, `gender`) over 5 frames, and whenever your mood changes,
streams the matching `.mid` file from `mood_midi/assets/` directly over a
MIDI port (`mido` + `python-rtmidi`) to SuperCollider (`audio_visual/music.scd`).

No Google Colab, no browser JavaScript, and no OSC song chunks — pure MIDI
note_on / note_off routed to SuperCollider's 4 channels (0=Sub, 1=Pad,
2=Lead, 9=Percussion) with smooth S-curve fade-out -> reverb bridge -> fade-in
transitions.

Controls (in preview window):
  - `r`         : restart / replay current mood MIDI
  - `q` / `Esc` : stop camera, release all MIDI notes, and exit cleanly

Run:
    .venv\\Scripts\\python.exe mood_midi\\webcam_mood_local.py
    .venv\\Scripts\\python.exe mood_midi\\webcam_mood_local.py --midi-port "loopMIDI"
"""

import argparse
import ctypes
import math
import os
import random
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path

import cv2
import mido
import numpy as np
import pretty_midi
from deepface import DeepFace
from pythonosc.udp_client import SimpleUDPClient

SCRIPT_DIR = Path(__file__).resolve().parent
DEFAULT_MIDI_DIR = SCRIPT_DIR / "assets"
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from mood_mmt_generator import emotion_codes  # noqa: E402


@dataclass(frozen=True)
class StaticMood:
    name: str
    midi_filename: str
    label: str
    valence: float
    arousal: float
    focus: float
    faa: float
    tbr: float
    delta: float
    theta: float
    alpha: float
    beta: float
    gamma: float


STATIC_MOODS: dict[str, StaticMood] = {
    "happy": StaticMood(
        "happy", "happy.mid", "POSITIVE",
        valence=0.90, arousal=0.75, focus=0.65, faa=0.65, tbr=0.30,
        delta=0.15, theta=0.20, alpha=0.75, beta=0.65, gamma=0.45,
    ),
    "sad": StaticMood(
        "sad", "sad.mid", "NEGATIVE",
        valence=0.15, arousal=0.22, focus=0.25, faa=-0.55, tbr=0.82,
        delta=0.60, theta=0.75, alpha=0.35, beta=0.20, gamma=0.10,
    ),
    "angry": StaticMood(
        "angry", "angry.mid", "NEGATIVE",
        valence=0.08, arousal=0.95, focus=0.80, faa=-0.75, tbr=0.25,
        delta=0.25, theta=0.65, alpha=0.20, beta=0.90, gamma=0.85,
    ),
    "fear": StaticMood(
        "fear", "fear.mid", "NEGATIVE",
        valence=0.18, arousal=0.82, focus=0.72, faa=-0.45, tbr=0.45,
        delta=0.35, theta=0.60, alpha=0.25, beta=0.75, gamma=0.75,
    ),
    "neutral": StaticMood(
        "neutral", "neutral.mid", "NEUTRAL",
        valence=0.50, arousal=0.42, focus=0.50, faa=0.00, tbr=0.50,
        delta=0.30, theta=0.35, alpha=0.60, beta=0.40, gamma=0.20,
    ),
    "disgust": StaticMood(
        "disgust", "disgust.mid", "NEGATIVE",
        valence=0.20, arousal=0.52, focus=0.35, faa=-0.50, tbr=0.75,
        delta=0.55, theta=0.80, alpha=0.30, beta=0.45, gamma=0.30,
    ),
    "surprise": StaticMood(
        "surprise", "surprise.mid", "POSITIVE",
        valence=0.82, arousal=0.92, focus=0.85, faa=0.55, tbr=0.25,
        delta=0.15, theta=0.25, alpha=0.70, beta=0.85, gamma=0.80,
    ),
}

MOOD_ORDER = ["happy", "sad", "angry", "fear", "neutral", "disgust", "surprise"]

OSC_NUMERIC_FIELDS = (
    ("delta", "/eeg/bands/delta"),
    ("theta", "/eeg/bands/theta"),
    ("alpha", "/eeg/bands/alpha"),
    ("beta", "/eeg/bands/beta"),
    ("gamma", "/eeg/bands/gamma"),
    ("faa", "/eeg/indices/faa"),
    ("tbr", "/eeg/indices/tbr"),
    ("focus", "/eeg/states/focus"),
    ("valence", "/eeg/states/valence"),
    ("arousal", "/eeg/states/arousal"),
)


def s_curve(p: float) -> float:
    """Cosine ease-in-out S-curve mapping p in [0, 1] -> [0, 1]."""
    p = max(0.0, min(1.0, float(p)))
    return 0.5 * (1.0 - math.cos(math.pi * p))


def map_instrument_to_sc_channel(inst: pretty_midi.Instrument, pitch: int) -> int:
    """Map GM instruments onto the 4 channels in audio_visual/music.scd (0=Sub, 1=Pad, 2=Lead, 9=Perc)."""
    if inst.is_drum:
        return 9
    prog = int(inst.program)
    if prog in range(32, 40) or prog == 43 or pitch < 45:
        return 0
    if prog in range(16, 24) or prog in range(40, 56) or prog in range(88, 104):
        return 1
    if prog in range(0, 8):
        return 1 if pitch < 64 else 2
    return 2


def load_midi_events(midi_path: Path) -> tuple[list[tuple[float, int, int, int, int]], float]:
    """Extract sorted real-time (time_sec, is_note_on, chan, pitch, vel) events from a MIDI file."""
    pm = pretty_midi.PrettyMIDI(str(midi_path))
    events: list[tuple[float, int, int, int, int]] = []
    for inst in pm.instruments:
        for note in inst.notes:
            pitch = max(0, min(127, int(note.pitch)))
            vel = max(1, min(127, int(note.velocity)))
            chan = map_instrument_to_sc_channel(inst, pitch)
            start = max(0.0, float(note.start))
            end = max(start + 0.02, float(note.end))
            events.append((start, 1, chan, pitch, vel))
            if chan != 9:
                events.append((end, 0, chan, pitch, 0))
    events.sort(key=lambda e: (e[0], e[1]))
    return events, max(0.5, float(pm.get_end_time()))


def list_mood_midi_files(mood_name: str, midi_dir: Path) -> list[Path]:
    """Return all available MIDI files for `mood_name` in deterministic order."""
    candidates: list[Path] = []
    direct = midi_dir / STATIC_MOODS[mood_name].midi_filename
    if direct.exists():
        candidates.append(direct)
    bank_dir = midi_dir / "mood_bank"
    if bank_dir.exists():
        candidates.extend(sorted(bank_dir.glob(f"{mood_name}_*.mid")))

    if not candidates:
        raise FileNotFoundError(
            f"No MIDI file found for '{mood_name}' ({direct} or mood_bank/{mood_name}_*.mid)"
        )
    return candidates


def pick_preferred_midi_port(outputs: list[str]) -> str | None:
    """Prefer virtual loopback MIDI ports (loopMIDI, LoopBe, IAC) over Windows GS Wavetable."""
    for kw in ("loopmidi", "loopbe", "iac", "supercollider", "virtual", "midiyoke"):
        for name in outputs:
            if kw in name.lower():
                return name
    non_gs = [n for n in outputs if "microsoft gs wavetable" not in n.lower()]
    if non_gs:
        return non_gs[0]
    return outputs[0] if outputs else None


class MIDIStreamerThread:
    """Streams mood MIDI files in real time with smooth fade-out -> reverb bridge -> fade-in transitions."""

    def __init__(
        self,
        midi_dir: Path,
        sc_ip: str = "127.0.0.1",
        sc_port: int = 57120,
        transition_sec: float = 3.0,
        on_status=None,
    ):
        self.midi_dir = midi_dir
        self.osc = SimpleUDPClient(sc_ip, sc_port)
        self.on_status = on_status

        self._lock = threading.Lock()
        self._midi_out = None
        self._port_name: str | None = None
        self._active_notes: set[tuple[int, int]] = set()
        self._send_static_eeg: bool = False
        self._transition_sec: float = max(0.0, float(transition_sec))

        self._desired_mood: str | None = None
        self._desired_file: Path | None = None
        self._request_seq: int = 0
        self._mood_track_idx: dict[str, int] = {}
        self._playing: bool = False
        self._wake = threading.Event()
        self._shutdown = threading.Event()
        self._cache: dict[str, tuple[list[tuple[float, int, int, int, int]], float]] = {}

        self._osc_current: dict[str, float] | None = None
        self._osc_start: dict[str, float] | None = None
        self._osc_target: dict[str, float] | None = None
        self._osc_target_label: str = "NEU"
        self._osc_morph_t0: float = 0.0
        self._osc_morph_dur: float = 0.0
        self._osc_morph_active: bool = False

        self._thread = threading.Thread(target=self._run, daemon=True)
        self._osc_thread = threading.Thread(target=self._osc_morph_loop, daemon=True)
        self._thread.start()
        self._osc_thread.start()

    def set_send_static_eeg(self, enabled: bool) -> None:
        with self._lock:
            self._send_static_eeg = enabled
            if not enabled:
                self._osc_morph_active = False

    def open_midi_port(self, port_name: str) -> None:
        with self._lock:
            self._all_notes_off_locked()
            if self._midi_out is not None:
                try:
                    self._midi_out.close()
                except Exception:
                    pass
                self._midi_out = None
            self._midi_out = mido.open_output(port_name)
            self._port_name = port_name

    def play_mood(self, mood_name: str) -> None:
        with self._lock:
            self._desired_mood = mood_name
            self._desired_file = None
            self._request_seq += 1
            self._playing = True
        self._wake.set()

    def play_file(self, mood_name: str, midi_path: Path) -> None:
        """Smoothly transition to a specific MIDI file (e.g. freshly generated on Colab GPU)."""
        with self._lock:
            self._desired_mood = mood_name
            self._desired_file = Path(midi_path)
            self._request_seq += 1
            self._playing = True
        self._wake.set()

    def stop(self) -> None:
        with self._lock:
            self._playing = False
            self._desired_mood = None
            self._desired_file = None
            self._request_seq += 1
            self._osc_morph_active = False
            self._all_notes_off_locked()
        self._wake.set()

    def shutdown(self) -> None:
        self._shutdown.set()
        self._wake.set()
        self._thread.join(timeout=2.0)
        self._osc_thread.join(timeout=1.0)
        with self._lock:
            self._all_notes_off_locked()
            if self._midi_out is not None:
                try:
                    self._midi_out.close()
                except Exception:
                    pass
                self._midi_out = None

    @staticmethod
    def _mood_to_osc_dict(mood: StaticMood) -> dict[str, float]:
        return {field: float(getattr(mood, field)) for field, _ in OSC_NUMERIC_FIELDS}

    def _emit_osc_dict(self, vals: dict[str, float], label: str | None = None) -> None:
        self.osc.send_message("/eeg/status/quality", 1.0)
        for field, addr in OSC_NUMERIC_FIELDS:
            self.osc.send_message(addr, float(vals[field]))
        if label is not None:
            self.osc.send_message("/eeg/label", label)

    def _start_osc_morph_locked(self, mood: StaticMood, dur_sec: float) -> None:
        if not self._send_static_eeg:
            return
        target = self._mood_to_osc_dict(mood)
        if self._osc_current is None or dur_sec <= 0.05:
            self._osc_current = dict(target)
            self._osc_morph_active = False
            self._emit_osc_dict(target, label=mood.label)
            return
        self._osc_start = dict(self._osc_current)
        self._osc_target = target
        self._osc_target_label = mood.label
        self._osc_morph_t0 = time.perf_counter()
        self._osc_morph_dur = dur_sec
        self._osc_morph_active = True

    def _osc_morph_loop(self) -> None:
        while not self._shutdown.is_set():
            vals_to_send = None
            label_to_send = None
            with self._lock:
                if (
                    self._send_static_eeg
                    and self._osc_morph_active
                    and self._osc_start is not None
                    and self._osc_target is not None
                ):
                    elapsed = time.perf_counter() - self._osc_morph_t0
                    p = min(1.0, elapsed / max(0.05, self._osc_morph_dur))
                    w = s_curve(p)
                    interp = {
                        field: self._osc_start[field] + (self._osc_target[field] - self._osc_start[field]) * w
                        for field, _ in OSC_NUMERIC_FIELDS
                    }
                    self._osc_current = interp
                    vals_to_send = interp
                    if p >= 0.5:
                        label_to_send = self._osc_target_label
                    if p >= 1.0:
                        self._osc_morph_active = False

            if vals_to_send is not None:
                try:
                    self._emit_osc_dict(vals_to_send, label=label_to_send)
                except Exception:
                    pass
            time.sleep(0.05)

    def _release_notes_gracefully(self, staggered: bool = True) -> None:
        with self._lock:
            if self._midi_out is None:
                self._active_notes.clear()
                return
            if not staggered:
                self._all_notes_off_locked()
                return
            non_pad = [(c, p) for (c, p) in list(self._active_notes) if c != 1]
            for chan, pitch in non_pad:
                try:
                    self._midi_out.send(mido.Message("note_off", channel=chan, note=pitch, velocity=0))
                except Exception:
                    pass
                self._active_notes.discard((chan, pitch))

        if not self._shutdown.is_set():
            time.sleep(0.12)

        with self._lock:
            self._all_notes_off_locked()

    def _all_notes_off_locked(self) -> None:
        if self._midi_out is not None:
            for chan, pitch in list(self._active_notes):
                try:
                    self._midi_out.send(mido.Message("note_off", channel=chan, note=pitch, velocity=0))
                except Exception:
                    pass
        self._active_notes.clear()

    def _get_cached_midi(self, mood_name: str, explicit_path: Path | None = None):
        if explicit_path is not None:
            path = explicit_path
        else:
            files = list_mood_midi_files(mood_name, self.midi_dir)
            idx = self._mood_track_idx.get(mood_name, 0) % len(files)
            path = files[idx]
            self._mood_track_idx[mood_name] = (idx + 1) % len(files)

        key = str(path.resolve())
        if key not in self._cache:
            events, dur = load_midi_events(path)
            self._cache[key] = (events, dur)
        events, dur = self._cache[key]
        return path, events, dur

    def _notify(self, mood: str | None, filename: str, notes_sent: int, text: str) -> None:
        if self.on_status:
            self.on_status(mood, filename, notes_sent, text)

    def _run(self) -> None:
        pending_fade_in_sec = 0.0

        while not self._shutdown.is_set():
            with self._lock:
                playing = self._playing
                mood_name = self._desired_mood
                explicit_file = self._desired_file
                active_seq = self._request_seq
                has_port = self._midi_out is not None
                trans_sec = self._transition_sec

            if not playing or not mood_name:
                pending_fade_in_sec = 0.0
                self._wake.clear()
                self._wake.wait(timeout=0.2)
                continue

            if not has_port:
                self._notify(mood_name, "-", 0, "No MIDI output port open.")
                with self._lock:
                    self._playing = False
                continue

            self._wake.clear()

            try:
                midi_path, events, file_dur = self._get_cached_midi(mood_name, explicit_file)
            except Exception as exc:
                self._notify(mood_name, "-", 0, f"Error: {exc}")
                with self._lock:
                    self._playing = False
                continue

            mood = STATIC_MOODS[mood_name]
            with self._lock:
                self._all_notes_off_locked()
                if self._send_static_eeg and not self._osc_morph_active:
                    self._start_osc_morph_locked(mood, dur_sec=pending_fade_in_sec if pending_fade_in_sec > 0 else 0.0)

            fade_in_dur = pending_fade_in_sec
            fade_in_start = time.perf_counter()
            pending_fade_in_sec = 0.0

            fade_out_start: float | None = None
            fade_out_dur: float = 0.0
            bridge_sec: float = 0.0
            next_fade_in: float = 0.0

            notes_sent = 0
            status_tag = f"Fade-in ({fade_in_dur:.1f}s)..." if fade_in_dur > 0.05 else f"MIDI active ({file_dur:.1f}s)"
            self._notify(mood_name, midi_path.name, notes_sent, status_tag)

            while not self._shutdown.is_set():
                with self._lock:
                    if not self._playing or self._midi_out is None:
                        break
                    if self._request_seq != active_seq and fade_out_start is None:
                        trans_sec = self._transition_sec
                        if trans_sec <= 0.05:
                            break
                        fade_out_start = time.perf_counter()
                        fade_out_dur = trans_sec * 0.45
                        bridge_sec = min(0.55, trans_sec * 0.15)
                        next_fade_in = trans_sec * 0.40
                        if self._desired_mood in STATIC_MOODS:
                            self._start_osc_morph_locked(STATIC_MOODS[self._desired_mood], dur_sec=trans_sec)

                loop_start = time.perf_counter()
                hard_stop = False
                fade_done = False

                for ev_time, is_on, chan, pitch, vel in events:
                    target_t = loop_start + ev_time
                    while True:
                        if self._shutdown.is_set():
                            hard_stop = True
                            break

                        with self._lock:
                            still_playing = self._playing and self._midi_out is not None
                            desired = self._desired_mood
                            cur_seq = self._request_seq
                            trans_sec = self._transition_sec

                        if not still_playing:
                            hard_stop = True
                            break

                        if cur_seq != active_seq and fade_out_start is None:
                            self._wake.clear()
                            if trans_sec <= 0.05:
                                hard_stop = True
                                break
                            fade_out_start = time.perf_counter()
                            fade_out_dur = trans_sec * 0.45
                            bridge_sec = min(0.55, trans_sec * 0.15)
                            next_fade_in = trans_sec * 0.40
                            with self._lock:
                                if desired in STATIC_MOODS:
                                    self._start_osc_morph_locked(STATIC_MOODS[desired], dur_sec=trans_sec)
                            self._notify(
                                mood_name,
                                midi_path.name,
                                notes_sent,
                                f"Transition -> {(desired or '').upper()} ({trans_sec:.1f}s)...",
                            )
                        elif cur_seq != active_seq and self._wake.is_set():
                            self._wake.clear()
                            with self._lock:
                                if desired in STATIC_MOODS:
                                    self._start_osc_morph_locked(STATIC_MOODS[desired], dur_sec=max(0.5, trans_sec))

                        if fade_out_start is not None:
                            if (time.perf_counter() - fade_out_start) >= fade_out_dur:
                                fade_done = True
                                break

                        rem = target_t - time.perf_counter()
                        if rem <= 0:
                            break
                        if fade_out_start is not None:
                            rem = min(rem, max(0.002, (fade_out_start + fade_out_dur) - time.perf_counter()))
                        self._wake.wait(timeout=min(rem, 0.005))

                    if hard_stop or fade_done:
                        break

                    now = time.perf_counter()
                    vel_gain = 1.0
                    drop_perc = False
                    if fade_out_start is not None:
                        p_out = min(1.0, (now - fade_out_start) / max(0.05, fade_out_dur))
                        vel_gain *= max(0.08, 1.0 - s_curve(p_out))
                        if p_out > 0.60:
                            drop_perc = True
                    elif fade_in_dur > 0.05:
                        p_in = min(1.0, (now - fade_in_start) / fade_in_dur)
                        vel_gain *= 0.18 + 0.82 * s_curve(p_in)

                    with self._lock:
                        if not self._playing or self._midi_out is None:
                            hard_stop = True
                            break
                        if is_on:
                            if drop_perc and chan == 9:
                                continue
                            scaled_vel = max(1, min(127, int(round(vel * vel_gain))))
                            self._midi_out.send(
                                mido.Message("note_on", channel=chan, note=pitch, velocity=scaled_vel)
                            )
                            if chan != 9:
                                self._active_notes.add((chan, pitch))
                            notes_sent += 1
                        else:
                            self._midi_out.send(
                                mido.Message("note_off", channel=chan, note=pitch, velocity=0)
                            )
                            self._active_notes.discard((chan, pitch))

                    if is_on and fade_out_start is None and (notes_sent == 1 or notes_sent % 5 == 0):
                        self._notify(mood_name, midi_path.name, notes_sent, f"MIDI active ({file_dur:.1f}s)")

                if hard_stop:
                    with self._lock:
                        self._all_notes_off_locked()
                    break

                if fade_done or fade_out_start is not None:
                    self._release_notes_gracefully(staggered=True)
                    bridge_end = time.perf_counter() + bridge_sec
                    while time.perf_counter() < bridge_end and not self._shutdown.is_set():
                        with self._lock:
                            if not self._playing:
                                break
                        time.sleep(0.02)
                    pending_fade_in_sec = next_fade_in
                    break

                # Track finished naturally: release notes and advance to the next file for this mood
                with self._lock:
                    self._all_notes_off_locked()
                break


def select_midi_port(requested: str | None) -> str:
    """Resolve the MIDI output port to use for SuperCollider."""
    outputs = mido.get_output_names()
    if not outputs:
        raise RuntimeError(
            "No MIDI output ports found. On Windows, open loopMIDI, create a virtual port, and retry."
        )

    if requested:
        for name in outputs:
            if requested.lower() in name.lower():
                return name
        raise RuntimeError(
            f"MIDI port matching {requested!r} not found. Available ports: {outputs}"
        )

    chosen = pick_preferred_midi_port(outputs)
    return chosen or outputs[0]


def analyze_frame_bgr(frame: np.ndarray, detector_backend: str = "opencv") -> dict | None:
    """Run DeepFace emotion-only analysis on a single BGR frame (resized to width <= 320)."""
    h, w = frame.shape[:2]
    scale = 1.0
    if w > 320:
        scale = 320.0 / w
        frame = cv2.resize(frame, (int(round(w * scale)), int(round(h * scale))))

    try:
        results = DeepFace.analyze(
            img_path=frame,
            actions=["emotion"],
            detector_backend=detector_backend,
            enforce_detection=True,
            silent=True,
        )
        result = results[0] if isinstance(results, list) else results
        # besides the emotions, keep WHERE the face was found (in the resized frame) and how sure
        # the detector is: the Processing dashboard draws them.
        return {
            "emotion": result["emotion"],
            "region": result.get("region"),
            "scale": scale,
            "confidence": float(result.get("face_confidence") or 0.0),
        }
    except ValueError:
        return None


# Order of the 7 values in /cam/emotions (the dashboard uses the same order).
EMOTION_ORDER = ("angry", "disgust", "fear", "happy", "sad", "surprise", "neutral")


def processing_crop(h: int, w: int, pw: int, ph: int) -> tuple[int, int, int, int]:
    """Central crop (x0, y0, crop_w, crop_h) of an h x w frame with the dashboard's pw:ph ratio."""
    target_ratio = pw / float(ph)
    if w / float(h) > target_ratio:
        crop_w = max(1, int(round(h * target_ratio)))
        return (w - crop_w) // 2, 0, crop_w, h
    crop_h = max(1, int(round(w / target_ratio)))
    return 0, (h - crop_h) // 2, w, crop_h


def face_box_for_processing(region: dict | None, frame_shape, scale: float, pw: int, ph: int):
    """Face box -> (x, y, w, h) as 0..1 fractions of the image the dashboard shows (cropped + mirrored)."""
    if not region:
        return None
    h, w = frame_shape[:2]
    x0, y0, crop_w, crop_h = processing_crop(h, w, pw, ph)
    # region is in the resized frame used by DeepFace: go back to the original pixels
    rx, ry = region["x"] / scale, region["y"] / scale
    rw, rh = region["w"] / scale, region["h"] / scale
    nx, ny = (rx - x0) / crop_w, (ry - y0) / crop_h
    nw, nh = rw / crop_w, rh / crop_h
    nx = 1.0 - (nx + nw)  # the dashboard image is mirrored
    if nw <= 0 or nh <= 0:
        return None
    return (
        float(np.clip(nx, 0.0, 1.0)),
        float(np.clip(ny, 0.0, 1.0)),
        float(np.clip(nw, 0.0, 1.0)),
        float(np.clip(nh, 0.0, 1.0)),
    )


def send_detection(client: SimpleUDPClient, sample: dict | None, frame_shape, pw: int, ph: int) -> None:
    """Send the result of ONE analysis to Processing: face box + the 7 emotion scores (0..1)."""
    if sample is None:
        client.send_message("/cam/noface", 0)
        return
    emotions = sample["emotion"]
    client.send_message("/cam/emotions", [float(emotions.get(k, 0.0)) / 100.0 for k in EMOTION_ORDER])
    box = face_box_for_processing(sample.get("region"), frame_shape, sample.get("scale", 1.0), pw, ph)
    if box is not None:
        conf = sample.get("confidence", 0.0)
        conf = conf / 100.0 if conf > 1.0 else conf
        client.send_message("/cam/face", list(box) + [float(conf)])


def encode_processing_frame(frame: np.ndarray, pw: int = 128, ph: int = 104) -> bytes:
    """Center-crop, mirror, resize to pw x ph grayscale bytes for the Processing dashboard."""
    h, w = frame.shape[:2]
    x0, y0, crop_w, crop_h = processing_crop(h, w, pw, ph)
    crop = frame[y0 : y0 + crop_h, x0 : x0 + crop_w]

    small = cv2.resize(crop, (pw, ph), interpolation=cv2.INTER_AREA)
    mirrored = cv2.flip(small, 1)
    gray = cv2.cvtColor(mirrored, cv2.COLOR_BGR2GRAY)
    return gray.astype(np.uint8).tobytes()


def draw_overlay(frame: np.ndarray, status_line: str, detail_line: str, midi_line: str) -> np.ndarray:
    """Draw a readable dark HUD overlay at the bottom of the webcam preview."""
    out = frame.copy()
    h, w = out.shape[:2]
    bar_h = 84
    overlay = out.copy()
    cv2.rectangle(overlay, (0, h - bar_h), (w, h), (18, 20, 26), -1)
    cv2.addWeighted(overlay, 0.78, out, 0.22, 0, out)

    cv2.putText(out, status_line[:95], (12, h - 58), cv2.FONT_HERSHEY_SIMPLEX, 0.55, (255, 220, 90), 1, cv2.LINE_AA)
    cv2.putText(out, detail_line[:110], (12, h - 34), cv2.FONT_HERSHEY_SIMPLEX, 0.48, (220, 230, 240), 1, cv2.LINE_AA)
    cv2.putText(out, midi_line[:110], (12, h - 12), cv2.FONT_HERSHEY_SIMPLEX, 0.48, (130, 230, 160), 1, cv2.LINE_AA)
    return out


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Local webcam DeepFace -> real-time MIDI -> SuperCollider."
    )
    parser.add_argument("--camera", type=int, default=0, help="OpenCV webcam index (default: 0).")
    parser.add_argument("--midi-port", type=str, default=None, help="Substring of MIDI output port name (e.g. 'loopMIDI').")
    parser.add_argument("--assets-dir", type=str, default=str(DEFAULT_MIDI_DIR), help="Folder with <mood>.mid / mood_bank/.")
    parser.add_argument("--window-size", type=int, default=5, help="Frames averaged per mood decision (default: 5).")
    parser.add_argument("--capture-interval", type=float, default=1.0, help="Seconds between DeepFace captures (default: 1.0).")
    parser.add_argument("--transition-sec", type=float, default=3.0, help="Smooth fade transition duration in seconds (default: 3.0).")
    parser.add_argument("--detector", type=str, default="opencv", help="DeepFace detector backend (default: opencv).")
    parser.add_argument("--send-static-eeg", action="store_true", help="Also send static mood EEG values via OSC (disabled by default: MIDI only).")
    parser.add_argument("--processing-host", type=str, default="127.0.0.1", help="Processing OSC host for /cam/frame (default: 127.0.0.1).")
    parser.add_argument("--processing-port", type=int, default=12000, help="Processing OSC port for /cam/frame (default: 12000; 0 to disable).")
    parser.add_argument("--cam-fps", type=float, default=15.0, help="Camera frame rate sent to Processing via OSC (default: 15.0).")
    parser.add_argument("--cam-width", type=int, default=128, help="Width of the grayscale image sent to Processing (default: 128).")
    parser.add_argument("--cam-height", type=int, default=104, help="Height of the grayscale image sent to Processing (default: 104).")
    parser.add_argument("--preview", action="store_true", help="Also open the OpenCV preview window (off by default: camera is shown in Processing).")
    parser.add_argument("--no-midi", action="store_true", help="Do not open any MIDI port (camera + mood are still sent to Processing).")
    args = parser.parse_args()

    assets_dir = Path(args.assets_dir)

    # MIDI is optional: if it is missing (no python-rtmidi, no loopMIDI port, --no-midi)
    # the webcam must keep working and keep streaming frames + mood to Processing.
    port_name: str | None = None
    if not args.no_midi:
        try:
            port_name = select_midi_port(args.midi_port)
        except Exception as exc:
            print(f"[WARN] MIDI disabled: {exc}", flush=True)
            print("       Camera and mood will still be sent to Processing.", flush=True)

    midi_status = {"text": f"MIDI: waiting on '{port_name}'"}

    def on_midi_status(mood: str | None, filename: str, notes_sent: int, text: str) -> None:
        midi_status["text"] = f"MIDI [{(mood or '-').upper()}] {filename} | notes: {notes_sent} | {text}"

    player = MIDIStreamerThread(
        midi_dir=assets_dir,
        transition_sec=args.transition_sec,
        on_status=on_midi_status,
    )
    player.set_send_static_eeg(args.send_static_eeg)
    if port_name is not None:
        try:
            player.open_midi_port(port_name)
        except Exception as exc:
            print(f"[WARN] Could not open MIDI port {port_name!r}: {exc}", flush=True)
            port_name = None

    print("=" * 72)
    print(" Mindstate — Local Webcam Mood -> SuperCollider (MIDI)")
    print("=" * 72)
    print(f" Assets dir : {assets_dir}")
    print(f" MIDI port  : {port_name or 'DISABLED'}")
    if port_name and "microsoft gs wavetable" in port_name.lower():
        print(
            " [WARN] Only 'Microsoft GS Wavetable Synth' was found (Windows internal synth).\n"
            "        SuperCollider cannot read from it — open loopMIDI, create a virtual port,\n"
            "        and re-run (or pass --midi-port 'loopMIDI')."
        )
    show_preview = args.preview
    proc_osc = (
        SimpleUDPClient(args.processing_host, args.processing_port)
        if args.processing_port > 0
        else None
    )
    cam_period = 1.0 / max(1.0, args.cam_fps)

    state_lock = threading.Lock()
    latest_frame = {"img": None}
    hud = {
        "status": f"Collecting 0/{args.window_size} captures (loading DeepFace on first run)...",
        "detail": "Look at the camera...",
        "current_mood": None,
    }

    print(f" Static OSC : {'ENABLED' if args.send_static_eeg else 'DISABLED (MIDI only)'}", flush=True)
    if proc_osc is not None:
        print(f" Processing : streaming {args.cam_width}x{args.cam_height} cam -> {args.processing_host}:{args.processing_port} (/cam/frame @ {args.cam_fps:g} FPS)", flush=True)
    print(f" OpenCV win : {'ON (--preview)' if show_preview else 'OFF (camera displayed in Processing)'}", flush=True)
    print(f" Window     : {args.window_size} captures @ every {args.capture_interval:.1f}s", flush=True)
    print(" Controls   : Ctrl+C to stop" + (" (or 'q'/Esc in preview, 'r' to replay)" if show_preview else ""), flush=True)
    print("=" * 72, flush=True)

    # Enable 1 ms Windows multimedia timer so MIDI note scheduling doesn't stutter on 15.6 ms ticks
    winmm = None
    if os.name == "nt":
        try:
            winmm = ctypes.WinDLL("winmm")
            winmm.timeBeginPeriod(1)
        except Exception:
            winmm = None

    cap = cv2.VideoCapture(args.camera, cv2.CAP_DSHOW) if os.name == "nt" else cv2.VideoCapture(args.camera)
    if not cap.isOpened():
        cap = cv2.VideoCapture(args.camera)
    if not cap.isOpened():
        print(f"[ERROR] Could not open webcam index {args.camera}.", flush=True)
        if winmm is not None:
            try:
                winmm.timeEndPeriod(1)
            except Exception:
                pass
        player.shutdown()
        return 1
    cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)

    stop_worker = threading.Event()

    def deepface_worker() -> None:
        window_calls = 0
        window_samples: list[dict] = []
        last_capture = 0.0

        while not stop_worker.is_set():
            now = time.monotonic()
            if now - last_capture < args.capture_interval:
                stop_worker.wait(timeout=0.05)
                continue

            with state_lock:
                frame_copy = None if latest_frame["img"] is None else latest_frame["img"].copy()

            if frame_copy is None:
                stop_worker.wait(timeout=0.05)
                continue

            last_capture = time.monotonic()
            window_calls += 1

            sample = analyze_frame_bgr(frame_copy, detector_backend=args.detector)
            if sample is not None:
                window_samples.append(sample)

            # live detection data for the dashboard (every analysis, not only every window)
            if proc_osc is not None:
                try:
                    send_detection(proc_osc, sample, frame_copy.shape, args.cam_width, args.cam_height)
                    proc_osc.send_message(
                        "/cam/window", [window_calls, args.window_size, len(window_samples)]
                    )
                except Exception:
                    pass

            if sample is not None:
                frame_mood = max(sample["emotion"], key=sample["emotion"].get)
                frame_conf = sample["emotion"][frame_mood]
                frame_msg = f"Frame mood: {frame_mood.upper()} ({frame_conf:.0f}%)"
            else:
                frame_msg = "No face detected"

            if window_calls < args.window_size:
                status_line = f"[{window_calls}/{args.window_size}] {frame_msg}"
                with state_lock:
                    hud["status"] = status_line
                print(status_line, flush=True)
            else:
                if not window_samples:
                    status_line = f"[{window_calls}/{args.window_size}] No face detected in this window."
                    detail_line = "Look at the camera with good lighting."
                    with state_lock:
                        hud["status"] = status_line
                        hud["detail"] = detail_line
                    print(status_line, flush=True)
                else:
                    emotion_labels = window_samples[0]["emotion"].keys()
                    avg_emotion = {
                        label: float(np.mean([s["emotion"][label] for s in window_samples]))
                        for label in emotion_labels
                    }
                    expression = max(avg_emotion, key=avg_emotion.get).lower().strip()

                    changed = False
                    with state_lock:
                        prev_mood = hud["current_mood"]

                    if expression == "neutral":
                        # Neutral holds the previous active mood (no need to keep holding an expression)
                        active_mood = prev_mood
                    elif expression in MOOD_ORDER and expression != prev_mood:
                        with state_lock:
                            hud["current_mood"] = expression
                        player.play_mood(expression)
                        active_mood = expression
                        changed = True
                    else:
                        active_mood = prev_mood

                    if proc_osc is not None:
                        try:
                            osc_label = active_mood.upper() if active_mood else "NEUTRAL"
                            proc_osc.send_message("/cam/mood", osc_label)
                        except Exception:
                            pass

                    emotion_text = " ".join(
                        f"{emotion_codes[label]}: {avg_emotion[label]:.0f}%"
                        for label in emotion_codes
                        if label in avg_emotion
                    )

                    if expression == "neutral":
                        if active_mood:
                            status_line = f"DETECTED: NEUTRAL (holding active mood: {active_mood.upper()})"
                        else:
                            status_line = "SELECTED MOOD: NEUTRAL (waiting for first mood — no MIDI)"
                    else:
                        tag = f"NEW -> {expression}.mid" if changed else "unchanged"
                        status_line = f"SELECTED MOOD: {expression.upper()} ({tag})"
                    detail_line = f"{emotion_text} | Faces: {len(window_samples)}/{args.window_size}"
                    with state_lock:
                        hud["status"] = status_line
                        hud["detail"] = detail_line
                    print(f"\n>>> {status_line}", flush=True)
                    print(f"    {detail_line}", flush=True)
                    print(f"    {midi_status['text']}\n", flush=True)

                window_calls = 0
                window_samples = []

    worker_thread = threading.Thread(target=deepface_worker, daemon=True)
    worker_thread.start()

    last_proc_send = 0.0
    try:
        while True:
            ok, frame = cap.read()
            if not ok:
                time.sleep(0.03)
                continue

            now = time.monotonic()
            if proc_osc is not None and (now - last_proc_send) >= cam_period:
                last_proc_send = now
                try:
                    # width, height, pixels: the dashboard adapts to any size
                    proc_osc.send_message(
                        "/cam/frame",
                        [args.cam_width, args.cam_height,
                         encode_processing_frame(frame, args.cam_width, args.cam_height)],
                    )
                except Exception:
                    pass

            with state_lock:
                latest_frame["img"] = frame
                status_line = hud["status"]
                detail_line = hud["detail"]
                current_mood = hud["current_mood"]

            if show_preview:
                try:
                    vis = draw_overlay(frame, status_line, detail_line, midi_status["text"])
                    cv2.imshow("Mindstate - Local Webcam Mood -> MIDI", vis)
                    key = cv2.waitKey(60) & 0xFF
                    if key in (ord("q"), 27):
                        break
                    if key == ord("r") and current_mood:
                        player.play_mood(current_mood)
                        print(f"[REPLAY] {current_mood.upper()}", flush=True)
                except cv2.error:
                    print("[WARN] OpenCV GUI (imshow) unavailable; continuing in console mode.", flush=True)
                    show_preview = False
            else:
                time.sleep(max(0.01, cam_period * 0.5))

    except KeyboardInterrupt:
        print("\nStopping local webcam mood detector...", flush=True)
    finally:
        stop_worker.set()
        worker_thread.join(timeout=2.0)
        cap.release()
        if show_preview:
            try:
                cv2.destroyAllWindows()
            except cv2.error:
                pass
        player.shutdown()
        if winmm is not None:
            try:
                winmm.timeEndPeriod(1)
            except Exception:
                pass

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
