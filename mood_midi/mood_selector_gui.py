"""Selettore grafico di Mood -> invia il file MIDI del mood a SuperCollider via MIDI.

Legge il file MIDI corrispondente al mood selezionato (`mood_midi/assets/<mood>.mid`
oppure `mood_midi/assets/mood_bank/<mood>_*.mid`) e invia ogni nota in tempo reale
via MIDI (`mido` + `python-rtmidi`) mappandola sui 4 canali attesi da
`audio_visual/music.scd`:
  - Canale 0: Sub Bass (\neuroSub)
  - Canale 1: Pad Accordi (\neuroPad)
  - Canale 2: Lead Melodia (\neuroLead)
  - Canale 9: Percussioni (\neuroChinesePerc)

Invia inoltre (opzionale) i parametri EEG statici del mood via OSC a
SuperCollider (`127.0.0.1:57120`) e supporta sia selezione manuale con un click
sia cambio automatico ciclico ogni 15 secondi.

Nota per Windows:
  SuperCollider riceve MIDI tramite una porta MIDI virtuale loopback (es. loopMIDI).
  Crea una porta in loopMIDI, selezionala nel menu a tendina (o premi "Aggiorna")
  e avvia `audio_visual/music.scd` in SuperCollider.

Avvio:
    .venv\\Scripts\\python.exe mood_midi\\mood_selector_gui.py
"""

import argparse
import math
import random
import threading
import time
import tkinter as tk
from dataclasses import dataclass
from pathlib import Path
from tkinter import ttk

import mido
import pretty_midi
from pythonosc.udp_client import SimpleUDPClient

DEFAULT_MIDI_DIR = Path(__file__).resolve().parent / "assets"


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

MOOD_STYLES: dict[str, tuple[str, str]] = {
    "happy":    ("#f4b400", "Positivo / Luminoso"),
    "sad":      ("#4a77b5", "Malinconico / Lento"),
    "angry":    ("#d9483b", "Aggressivo / Intenso"),
    "fear":     ("#7e57c2", "Teso / Cupo"),
    "neutral":  ("#607d8b", "Equilibrato / Neutro"),
    "disgust":  ("#558b2f", "Saturo / Dissonante"),
    "surprise": ("#ec407a", "Vivace / Brillante"),
}


def map_instrument_to_sc_channel(inst: pretty_midi.Instrument, pitch: int) -> int:
    """Mappa gli strumenti GM sui 4 canali di audio_visual/music.scd (0=Sub, 1=Pad, 2=Lead, 9=Perc)."""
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
    """Estrae tutti gli eventi note_on / note_off ordinati nel tempo."""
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


def resolve_midi_file(mood_name: str, midi_dir: Path) -> Path:
    """Cerca `<mood>.mid` oppure `mood_bank/<mood>_*.mid` dentro `midi_dir`."""
    direct = midi_dir / STATIC_MOODS[mood_name].midi_filename
    if direct.exists():
        return direct
    bank_matches = sorted((midi_dir / "mood_bank").glob(f"{mood_name}_*.mid"))
    if bank_matches:
        return random.choice(bank_matches)
    raise FileNotFoundError(
        f"Nessun file MIDI trovato per '{mood_name}' ({direct} o mood_bank/{mood_name}_*.mid)"
    )


def pick_preferred_midi_port(outputs: list[str]) -> str | None:
    """Preferisce porte virtuali loopback per SuperCollider (loopMIDI, LoopBe, IAC)."""
    for kw in ("loopmidi", "loopbe", "iac", "supercollider", "virtual", "midiyoke"):
        for name in outputs:
            if kw in name.lower():
                return name
    non_gs = [n for n in outputs if "microsoft gs wavetable" not in n.lower()]
    if non_gs:
        return non_gs[0]
    return outputs[0] if outputs else None


def s_curve(p: float) -> float:
    """Cosine ease-in-out S-curve mapping p in [0, 1] -> [0, 1] with zero start/end slope."""
    p = max(0.0, min(1.0, float(p)))
    return 0.5 * (1.0 - math.cos(math.pi * p))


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


class MIDIStreamerThread:
    """Riproduce il file MIDI del mood attivo con transizioni fluide (fade-out -> reverb bridge -> fade-in)
    e morphing S-curve opzionale dei parametri OSC statici."""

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
        self._send_static_eeg: bool = True
        self._transition_sec: float = max(0.0, float(transition_sec))

        self._desired_mood: str | None = None
        self._playing: bool = False
        self._wake = threading.Event()
        self._shutdown = threading.Event()
        self._cache: dict[str, tuple[Path, list[tuple[float, int, int, int, int]], float]] = {}

        # Smooth S-curve OSC morph state (used only when _send_static_eeg is enabled)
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

    def set_transition_sec(self, sec: float) -> None:
        with self._lock:
            self._transition_sec = max(0.0, float(sec))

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
            self._playing = True
        self._wake.set()

    def stop(self) -> None:
        with self._lock:
            self._playing = False
            self._desired_mood = None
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
        """Interpolates static mood OSC parameters at 20 Hz with an S-curve when enabled."""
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
        """Releases lead/bass first, then sustained pad chords so they dissolve into reverb."""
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

    def _get_cached_midi(self, mood_name: str):
        if mood_name not in self._cache:
            path = resolve_midi_file(mood_name, self.midi_dir)
            events, dur = load_midi_events(path)
            self._cache[mood_name] = (path, events, dur)
        return self._cache[mood_name]

    def _notify(self, mood: str | None, filename: str, notes_sent: int, text: str) -> None:
        if self.on_status:
            self.on_status(mood, filename, notes_sent, text)

    def _run(self) -> None:
        pending_fade_in_sec = 0.0

        while not self._shutdown.is_set():
            with self._lock:
                playing = self._playing
                mood_name = self._desired_mood
                has_port = self._midi_out is not None
                trans_sec = self._transition_sec

            if not playing or not mood_name:
                pending_fade_in_sec = 0.0
                self._wake.clear()
                self._wake.wait(timeout=0.2)
                continue

            if not has_port:
                self._notify(mood_name, "-", 0, "Seleziona una porta MIDI valida prima di avviare.")
                with self._lock:
                    self._playing = False
                continue

            self._wake.clear()

            try:
                midi_path, events, file_dur = self._get_cached_midi(mood_name)
            except Exception as exc:
                self._notify(mood_name, "-", 0, f"Errore: {exc}")
                with self._lock:
                    self._playing = False
                continue

            mood = STATIC_MOODS[mood_name]
            with self._lock:
                self._all_notes_off_locked()
                # If no transition already started OSC morphing, set/morph to this mood now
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
            status_tag = f"Fade-in ({fade_in_dur:.1f}s)..." if fade_in_dur > 0.05 else f"MIDI attivo ({file_dur:.1f}s)"
            self._notify(mood_name, midi_path.name, notes_sent, status_tag)

            while not self._shutdown.is_set():
                with self._lock:
                    if not self._playing or self._midi_out is None:
                        break
                    if self._desired_mood != mood_name and fade_out_start is None:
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
                            trans_sec = self._transition_sec

                        if not still_playing:
                            hard_stop = True
                            break

                        # Start smooth fade-out if a new mood was requested
                        if desired != mood_name and fade_out_start is None:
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
                                f"Transizione fluida -> {(desired or '').upper()} ({trans_sec:.1f}s)...",
                            )
                        elif desired != mood_name and self._wake.is_set():
                            # User switched target again during fade-out: retarget OSC smoothly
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
                            rem = min(rem, max(0.005, (fade_out_start + fade_out_dur) - time.perf_counter()))
                        self._wake.wait(timeout=min(rem, 0.02))

                    if hard_stop or fade_done:
                        break

                    # Compute smooth S-curve velocity gain for fade-in / fade-out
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
                        self._notify(mood_name, midi_path.name, notes_sent, f"MIDI attivo ({file_dur:.1f}s)")

                if hard_stop:
                    with self._lock:
                        self._all_notes_off_locked()
                    break

                if fade_done or fade_out_start is not None:
                    self._release_notes_gracefully(staggered=True)
                    # Let SuperCollider's reverb tail act as a clean bridge between keys
                    bridge_end = time.perf_counter() + bridge_sec
                    while time.perf_counter() < bridge_end and not self._shutdown.is_set():
                        with self._lock:
                            if not self._playing:
                                break
                        time.sleep(0.02)
                    pending_fade_in_sec = next_fade_in
                    break

                with self._lock:
                    self._all_notes_off_locked()


class MoodSelectorApp:
    def __init__(
        self,
        root: tk.Tk,
        midi_dir: Path,
        sc_ip: str,
        sc_port: int,
        default_interval: float,
        default_fade_sec: float = 3.0,
    ):
        self.root = root
        self.root.title("Mindstate — Selettore Mood MIDI → SuperCollider")
        self.root.geometry("590x600")
        self.root.configure(bg="#181a1f")
        self.root.resizable(False, False)

        self.active_mood: str | None = None
        self.auto_cycle_var = tk.BooleanVar(value=False)
        self.send_eeg_var = tk.BooleanVar(value=True)
        self.interval_var = tk.DoubleVar(value=default_interval)
        self.fade_var = tk.DoubleVar(value=default_fade_sec)
        self.port_var = tk.StringVar()
        self._auto_job: str | None = None
        self._auto_idx: int = 0

        self.player = MIDIStreamerThread(
            midi_dir=midi_dir,
            sc_ip=sc_ip,
            sc_port=sc_port,
            transition_sec=default_fade_sec,
            on_status=self._schedule_status_update,
        )

        self._build_ui()
        self._refresh_ports(auto_select=True)
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)

    def _build_ui(self) -> None:
        header = tk.Frame(self.root, bg="#181a1f")
        header.pack(fill="x", padx=18, pady=(16, 8))

        tk.Label(
            header,
            text="Selettore Mood MIDI → SuperCollider",
            font=("Segoe UI", 14, "bold"),
            fg="#f1f3f5",
            bg="#181a1f",
        ).pack(anchor="w")

        tk.Label(
            header,
            text="Seleziona un mood: invia il relativo file .mid via MIDI sui canali di SuperCollider (0, 1, 2, 9)",
            font=("Segoe UI", 9),
            fg="#9aa0a6",
            bg="#181a1f",
        ).pack(anchor="w", pady=(2, 0))

        # --- Selezione porta MIDI ---
        port_frame = tk.LabelFrame(
            self.root,
            text=" Porta MIDI di uscita verso SuperCollider ",
            font=("Segoe UI", 9, "bold"),
            fg="#cfd4da",
            bg="#22252c",
            bd=1,
            relief="groove",
        )
        port_frame.pack(fill="x", padx=18, pady=8)

        row = tk.Frame(port_frame, bg="#22252c")
        row.pack(fill="x", padx=10, pady=8)

        self.port_combo = ttk.Combobox(row, textvariable=self.port_var, state="readonly", width=44)
        self.port_combo.pack(side="left", fill="x", expand=True)
        self.port_combo.bind("<<ComboboxSelected>>", lambda _e: self._apply_selected_port())

        tk.Button(
            row,
            text="Aggiorna",
            command=lambda: self._refresh_ports(auto_select=False),
            bg="#343a46",
            fg="#ffffff",
            activebackground="#454d5d",
            activeforeground="#ffffff",
            relief="flat",
            padx=10,
            pady=3,
            cursor="hand2",
        ).pack(side="left", padx=(8, 0))

        self.port_hint = tk.Label(
            port_frame,
            text="",
            font=("Segoe UI", 8),
            fg="#9aa0a6",
            bg="#22252c",
            anchor="w",
            justify="left",
            wraplength=490,
        )
        self.port_hint.pack(fill="x", padx=10, pady=(0, 8))

        # --- Pulsanti dei 7 Mood ---
        moods_frame = tk.LabelFrame(
            self.root,
            text=" Mood (clicca per inviare il file MIDI) ",
            font=("Segoe UI", 9, "bold"),
            fg="#cfd4da",
            bg="#22252c",
            bd=1,
            relief="groove",
        )
        moods_frame.pack(fill="both", expand=True, padx=18, pady=8)

        grid = tk.Frame(moods_frame, bg="#22252c")
        grid.pack(fill="both", expand=True, padx=10, pady=10)
        grid.columnconfigure(0, weight=1)
        grid.columnconfigure(1, weight=1)

        self.mood_buttons: dict[str, tk.Button] = {}
        for idx, mood_name in enumerate(MOOD_ORDER):
            color, subtitle = MOOD_STYLES[mood_name]
            r, c = divmod(idx, 2)
            colspan = 2 if (idx == len(MOOD_ORDER) - 1 and idx % 2 == 0) else 1

            btn = tk.Button(
                grid,
                text=f"{mood_name.upper()}\n{subtitle}  ({mood_name}.mid)",
                font=("Segoe UI", 10, "bold"),
                bg="#2c313c",
                fg="#f1f3f5",
                activebackground=color,
                activeforeground="#111111",
                relief="flat",
                bd=0,
                pady=10,
                cursor="hand2",
                command=lambda m=mood_name: self.select_mood(m, manual=True),
            )
            btn.grid(row=r, column=c, columnspan=colspan, sticky="nsew", padx=5, pady=5)
            grid.rowconfigure(r, weight=1)
            self.mood_buttons[mood_name] = btn

        # --- Controlli Stop & Auto-cambio ---
        ctrl_frame = tk.Frame(self.root, bg="#181a1f")
        ctrl_frame.pack(fill="x", padx=18, pady=(4, 6))

        tk.Button(
            ctrl_frame,
            text="■  STOP",
            font=("Segoe UI", 10, "bold"),
            bg="#c62828",
            fg="#ffffff",
            activebackground="#e53935",
            activeforeground="#ffffff",
            relief="flat",
            padx=16,
            pady=6,
            cursor="hand2",
            command=self.stop_playback,
        ).pack(side="left")

        tk.Checkbutton(
            ctrl_frame,
            text="Auto-cambio ogni",
            variable=self.auto_cycle_var,
            command=self._toggle_auto_cycle,
            bg="#181a1f",
            fg="#e1e4e8",
            selectcolor="#2c313c",
            activebackground="#181a1f",
            activeforeground="#ffffff",
            font=("Segoe UI", 9),
        ).pack(side="left", padx=(14, 4))

        tk.Spinbox(
            ctrl_frame,
            from_=3,
            to=120,
            increment=1,
            width=4,
            textvariable=self.interval_var,
            font=("Segoe UI", 9),
        ).pack(side="left")

        tk.Label(
            ctrl_frame,
            text="sec",
            bg="#181a1f",
            fg="#e1e4e8",
            font=("Segoe UI", 9),
        ).pack(side="left", padx=(4, 14))

        tk.Label(
            ctrl_frame,
            text="Transizione:",
            bg="#181a1f",
            fg="#e1e4e8",
            font=("Segoe UI", 9),
        ).pack(side="left", padx=(0, 4))

        fade_spin = tk.Spinbox(
            ctrl_frame,
            from_=0.0,
            to=8.0,
            increment=0.5,
            width=4,
            textvariable=self.fade_var,
            command=self._on_fade_changed,
            font=("Segoe UI", 9),
        )
        fade_spin.pack(side="left")
        fade_spin.bind("<Return>", lambda _e: self._on_fade_changed())
        fade_spin.bind("<FocusOut>", lambda _e: self._on_fade_changed())

        tk.Label(
            ctrl_frame,
            text="s",
            bg="#181a1f",
            fg="#e1e4e8",
            font=("Segoe UI", 9),
        ).pack(side="left", padx=(3, 0))

        eeg_row = tk.Frame(self.root, bg="#181a1f")
        eeg_row.pack(fill="x", padx=18, pady=(0, 6))

        tk.Checkbutton(
            eeg_row,
            text="Invia parametri EEG statici del mood a SuperCollider (OSC 57120) — disattiva se usi EEG live",
            variable=self.send_eeg_var,
            command=lambda: self.player.set_send_static_eeg(self.send_eeg_var.get()),
            bg="#181a1f",
            fg="#9aa0a6",
            selectcolor="#2c313c",
            activebackground="#181a1f",
            activeforeground="#ffffff",
            font=("Segoe UI", 8),
        ).pack(anchor="w")

        # --- Barra di stato ---
        status_frame = tk.Frame(self.root, bg="#111317", pady=8, padx=14)
        status_frame.pack(fill="x", side="bottom")

        self.status_label = tk.Label(
            status_frame,
            text="Pronto — seleziona una porta MIDI (es. loopMIDI) e clicca un mood.",
            font=("Segoe UI", 9),
            fg="#8ab4f8",
            bg="#111317",
            anchor="w",
        )
        self.status_label.pack(fill="x")

    def _refresh_ports(self, auto_select: bool = False) -> None:
        try:
            outputs = mido.get_output_names()
        except Exception:
            outputs = []

        self.port_combo["values"] = outputs
        if not outputs:
            self.port_var.set("")
            self.port_hint.config(
                text="Nessuna porta MIDI trovata. Apri loopMIDI su Windows, crea una porta e premi Aggiorna.",
                fg="#f28b82",
            )
            return

        if auto_select or self.port_var.get() not in outputs:
            preferred = pick_preferred_midi_port(outputs)
            self.port_var.set(preferred or outputs[0])

        self._apply_selected_port()

    def _apply_selected_port(self) -> None:
        selected = self.port_var.get()
        if not selected:
            return
        try:
            self.player.open_midi_port(selected)
            if "microsoft gs wavetable" in selected.lower():
                self.port_hint.config(
                    text=(
                        "Nota: 'Microsoft GS Wavetable' è il synth interno di Windows (SuperCollider non può leggerlo). "
                        "Per inviare MIDI a SuperCollider su Windows, apri loopMIDI, crea una porta e premi Aggiorna."
                    ),
                    fg="#fbbc04",
                )
            else:
                self.port_hint.config(
                    text=f"Connesso alla porta MIDI '{selected}' -> SuperCollider (MIDIIn.connectAll).",
                    fg="#81c995",
                )
            if self.active_mood:
                self.player.play_mood(self.active_mood)
        except Exception as exc:
            self.port_hint.config(text=f"Errore apertura porta MIDI: {exc}", fg="#f28b82")

    def _update_button_highlights(self) -> None:
        for mood_name, btn in self.mood_buttons.items():
            color, _ = MOOD_STYLES[mood_name]
            if mood_name == self.active_mood:
                btn.config(bg=color, fg="#111111")
            else:
                btn.config(bg="#2c313c", fg="#f1f3f5")

    def select_mood(self, mood_name: str, manual: bool = False) -> None:
        if manual and self.auto_cycle_var.get():
            self._auto_idx = MOOD_ORDER.index(mood_name)
            self._schedule_next_auto_tick()
        self.active_mood = mood_name
        self._update_button_highlights()
        self.player.play_mood(mood_name)

    def stop_playback(self) -> None:
        if self._auto_job is not None:
            self.root.after_cancel(self._auto_job)
            self._auto_job = None
        self.auto_cycle_var.set(False)
        self.active_mood = None
        self._update_button_highlights()
        self.player.stop()
        self.status_label.config(text="Fermato — tutte le note MIDI rilasciate (note_off).")

    def _toggle_auto_cycle(self) -> None:
        if self.auto_cycle_var.get():
            start_mood = self.active_mood or MOOD_ORDER[0]
            self._auto_idx = MOOD_ORDER.index(start_mood)
            self.select_mood(start_mood, manual=False)
            self._schedule_next_auto_tick()
        else:
            if self._auto_job is not None:
                self.root.after_cancel(self._auto_job)
                self._auto_job = None

    def _schedule_next_auto_tick(self) -> None:
        if self._auto_job is not None:
            self.root.after_cancel(self._auto_job)
        interval_ms = max(1000, int(float(self.interval_var.get()) * 1000))
        self._auto_job = self.root.after(interval_ms, self._auto_step)

    def _auto_step(self) -> None:
        if not self.auto_cycle_var.get():
            return
        self._auto_idx = (self._auto_idx + 1) % len(MOOD_ORDER)
        self.select_mood(MOOD_ORDER[self._auto_idx], manual=False)
        self._schedule_next_auto_tick()

    def _schedule_status_update(self, mood: str | None, filename: str, notes_sent: int, text: str) -> None:
        self.root.after(
            0,
            lambda: self.status_label.config(
                text=f"Mood: {(mood or '-').upper()}  |  File: {filename}  |  Note inviate: {notes_sent}  |  {text}"
            ),
        )

    def _on_fade_changed(self) -> None:
        try:
            self.player.set_transition_sec(float(self.fade_var.get()))
        except Exception:
            pass

    def _on_close(self) -> None:
        if self._auto_job is not None:
            self.root.after_cancel(self._auto_job)
        self.player.shutdown()
        self.root.destroy()


def main() -> None:
    parser = argparse.ArgumentParser(description="Selettore Mood MIDI -> SuperCollider")
    parser.add_argument("--midi-dir", type=str, default=str(DEFAULT_MIDI_DIR))
    parser.add_argument("--sc-ip", type=str, default="127.0.0.1")
    parser.add_argument("--sc-port", type=int, default=57120)
    parser.add_argument("--interval", type=float, default=15.0)
    parser.add_argument("--fade-sec", type=float, default=3.0, help="Durata transizione fluida tra mood (secondi)")
    args = parser.parse_args()

    root = tk.Tk()
    MoodSelectorApp(
        root=root,
        midi_dir=Path(args.midi_dir),
        sc_ip=args.sc_ip,
        sc_port=args.sc_port,
        default_interval=args.interval,
        default_fade_sec=args.fade_sec,
    )
    root.mainloop()


if __name__ == "__main__":
    main()
