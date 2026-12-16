import pickle
import argparse
from pathlib import Path
import yaml
import numpy as np
from training.dataset_utils import CausalOfflinePreprocessor


DEAP_32_CHANNELS = [
    "Fp1", "AF3", "F3", "F7", "FC5", "FC1", "C3", "T7",
    "CP5", "CP1", "P3", "P7", "PO3", "O1", "Oz", "Pz",
    "Fp2", "AF4", "Fz", "F4", "F8", "FC6", "FC2", "Cz",
    "C4", "T8", "CP6", "CP2", "P4", "P8", "PO4", "O2",
]


def generate_mock_deap(
    n_subjects: int,
    channels: list[str],
    sfreq: float = 200.0,
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Generates realistic synthetic Valence/Arousal windows to test training without DEAP files."""
    rng = np.random.default_rng(123)
    win_samples = int(3.0 * sfreq)
    t = np.arange(win_samples) / sfreq
    X_list, y_list, subj_list = [], [], []

    for subj in range(n_subjects):
        for _ in range(40):
            valence = float(rng.uniform(0.0, 1.0))
            arousal = float(rng.uniform(0.0, 1.0))
            win = np.zeros((len(channels), win_samples), dtype=np.float32)

            for c_idx, ch in enumerate(channels):
                # Simulate frontal alpha asymmetry (FAA) correlated with valence
                asym = (valence - 0.5) * 6.0 if ch in ["F4", "Fp2"] else (-(valence - 0.5) * 6.0 if ch in ["F3", "Fp1"] else 0.0)
                alpha_amp = max(2.0, 14.0 * (1.0 - arousal) + asym)
                beta_amp = 3.0 + 13.0 * arousal
                sig = (
                    alpha_amp * np.sin(2 * np.pi * 10.5 * t + rng.uniform(0, 6.28))
                    + beta_amp * np.sin(2 * np.pi * 21.0 * t + rng.uniform(0, 6.28))
                    + rng.normal(0, 3.5, win_samples)
                )
                win[c_idx] = sig

            X_list.append(win)
            # Targets: [Valence, Arousal, Dominance] normalized in [0, 1]
            dominance = float(np.clip(0.5 * valence + 0.5 * (1.0 - arousal) + rng.normal(0, 0.08), 0.0, 1.0))
            y_list.append([valence, arousal, dominance])
            subj_list.append(subj)

    return np.stack(X_list), np.array(y_list, dtype=np.float32), np.array(subj_list, dtype=np.int64)


def prepare_deap(
    raw_dir: str = "data/deap",
    out_dir: str = "data/processed",
    montage: str = "8ch",
    config_path: str = "config/pipeline_params.yaml",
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
    out_file = out_path / f"deap_{montage}.npz"

    if synthetic_test:
        print(f"[DEAP] Generating synthetic affective benchmark dataset ({montage})...")
        X, y, subjects = generate_mock_deap(n_subjects=12, channels=channels, sfreq=target_sfreq)
        np.savez_compressed(out_file, X=X, y=y, subjects=subjects, channels=np.array(channels))
        print(f"[DEAP] Saved synthetic dataset to {out_file}: X={X.shape}, y={y.shape} [Valence, Arousal, Dominance]")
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
    dat_files = sorted(raw_path.glob("s*.dat"))
    if not dat_files:
        raise FileNotFoundError(
            f"No s01.dat .. s32.dat files found in '{raw_dir}'. "
            "Place DEAP preprocessed .dat files there or run with --synthetic-test."
        )

    ch_indices = [DEAP_32_CHANNELS.index(ch) for ch in channels]
    X_all, y_all, subj_all = [], [], []

    for fpath in dat_files:
        subj_id = int("".join(filter(str.isdigit, fpath.stem)))
        with open(fpath, "rb") as f:
            subj_dict = pickle.load(f, encoding="latin1")

        # data: (40 trials, 40 channels, 8064 samples @ 128 Hz = 63s)
        # labels: (40 trials, 4 ratings: Valence, Arousal, Dominance, Liking in [1..9])
        data = subj_dict["data"]
        labels = subj_dict["labels"]

        subj_win_count = 0
        for trial_idx in range(data.shape[0]):
            trial_uv = data[trial_idx, ch_indices, :].astype(np.float32)

            # Resample 128 Hz -> 200 Hz and apply causal bandpass + local CAR
            res_uv = preproc.resample_to_target(trial_uv, orig_sfreq=128.0)
            clean_uv = preproc.filter_and_reference(res_uv)

            # Discard first 3s pre-trial baseline + initial 12s transient -> use last 48s of stimulus
            start_sample = int(15.0 * target_sfreq)
            stimulus_uv = clean_uv[:, start_sample:]

            wins = preproc.extract_windows(
                stimulus_uv,
                window_sec=win_sec,
                stride_sec=2.0,
                reject_artifacts=True,
            )
            if len(wins) == 0:
                continue

            # Normalize [1, 9] subjective ratings into [0.0, 1.0]
            val = float(np.clip((labels[trial_idx, 0] - 1.0) / 8.0, 0.0, 1.0))
            aro = float(np.clip((labels[trial_idx, 1] - 1.0) / 8.0, 0.0, 1.0))
            dom = float(np.clip((labels[trial_idx, 2] - 1.0) / 8.0, 0.0, 1.0))
            target_vec = np.tile(np.array([val, aro, dom], dtype=np.float32), (len(wins), 1))

            X_all.append(wins)
            y_all.append(target_vec)
            subj_all.append(np.full(len(wins), subj_id, dtype=np.int64))
            subj_win_count += len(wins)

        print(f"[DEAP] Subject {subj_id:02d}: extracted {subj_win_count} clean stimulus windows")

    X = np.concatenate(X_all, axis=0)
    y = np.concatenate(y_all, axis=0)
    subjects = np.concatenate(subj_all, axis=0)

    np.savez_compressed(out_file, X=X, y=y, subjects=subjects, channels=np.array(channels))
    print(f"[DEAP] Done! Saved {out_file} -> X={X.shape}, y={y.shape} [Valence, Arousal, Dominance]")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Prepare DEAP dataset for REVE training")
    parser.add_argument("--raw-dir", type=str, default="data/deap")
    parser.add_argument("--out-dir", type=str, default="data/processed")
    parser.add_argument("--montage", choices=["4ch", "8ch"], default="8ch")
    parser.add_argument("--synthetic-test", action="store_true", help="Generate mock DEAP dataset to test pipeline")
    args = parser.parse_args()

    prepare_deap(
        raw_dir=args.raw_dir,
        out_dir=args.out_dir,
        montage=args.montage,
        synthetic_test=args.synthetic_test,
    )
