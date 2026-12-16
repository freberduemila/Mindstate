import re
import argparse
from pathlib import Path
import yaml
import numpy as np
import mne
from training.dataset_utils import CausalOfflinePreprocessor


def load_eegmat_subject_edf(edf_path: Path, target_channels: list[str]) -> tuple[np.ndarray, float]:
    """Loads an EEGMAT .edf file and returns (n_channels, n_samples) in uV + original sfreq."""
    raw = mne.io.read_raw_edf(str(edf_path), preload=True, verbose=False)
    rename_map = {ch: ch.replace("EEG ", "").replace("-Ref", "").strip() for ch in raw.ch_names}
    raw.rename_channels(rename_map)
    raw.pick(target_channels)
    sfreq = float(raw.info["sfreq"])
    data_uv = raw.get_data() * 1e6
    return data_uv.astype(np.float32), sfreq


def generate_mock_eegmat(
    n_subjects: int,
    channels: list[str],
    sfreq: float = 200.0,
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Generates realistic synthetic Rest vs. Focus windows to test training code without files."""
    rng = np.random.default_rng(42)
    win_samples = int(3.0 * sfreq)
    t = np.arange(win_samples) / sfreq
    X_list, y_list, subj_list = [], [], []

    for subj in range(n_subjects):
        subj_gain = rng.uniform(0.8, 1.25)
        for label in [0, 1]:  # 0 = Rest (higher Alpha), 1 = Mental Arithmetic Focus (higher Beta/Theta)
            for _ in range(30):
                win = np.zeros((len(channels), win_samples), dtype=np.float32)
                for c_idx, ch in enumerate(channels):
                    alpha_amp = 16.0 if label == 0 else 5.0
                    beta_amp = 4.0 if label == 0 else 13.0
                    theta_amp = 6.0 if (label == 1 and ch in ["Fp1", "Fp2", "F3", "F4"]) else 4.0
                    sig = (
                        alpha_amp * np.sin(2 * np.pi * 10.0 * t + rng.uniform(0, 6.28))
                        + beta_amp * np.sin(2 * np.pi * 20.0 * t + rng.uniform(0, 6.28))
                        + theta_amp * np.sin(2 * np.pi * 6.0 * t + rng.uniform(0, 6.28))
                        + rng.normal(0, 3.5, win_samples)
                    )
                    win[c_idx] = sig * subj_gain
                X_list.append(win)
                y_list.append(label)
                subj_list.append(subj)

    return np.stack(X_list), np.array(y_list, dtype=np.int64), np.array(subj_list, dtype=np.int64)


def prepare_eegmat(
    raw_dir: str = "data/eegmat",
    out_dir: str = "data/processed",
    montage: str = "8ch",
    config_path: str = "config/pipeline_params.yaml",
    balance_per_subject: bool = True,
    synthetic_test: bool = False,
):
    with open(config_path, "r", encoding="utf-8") as f:
        cfg = yaml.safe_load(f)

    channels = cfg["montages"][montage]["channels"]
    reference = cfg["montages"][montage]["reference"]
    target_sfreq = float(cfg["lsl"]["target_sfreq"])
    win_sec = float(cfg["windows"]["reve_window_seconds"])

    out_path = Path(out_dir)
    out_path.mkdir(parents=True, exist_ok=True)
    out_file = out_path / f"eegmat_{montage}.npz"

    if synthetic_test:
        print(f"[EEGMAT] Generating synthetic benchmark dataset ({montage})...")
        X, y, subjects = generate_mock_eegmat(n_subjects=12, channels=channels, sfreq=target_sfreq)
        np.savez_compressed(out_file, X=X, y=y, subjects=subjects, channels=np.array(channels))
        print(f"[EEGMAT] Saved synthetic dataset to {out_file}: X={X.shape}, y={y.shape}")
        return

    preproc = CausalOfflinePreprocessor(
        channel_names=channels,
        target_sfreq=target_sfreq,
        lowcut=cfg["conditioning"]["bandpass_low"],
        highcut=cfg["conditioning"]["bandpass_high"],
        order=cfg["conditioning"]["filter_order"],
        reference=reference,
        amp_threshold_uv=cfg["conditioning"]["artifact_amp_uv"],
        slew_threshold_uv=cfg["conditioning"]["artifact_slew_uv"],
        flatline_std_uv=cfg["conditioning"]["artifact_flatline_uv"],
    )

    raw_path = Path(raw_dir)
    edf_files = sorted(raw_path.glob("Subject*_*.edf"))
    if not edf_files:
        raise FileNotFoundError(
            f"No SubjectXX_1.edf / SubjectXX_2.edf files found in '{raw_dir}'. "
            "Download EEGMAT from PhysioNet or run with --synthetic-test."
        )

    # Group files by subject ID: *_1.edf -> Rest (0), *_2.edf -> Mental Arithmetic Focus (1)
    subject_map = {}
    for fpath in edf_files:
        match = re.match(r"Subject(\d+)_([12])\.edf$", fpath.name, re.IGNORECASE)
        if match:
            subj_id = int(match.group(1))
            cond = 0 if match.group(2) == "1" else 1
            subject_map.setdefault(subj_id, {})[cond] = fpath

    X_all, y_all, subj_all = [], [], []
    rng = np.random.default_rng(42)

    for subj_id in sorted(subject_map.keys()):
        cond_files = subject_map[subj_id]
        if 0 not in cond_files or 1 not in cond_files:
            continue

        subj_windows = {}
        for cond in [0, 1]:
            raw_uv, orig_sfreq = load_eegmat_subject_edf(cond_files[cond], channels)
            res_uv = preproc.resample_to_target(raw_uv, orig_sfreq)
            clean_uv = preproc.filter_and_reference(res_uv)
            # Use 1.0s stride on Rest (180s) and 0.5s stride on Focus (60s) to yield balanced counts
            stride = 1.0 if cond == 0 else 0.5
            wins = preproc.extract_windows(clean_uv, window_sec=win_sec, stride_sec=stride, reject_artifacts=True)
            subj_windows[cond] = wins

        n0, n1 = len(subj_windows[0]), len(subj_windows[1])
        if n0 == 0 or n1 == 0:
            print(f"[EEGMAT] Skipping Subject {subj_id:02d} (insufficient clean windows: rest={n0}, focus={n1})")
            continue

        if balance_per_subject:
            n_min = min(n0, n1)
            idx0 = rng.choice(n0, size=n_min, replace=False)
            idx1 = rng.choice(n1, size=n_min, replace=False)
            subj_windows[0] = subj_windows[0][idx0]
            subj_windows[1] = subj_windows[1][idx1]

        for cond in [0, 1]:
            w = subj_windows[cond]
            X_all.append(w)
            y_all.append(np.full(len(w), cond, dtype=np.int64))
            subj_all.append(np.full(len(w), subj_id, dtype=np.int64))

        print(f"[EEGMAT] Subject {subj_id:02d}: Rest={len(subj_windows[0])} | Focus={len(subj_windows[1])} clean windows")

    X = np.concatenate(X_all, axis=0)
    y = np.concatenate(y_all, axis=0)
    subjects = np.concatenate(subj_all, axis=0)

    np.savez_compressed(out_file, X=X, y=y, subjects=subjects, channels=np.array(channels))
    print(f"[EEGMAT] Done! Saved {out_file} -> X={X.shape}, Rest={(y==0).sum()}, Focus={(y==1).sum()}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Prepare EEGMAT dataset for REVE training")
    parser.add_argument("--raw-dir", type=str, default="data/eegmat")
    parser.add_argument("--out-dir", type=str, default="data/processed")
    parser.add_argument("--montage", choices=["4ch", "8ch"], default="8ch")
    parser.add_argument("--synthetic-test", action="store_true", help="Generate mock EEGMAT dataset to test pipeline")
    args = parser.parse_args()

    prepare_eegmat(
        raw_dir=args.raw_dir,
        out_dir=args.out_dir,
        montage=args.montage,
        synthetic_test=args.synthetic_test,
    )
