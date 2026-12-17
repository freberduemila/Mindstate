import sys
import time
import argparse
from pathlib import Path

import yaml

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

from bridge.osc_sender import NeuroOSCSender
from processing.ring_buffer import CircularEEGBuffer, LSLReceiverThread
from processing.filters import CausalEEGConditioner
from processing.artifact_gate import ArtifactGate
from processing.dsp_features import DSPFeatureExtractor


def main():
    parser = argparse.ArgumentParser(description="NeuroSoundscape Real-Time DSP Engine (Milestone 2)")
    parser.add_argument("--montage", choices=["4ch", "8ch"], default="8ch")
    parser.add_argument("--config", type=str, default=str(ROOT_DIR / "config" / "pipeline_params.yaml"))
    parser.add_argument("--osc-config", type=str, default=str(ROOT_DIR / "config" / "osc_mapping.yaml"))
    parser.add_argument("--verbose", action="store_true", help="Print live band powers & quality")
    args = parser.parse_args()

    with open(args.config, "r", encoding="utf-8") as f:
        cfg = yaml.safe_load(f)

    sfreq = float(cfg["lsl"]["target_sfreq"])
    stream_name = cfg["lsl"]["stream_name"]
    channels = cfg["montages"][args.montage]["channels"]
    reference = cfg["montages"][args.montage]["reference"]
    n_channels = len(channels)

    buffer_samples = int(cfg["windows"]["buffer_seconds"] * sfreq)
    dsp_win_samples = int(cfg["windows"]["dsp_window_seconds"] * sfreq)
    dsp_hop_sec = float(cfg["windows"]["dsp_hop_seconds"])

    # 1. Initialize Ring Buffer & Causal Conditioner
    ring_buffer = CircularEEGBuffer(n_channels=n_channels, capacity_samples=buffer_samples)
    conditioner = CausalEEGConditioner(
        n_channels=n_channels,
        sfreq=sfreq,
        lowcut=cfg["conditioning"]["bandpass_low"],
        highcut=cfg["conditioning"]["bandpass_high"],
        order=cfg["conditioning"]["filter_order"],
        reference=reference,
    )

    # 2. Initialize Artifact Gate, DSP Extractor & OSC Sender
    artifact_gate = ArtifactGate(
        amp_threshold_uv=cfg["conditioning"]["artifact_amp_uv"],
        slew_threshold_uv=cfg["conditioning"]["artifact_slew_uv"],
        flatline_std_uv=cfg["conditioning"]["artifact_flatline_uv"],
    )
    dsp_extractor = DSPFeatureExtractor(
        channel_names=channels,
        sfreq=sfreq,
        bands_hz=cfg["bands_hz"],
    )
    osc_sender = NeuroOSCSender(config_path=args.osc_config)

    # 3. Start Background LSL Receiver
    lsl_thread = LSLReceiverThread(
        stream_name=stream_name,
        ring_buffer=ring_buffer,
        conditioner=conditioner,
    )
    lsl_thread.start()

    print(f"[DSP Engine] Waiting for {cfg['windows']['dsp_window_seconds']}s of EEG data to fill buffer...")
    while not ring_buffer.is_ready(dsp_win_samples):
        time.sleep(0.05)

    print(f"[DSP Engine] Running at {1.0 / dsp_hop_sec:.1f} Hz ({args.montage}: {channels}). Ctrl+C to stop.")

    try:
        while True:
            t_start = time.perf_counter()

            window = ring_buffer.read_latest(dsp_win_samples)
            quality, diag = artifact_gate.evaluate(window)

            if quality > 0.0:
                features = dsp_extractor.extract(window)
                osc_sender.send_dsp_features(features, quality=1.0)
                if args.verbose:
                    print(
                        f"[OK] d={features['delta']:.2f} t={features['theta']:.2f} "
                        f"a={features['alpha']:.2f} b={features['beta']:.2f} "
                        f"g={features['gamma']:.2f} | FAA={features['faa']:+.2f} TBR={features['tbr']:.2f}"
                    )
            else:
                # Trigger Sample-and-Hold in OSC sender
                osc_sender.send_dsp_features({}, quality=0.0)
                if args.verbose:
                    print(
                        f"[HOLD - {diag['reason']}] amp={diag['max_abs_amp_uv']}uV "
                        f"slew={diag['max_slew_uv']}uV std={diag['min_channel_std_uv']}uV"
                    )

            elapsed = time.perf_counter() - t_start
            sleep_time = dsp_hop_sec - elapsed
            if sleep_time > 0:
                time.sleep(sleep_time)

    except KeyboardInterrupt:
        print("\n[DSP Engine] Shutting down...")
        lsl_thread.stop()


if __name__ == "__main__":
    main()
