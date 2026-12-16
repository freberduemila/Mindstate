import threading
import time
from collections import defaultdict
from pathlib import Path
import numpy as np
import yaml
from pylsl import StreamInfo, StreamOutlet
from pythonosc.dispatcher import Dispatcher
from pythonosc.osc_server import BlockingOSCUDPServer
from pythonosc.udp_client import SimpleUDPClient

from bridge.osc_sender import NeuroOSCSender
from main_realtime import SharedPipelineState, branch_a_dsp_worker, branch_b_reve_worker, lsl_receiver_worker
from models.baseline_calibrator import BaselineCalibrator


def run_stress_test():
    print("=== NeuroSoundscape Real-Time Robustness & Stress Test ===")
    with open("config/pipeline_params.yaml", "r", encoding="utf-8") as f:
        cfg = yaml.safe_load(f)

    montage = "8ch"
    channels = cfg["montages"][montage]["channels"]
    n_ch = len(channels)
    sfreq = 200.0
    test_stream_name = "NeuroSoundscape_StressTest_EEG"
    test_osc_port = 19000

    # 1. Start local OSC receiver capturing ALL /eeg/... multi-level paths via default handler
    received = defaultdict(list)
    recv_lock = threading.Lock()

    disp = Dispatcher()
    disp.set_default_handler(lambda addr, *args: _record_osc(received, recv_lock, addr, args))
    server = BlockingOSCUDPServer(("127.0.0.1", test_osc_port), disp)
    t_srv = threading.Thread(target=server.serve_forever, daemon=True)
    t_srv.start()

    # Override OSC sender clients dict to point to loopback test port
    osc_sender = NeuroOSCSender("config/osc_mapping.yaml")
    osc_sender.clients = {"stress_listener": SimpleUDPClient("127.0.0.1", test_osc_port)}

    calibrator = BaselineCalibrator(target_windows=10)
    state = SharedPipelineState(n_channels=n_ch, target_sfreq=sfreq)

    t_lsl = threading.Thread(
        target=lsl_receiver_worker,
        args=(state, test_stream_name, n_ch, sfreq, cfg, False),
        daemon=True,
    )
    t_dsp = threading.Thread(
        target=branch_a_dsp_worker,
        args=(state, channels, sfreq, cfg, osc_sender, calibrator, False),
        daemon=True,
    )
    t_reve = threading.Thread(
        target=branch_b_reve_worker,
        args=(state, channels, sfreq, cfg, Path("checkpoints"), montage, osc_sender, calibrator, True, False),
        daemon=True,
    )
    t_lsl.start()
    t_dsp.start()
    t_reve.start()

    def create_outlet():
        info = StreamInfo(test_stream_name, "EEG", n_ch, sfreq, "float32", "stress_uid")
        return StreamOutlet(info)

    outlet = create_outlet()
    time.sleep(1.2)

    # Phase 1: Resting Baseline (high Alpha 10 Hz) -> 4 seconds (fills 2s DSP & 3s REVE windows)
    print("[Phase 1/4] Streaming 4s Resting State (10 Hz Alpha)...")
    _stream_regime(outlet, n_ch, sfreq, duration_sec=4.0, regime="rest")
    assert state.stream_connected, "LSL receiver failed to connect!"
    with recv_lock:
        assert len(received["/eeg/status/quality"]) > 0, f"No OSC quality packets received! Keys: {list(received.keys())}"

    # Phase 2: Violent Blink & Flatline Artifacts -> 3 seconds
    print("[Phase 2/4] Injecting violent 180 uV blink spikes & electrode flatline...")
    _stream_regime(outlet, n_ch, sfreq, duration_sec=3.0, regime="artifact")
    with recv_lock:
        qualities = [v[0] for v in received["/eeg/status/quality"][-15:]]
    assert 0.0 in qualities, f"ArtifactGate failed to flag quality=0.0 during spikes! Got {qualities}"

    # Verify Sample-and-Hold froze alpha during quality=0.0
    with recv_lock:
        alpha_vals = [v[0] for v in received["/eeg/bands/alpha"][-10:]]
    assert len(alpha_vals) >= 5, f"Expected >=5 alpha packets, got {len(alpha_vals)}"
    assert len(set(round(a, 5) for a in alpha_vals[-5:])) == 1, f"Sample-and-Hold failed to freeze Alpha: {alpha_vals[-5:]}"

    # Phase 3: Active Focus State (high Beta 22 Hz + Frontal Theta 6 Hz) -> 4 seconds
    print("[Phase 3/4] Transitioning to 4s Active Focus State (Beta + Frontal Theta)...")
    _stream_regime(outlet, n_ch, sfreq, duration_sec=4.0, regime="focus")
    with recv_lock:
        focus_preds = [v[0] for v in received["/eeg/states/focus"]]
        assert len(focus_preds) > 0, "No REVE /eeg/states/focus packets received!"
        assert all(np.isfinite(p) and 0.0 <= p <= 1.0 for p in focus_preds), "Invalid REVE focus output range!"

    # Phase 4: LSL Stream Drop & Reconnect Resilience -> 4 seconds
    print("[Phase 4/4] Simulating abrupt LSL disconnect & reconnect...")
    del outlet
    time.sleep(2.6)  # Exceeds 2.0s timeout threshold
    assert not state.stream_connected, "Receiver did not detect LSL disconnect!"

    outlet = create_outlet()
    time.sleep(1.0)
    _stream_regime(outlet, n_ch, sfreq, duration_sec=2.5, regime="rest")
    assert state.stream_connected, "Receiver failed to auto-reconnect after LSL drop!"

    state.stop_event.set()
    server.shutdown()
    del outlet
    print("\n=== ALL 4 REAL-TIME ROBUSTNESS SCENARIOS PASSED ===")


def _record_osc(received, lock, addr, args):
    with lock:
        received[addr].append(args)


def _stream_regime(outlet: StreamOutlet, n_ch: int, sfreq: float, duration_sec: float, regime: str):
    chunk_size = 10  # 50 ms chunks @ 200 Hz
    n_chunks = int((duration_sec * sfreq) / chunk_size)
    scales = np.linspace(0.7, 1.3, n_ch)[:, None]
    rng = np.random.default_rng(42)

    for idx in range(n_chunks):
        t = (idx * chunk_size + np.arange(chunk_size)) / sfreq
        if regime == "rest":
            sig = scales * (25.0 * np.sin(2 * np.pi * 10.0 * t))[None, :] + rng.normal(0, 2.0, (n_ch, chunk_size))
        elif regime == "focus":
            sig = (
                scales * (18.0 * np.sin(2 * np.pi * 22.0 * t))[None, :]
                + scales * (12.0 * np.sin(2 * np.pi * 6.0 * t))[None, :]
                + rng.normal(0, 2.5, (n_ch, chunk_size))
            )
        elif regime == "artifact":
            sig = rng.normal(0, 2.0, (n_ch, chunk_size))
            if idx % 2 == 0:
                sig[0, :] += 180.0  # Blink spike > 110 uV
            else:
                sig[1, :] = 0.0  # Flatline channel
        else:
            sig = np.zeros((n_ch, chunk_size))

        outlet.push_chunk(sig.T.astype(np.float32).tolist())
        time.sleep(chunk_size / sfreq)


if __name__ == "__main__":
    run_stress_test()
