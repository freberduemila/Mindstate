import argparse
import threading
import time
import traceback
from math import gcd
from pathlib import Path

import numpy as np
import torch
import yaml
from pylsl import StreamInlet, resolve_byprop
from scipy.signal import resample_poly

from bridge.osc_sender import NeuroOSCSender
from models.baseline_calibrator import BaselineCalibrator
from models.reve_backbone import REVEBackboneWrapper
from models.task_heads import AffectiveRegressionHead, FocusRestHead
from processing.artifact_gate import ArtifactGate
from processing.dsp_features import DSPFeatureExtractor
from processing.filters import CausalEEGConditioner
from processing.ring_buffer import CircularEEGBuffer


class SharedPipelineState:
    """Thread-safe state shared between LSL acquisition, Branch A (10 Hz), and Branch B (4 Hz)."""

    def __init__(self, n_channels: int, target_sfreq: float, buffer_sec: float = 10.0):
        capacity = int(round(target_sfreq * buffer_sec))
        self.ring_buffer = CircularEEGBuffer(n_channels=n_channels, capacity_samples=capacity)
        self.lock = threading.Lock()
        self.latest_quality: float = 0.0
        self.latest_diag: dict = {"reason": "WAITING_LSL"}
        self.stream_connected: bool = False
        self.total_samples_received: int = 0
        self.worker_error: str | None = None
        self.stop_event = threading.Event()


def _cfg_get(d: dict, keys: list[str], default):
    """Safely look up the first matching key in a config dictionary."""
    if not isinstance(d, dict):
        return default
    for k in keys:
        if k in d and d[k] is not None:
            return d[k]
    return default


def _read_buffer_window(ring_buffer, win_samples: int, total_received: int) -> np.ndarray | None:
    """Safely reads the latest win_samples from CircularEEGBuffer regardless of its internal size attribute."""
    if total_received < win_samples:
        return None
    for attr in ("size", "count", "n_samples", "samples_written", "filled"):
        if hasattr(ring_buffer, attr):
            val = getattr(ring_buffer, attr)
            if callable(val):
                val = val()
            if val < win_samples:
                return None
            break
    else:
        if hasattr(ring_buffer, "__len__"):
            if len(ring_buffer) < win_samples:
                return None

    try:
        win = ring_buffer.read_latest(win_samples)
        if win is None or win.shape[1] < win_samples:
            return None
        return win
    except Exception:
        return None


def _emit_reve_states(
    osc_sender: NeuroOSCSender,
    focus: float,
    valence: float,
    arousal: float,
    quality: float,
    last_valid: dict[str, float],
):
    """Sends REVE cognitive/affective states via NeuroOSCSender with Sample-and-Hold on quality < 0.5."""
    if quality >= 0.5:
        last_valid["focus"] = float(np.clip(focus, 0.0, 1.0))
        last_valid["valence"] = float(np.clip(valence, 0.0, 1.0))
        last_valid["arousal"] = float(np.clip(arousal, 0.0, 1.0))

    f_val = last_valid["focus"]
    v_val = last_valid["valence"]
    a_val = last_valid["arousal"]

    for method_name in ("send_reve_states", "send_states", "send_cognitive_states", "send_affective_states"):
        fn = getattr(osc_sender, method_name, None)
        if callable(fn):
            try:
                fn(f_val, v_val, a_val, quality=quality)
                return
            except TypeError:
                fn(f_val, v_val, a_val)
                return

    # Direct fallback using osc_sender._broadcast and osc_sender.addresses
    addrs = getattr(osc_sender, "addresses", {})
    broadcast = getattr(osc_sender, "_broadcast", None)
    if callable(broadcast):
        broadcast(addrs.get("focus", "/eeg/states/focus"), f_val)
        broadcast(addrs.get("valence", "/eeg/states/valence"), v_val)
        broadcast(addrs.get("arousal", "/eeg/states/arousal"), a_val)

        # Retrocompatible 3-state vector [POS, NEG, NEU]
        pos = float(np.clip(v_val * (0.4 + 0.6 * a_val), 0.0, 1.0))
        neg = float(np.clip((1.0 - v_val) * (0.4 + 0.6 * a_val), 0.0, 1.0))
        neu = float(np.clip(1.0 - abs(v_val - 0.5) * 2.0, 0.05, 1.0))
        tot = pos + neg + neu + 1e-8
        probs = [pos / tot, neg / tot, neu / tot]
        labels = ["POS", "NEG", "NEU"]
        dom_label = labels[int(np.argmax(probs))]
        broadcast(addrs.get("state", "/eeg/state"), probs)
        broadcast(addrs.get("label", "/eeg/label"), dom_label)


def _resample_chunk(chunk: np.ndarray, orig_sfreq: float, target_sfreq: float) -> np.ndarray:
    if abs(orig_sfreq - target_sfreq) < 1e-3 or chunk.shape[1] == 0:
        return chunk.astype(np.float32)
    up = int(round(target_sfreq))
    down = int(round(orig_sfreq))
    div = gcd(up, down)
    up //= div
    down //= div
    return resample_poly(chunk, up=up, down=down, axis=1).astype(np.float32)


def lsl_receiver_worker(
    state: SharedPipelineState,
    stream_name: str,
    n_channels: int,
    target_sfreq: float,
    cfg: dict,
    verbose: bool = False,
):
    """
    Continuously resolves and pulls EEG samples from LSL, resamples to 200 Hz if needed
    (e.g., Muse 2 @ 256 Hz), applies causal filtering + CAR, and resets filter state on reconnect.
    """
    try:
        cond_cfg = cfg.get("conditioning") or cfg.get("filters") or cfg.get("dsp") or {}
        lowcut = float(_cfg_get(cond_cfg, ["lowcut_hz", "bandpass_low_hz", "lowcut", "highpass_hz"], 0.5))
        highcut = float(_cfg_get(cond_cfg, ["highcut_hz", "bandpass_high_hz", "highcut", "lowpass_hz"], 45.0))
        order = int(_cfg_get(cond_cfg, ["filter_order", "order"], 4))
        reference = str(_cfg_get(cond_cfg, ["reference", "reref"], "car"))

        while not state.stop_event.is_set():
            if verbose:
                print(f"[LSL] Searching for stream '{stream_name}'...")
            streams = resolve_byprop("name", stream_name, timeout=2.0)
            if not streams:
                with state.lock:
                    state.stream_connected = False
                    state.latest_quality = 0.0
                    state.latest_diag = {"reason": "LSL_DISCONNECTED"}
                continue

            inlet = StreamInlet(streams[0], max_buflen=10)
            orig_sfreq = float(inlet.info().nominal_srate()) or target_sfreq
            conditioner = CausalEEGConditioner(
                n_channels=n_channels,
                sfreq=target_sfreq,
                lowcut=lowcut,
                highcut=highcut,
                order=order,
                reference=reference,
            )

            with state.lock:
                state.stream_connected = True
            if verbose:
                print(f"[LSL] Connected to '{stream_name}' (fs={orig_sfreq} Hz -> {target_sfreq} Hz).")

            last_sample_ts = time.monotonic()
            while not state.stop_event.is_set():
                samples, timestamps = inlet.pull_chunk(timeout=0.05, max_samples=256)
                if timestamps:
                    last_sample_ts = time.monotonic()
                    arr = np.asarray(samples, dtype=np.float32).T  # (C_in, N)
                    if arr.shape[0] < n_channels:
                        continue
                    arr = arr[:n_channels, :]
                    arr_200 = _resample_chunk(arr, orig_sfreq, target_sfreq)
                    conditioned = conditioner.process_chunk(arr_200)
                    with state.lock:
                        state.ring_buffer.write(conditioned)
                        state.total_samples_received += conditioned.shape[1]
                        state.stream_connected = True
                else:
                    if time.monotonic() - last_sample_ts > 2.0:
                        if verbose:
                            print("[LSL] Stream timeout detected. Resetting filter state & reconnecting...")
                        with state.lock:
                            state.stream_connected = False
                            state.latest_quality = 0.0
                            state.latest_diag = {"reason": "LSL_TIMEOUT"}
                        break
    except Exception as exc:
        state.worker_error = f"LSL worker crashed: {exc}"
        traceback.print_exc()


def branch_a_dsp_worker(
    state: SharedPipelineState,
    channels: list[str],
    target_sfreq: float,
    cfg: dict,
    osc_sender: NeuroOSCSender,
    calibrator: BaselineCalibrator,
    verbose: bool = False,
):
    """Branch A (10 Hz): Artifact gating + Welch PSD band powers + FAA/TBR -> OSC."""
    try:
        dsp_cfg = cfg.get("branch_a_dsp") or cfg.get("dsp") or {}
        art_cfg = cfg.get("artifact_gate") or cfg.get("artifacts") or {}

        win_sec = float(_cfg_get(dsp_cfg, ["window_sec", "win_sec"], 2.0))
        update_hz = float(_cfg_get(dsp_cfg, ["update_hz", "rate_hz"], 10.0))
        win_samples = int(round(win_sec * target_sfreq))
        period = 1.0 / update_hz

        amp_th = float(_cfg_get(art_cfg, ["amp_threshold_uv", "max_amplitude_uv", "amp_uv"], 110.0))
        slew_th = float(_cfg_get(art_cfg, ["slew_threshold_uv", "max_slew_uv", "slew_uv"], 50.0))
        flat_th = float(_cfg_get(art_cfg, ["flatline_std_uv", "min_std_uv", "flatline_uv"], 0.5))

        gate = ArtifactGate(
            amp_threshold_uv=amp_th,
            slew_threshold_uv=slew_th,
            flatline_std_uv=flat_th,
        )
        extractor = DSPFeatureExtractor(channel_names=channels, sfreq=target_sfreq)

        while not state.stop_event.is_set():
            t0 = time.monotonic()
            with state.lock:
                connected = state.stream_connected
                window = _read_buffer_window(state.ring_buffer, win_samples, state.total_samples_received)

            if not connected or window is None:
                with state.lock:
                    state.latest_quality = 0.0
                osc_sender.send_dsp_features({}, quality=0.0)
            else:
                quality, diag = gate.evaluate(window)
                with state.lock:
                    state.latest_quality = quality
                    state.latest_diag = diag

                if quality > 0.5:
                    raw_feats = extractor.extract(window)
                    calibrator.update_dsp(raw_feats)
                    feats = calibrator.normalize_dsp(raw_feats)
                    osc_sender.send_dsp_features(feats, quality=1.0)
                    if verbose:
                        cal_tag = f"CAL:{int(calibrator.progress*100)}%" if not calibrator.is_calibrated else "LIVE"
                        print(
                            f"[Branch A 10Hz | {cal_tag}] "
                            f"D={feats['delta']:.2f} T={feats['theta']:.2f} A={feats['alpha']:.2f} "
                            f"B={feats['beta']:.2f} G={feats['gamma']:.2f} | "
                            f"FAA={feats['faa']:+.2f} TBR={feats['tbr']:.2f}"
                        )
                else:
                    osc_sender.send_dsp_features({}, quality=0.0)
                    if verbose:
                        print(f"[Branch A 10Hz | HOLD] Artifact detected ({diag.get('reason')})")

            elapsed = time.monotonic() - t0
            time.sleep(max(0.001, period - elapsed))
    except Exception as exc:
        state.worker_error = f"Branch A DSP worker crashed: {exc}"
        traceback.print_exc()


def branch_b_reve_worker(
    state: SharedPipelineState,
    channels: list[str],
    target_sfreq: float,
    cfg: dict,
    ckpt_dir: Path,
    montage: str,
    osc_sender: NeuroOSCSender,
    calibrator: BaselineCalibrator,
    offline_backbone: bool = False,
    verbose: bool = False,
    reve_hz: float | None = None,
):
    """Branch B: Frozen REVE foundation encoder + Focus & Valence/Arousal heads -> OSC."""
    try:
        reve_cfg = cfg.get("branch_b_reve") or cfg.get("reve") or cfg.get("model") or {}
        win_sec = float(_cfg_get(reve_cfg, ["window_sec", "win_sec"], 3.0))
        if reve_hz is not None and reve_hz > 0:
            update_hz = float(reve_hz)
        else:
            update_hz = float(_cfg_get(reve_cfg, ["update_hz", "rate_hz"], 1.0))
        model_id = str(_cfg_get(reve_cfg, ["model_id", "backbone_id"], "brain-bzh/reve-base"))
        positions_id = str(_cfg_get(reve_cfg, ["positions_id"], "brain-bzh/reve-positions"))
        clip_std = float(_cfg_get(reve_cfg, ["clip_std"], 15.0))

        win_samples = int(round(win_sec * target_sfreq))
        period = 1.0 / update_hz

        backbone = REVEBackboneWrapper(
            channel_names=channels,
            model_id=model_id,
            positions_id=positions_id,
            use_pretrained=not offline_backbone,
            clip_std=clip_std,
        )
        device = backbone.device

        focus_head = FocusRestHead(embed_dim=backbone.embed_dim).to(device)
        affect_head = AffectiveRegressionHead(embed_dim=backbone.embed_dim).to(device)

        focus_ckpt = ckpt_dir / f"head_focus_{montage}.pt"
        affect_ckpt = ckpt_dir / f"head_affect_{montage}.pt"

        if focus_ckpt.exists():
            sd = torch.load(focus_ckpt, map_location=device)
            if sd.get("embed_dim") == backbone.embed_dim:
                focus_head.load_state_dict(sd["state_dict"])
                print(f"[Branch B] Loaded Focus/Rest checkpoint: {focus_ckpt}")
        else:
            print(f"[Branch B] Warning: {focus_ckpt} not found — using untrained initial head weights.")

        if affect_ckpt.exists():
            sd = torch.load(affect_ckpt, map_location=device)
            if sd.get("embed_dim") == backbone.embed_dim:
                affect_head.load_state_dict(sd["state_dict"])
                print(f"[Branch B] Loaded Valence/Arousal checkpoint: {affect_ckpt}")
        else:
            print(f"[Branch B] Warning: {affect_ckpt} not found — using untrained initial head weights.")

        focus_head.eval()
        affect_head.eval()
        last_valid_states = {"focus": 0.0, "valence": 0.5, "arousal": 0.5}

        while not state.stop_event.is_set():
            t0 = time.monotonic()
            with state.lock:
                quality = state.latest_quality
                window = _read_buffer_window(state.ring_buffer, win_samples, state.total_samples_received)

            if window is None or quality < 0.5:
                _emit_reve_states(osc_sender, 0.0, 0.5, 0.5, quality=0.0, last_valid=last_valid_states)
            else:
                x_tensor = torch.from_numpy(window).unsqueeze(0)  # (1, C, 600)
                with torch.no_grad():
                    emb = backbone(x_tensor)
                    raw_focus = float(focus_head.predict_proba(emb).item())
                    va = affect_head(emb).squeeze(0).cpu().numpy()
                    raw_valence, raw_arousal = float(va[0]), float(va[1])

                calibrator.update_states(raw_focus, raw_valence, raw_arousal)
                focus, valence, arousal = calibrator.normalize_states(raw_focus, raw_valence, raw_arousal)
                _emit_reve_states(osc_sender, focus, valence, arousal, quality=1.0, last_valid=last_valid_states)

                infer_ms = (time.monotonic() - t0) * 1000.0
                if verbose:
                    print(
                        f"[Branch B {update_hz:g}Hz | {infer_ms:5.1f} ms] "
                        f"Focus={focus:.2f} | Valence={valence:.2f} | Arousal={arousal:.2f}"
                    )

            elapsed = time.monotonic() - t0
            time.sleep(max(0.001, period - elapsed))
    except Exception as exc:
        state.worker_error = f"Branch B REVE worker crashed: {exc}"
        traceback.print_exc()


def main():
    parser = argparse.ArgumentParser(description="NeuroSoundscape Unified Real-Time EEG Engine (Milestone 5)")
    parser.add_argument("--montage", choices=["4ch", "8ch"], default="8ch")
    parser.add_argument("--config", type=str, default="config/pipeline_params.yaml")
    parser.add_argument("--osc-config", type=str, default="config/osc_mapping.yaml")
    parser.add_argument("--ckpt-dir", type=str, default="checkpoints")
    parser.add_argument("--calibrate-sec", type=float, default=15.0, help="Resting calibration duration (0 to skip)")
    parser.add_argument("--offline-backbone", action="store_true", help="Use local fallback encoder instead of HF")
    parser.add_argument("--reve-hz", type=float, default=1.0, help="REVE inference update rate in Hz (default: 1.0)")
    parser.add_argument("--torch-threads", type=int, default=2, help="Max CPU threads for PyTorch REVE (default: 2)")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    if args.torch_threads > 0:
        torch.set_num_threads(args.torch_threads)
        try:
            torch.set_num_interop_threads(1)
        except RuntimeError:
            pass

    with open(args.config, "r", encoding="utf-8") as f:
        cfg = yaml.safe_load(f)

    channels = cfg["montages"][args.montage]["channels"]
    lsl_cfg = cfg.get("lsl") or {}
    target_sfreq = float(_cfg_get(lsl_cfg, ["target_sfreq", "sfreq"], 200.0))
    stream_name = str(_cfg_get(lsl_cfg, ["stream_name"], "NeuroSoundscape_EEG_Raw"))

    dsp_cfg = cfg.get("branch_a_dsp") or cfg.get("dsp") or {}
    update_hz = float(_cfg_get(dsp_cfg, ["update_hz", "rate_hz"], 10.0))
    cal_windows = int(round(args.calibrate_sec * update_hz))
    calibrator = BaselineCalibrator(target_windows=max(1, cal_windows))
    if args.calibrate_sec <= 0:
        calibrator.is_calibrated = True

    osc_sender = NeuroOSCSender(args.osc_config)
    state = SharedPipelineState(n_channels=len(channels), target_sfreq=target_sfreq)

    t_lsl = threading.Thread(
        target=lsl_receiver_worker,
        args=(state, stream_name, len(channels), target_sfreq, cfg, args.verbose),
        daemon=True,
    )
    t_dsp = threading.Thread(
        target=branch_a_dsp_worker,
        args=(state, channels, target_sfreq, cfg, osc_sender, calibrator, args.verbose),
        daemon=True,
    )
    t_reve = threading.Thread(
        target=branch_b_reve_worker,
        args=(
            state,
            channels,
            target_sfreq,
            cfg,
            Path(args.ckpt_dir),
            args.montage,
            osc_sender,
            calibrator,
            args.offline_backbone,
            args.verbose,
            args.reve_hz,
        ),
        daemon=True,
    )

    print(
        f"[NeuroSoundscape] Starting Dual-Branch Engine ({args.montage}: {channels} | "
        f"REVE={args.reve_hz:g}Hz, torch_threads={torch.get_num_threads()})..."
    )
    t_lsl.start()
    t_dsp.start()
    t_reve.start()

    try:
        while True:
            if state.worker_error:
                raise RuntimeError(state.worker_error)
            time.sleep(0.5)
    except KeyboardInterrupt:
        print("\n[NeuroSoundscape] Shutting down gracefully...")
        state.stop_event.set()
        t_lsl.join(timeout=2.0)
        t_dsp.join(timeout=2.0)
        t_reve.join(timeout=2.0)


if __name__ == "__main__":
    main()
