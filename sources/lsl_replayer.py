import time
import argparse
import pickle
import yaml
import numpy as np
import mne
from pathlib import Path
from pylsl import StreamInfo, StreamOutlet


class EEGStreamReplayer:
    def __init__(self, montage: str = "8ch", config_path: str = "config/pipeline_params.yaml"):
        with open(config_path, "r", encoding="utf-8") as f:
            self.cfg = yaml.safe_load(f)

        self.sfreq = float(self.cfg["lsl"]["target_sfreq"])
        self.chunk_size = int(self.cfg["lsl"]["chunk_size"])
        self.channels = self.cfg["montages"][montage]["channels"]
        self.n_channels = len(self.channels)

        info = StreamInfo(
            name=self.cfg["lsl"]["stream_name"],
            type=self.cfg["lsl"]["stream_type"],
            channel_count=self.n_channels,
            nominal_srate=self.sfreq,
            channel_format="float32",
            source_id=f"neurosoundscape_{montage}",
        )
        chns = info.desc().append_child("channels")
        for ch_name in self.channels:
            c = chns.append_child("channel")
            c.append_child_value("label", ch_name)
            c.append_child_value("unit", "microvolts")
            c.append_child_value("type", "EEG")

        self.outlet = StreamOutlet(info, chunk_size=self.chunk_size)
        print(f"[LSL] Stream '{self.cfg['lsl']['stream_name']}' active: {self.n_channels} ch @ {self.sfreq} Hz")

    def load_eegmat_edf(self, file_path: str) -> np.ndarray:
        """Loads an EEGMAT (.edf) trace, picks channels, resamples to 200 Hz and converts to uV."""
        raw = mne.io.read_raw_edf(file_path, preload=True, verbose=False)
        rename_map = {ch: ch.replace("EEG ", "").replace("-Ref", "").strip() for ch in raw.ch_names}
        raw.rename_channels(rename_map)
        raw.pick(self.channels)
        raw.resample(self.sfreq, verbose=False)
        data_uv = raw.get_data() * 1e6
        return data_uv.astype(np.float32)

    def _resample_deap_trial(self, trial_eeg: np.ndarray) -> np.ndarray:
        """Resamples a single DEAP trial (n_channels, n_samples @ 128 Hz) to self.sfreq in uV."""
        info = mne.create_info(self.channels, sfreq=128.0, ch_types="eeg")
        raw = mne.io.RawArray(trial_eeg * 1e-6, info, verbose=False)
        raw.resample(self.sfreq, verbose=False)
        return (raw.get_data() * 1e6).astype(np.float32)

    def load_deap_trials(
        self, file_path: str, trial_idx: int | None = None
    ) -> list[tuple[int, np.ndarray, np.ndarray | None]]:
        """
        Loads a DEAP (.bdf or preprocessed .dat) file and returns a list of
        (trial_index, data_uv, labels_1_to_9_or_None).
        When trial_idx is None on a .dat file, all 40 trials are loaded in order.
        """
        path = Path(file_path)
        if path.suffix == ".bdf":
            raw = mne.io.read_raw_bdf(str(path), preload=True, verbose=False)
            raw.pick(self.channels)
            raw.resample(self.sfreq, verbose=False)
            return [(0, (raw.get_data() * 1e6).astype(np.float32), None)]
        elif path.suffix == ".dat":
            with open(path, "rb") as f:
                subject_data = pickle.load(f, encoding="latin1")
            deap_32 = [
                "Fp1", "AF3", "F3", "F7", "FC5", "FC1", "C3", "T7",
                "CP5", "CP1", "P3", "P7", "PO3", "O1", "Oz", "Pz",
                "Fp2", "AF4", "Fz", "F4", "F8", "FC6", "FC2", "Cz",
                "C4", "T8", "CP6", "CP2", "P4", "P8", "PO4", "O2"
            ]
            indices = [deap_32.index(ch) for ch in self.channels]
            all_data = subject_data["data"]
            all_labels = subject_data.get("labels")
            n_trials = int(all_data.shape[0])

            if trial_idx is not None:
                if not (0 <= trial_idx < n_trials):
                    raise ValueError(f"trial_idx must be in [0, {n_trials - 1}], got {trial_idx}")
                selected = [trial_idx]
            else:
                selected = list(range(n_trials))

            print(f"[LSL] Loading {len(selected)} DEAP trial(s) from '{path.name}'...")
            trials: list[tuple[int, np.ndarray, np.ndarray | None]] = []
            for idx in selected:
                trial_eeg = all_data[idx, indices, :]
                data_uv = self._resample_deap_trial(trial_eeg)
                label = all_labels[idx] if all_labels is not None else None
                trials.append((idx, data_uv, label))
            return trials
        else:
            raise ValueError(f"Unsupported format: {path.suffix}")

    def load_deap_file(self, file_path: str, trial_idx: int = 0) -> np.ndarray:
        """Loads a single DEAP trial (.bdf or preprocessed .dat) and returns (n_channels, n_samples) in uV."""
        return self.load_deap_trials(file_path, trial_idx=trial_idx)[0][1]

    def generate_synthetic_data(self, duration_sec: float = 120.0, inject_artifacts: bool = False) -> np.ndarray:
        """Generates realistic multi-band synthetic EEG with slow state modulation."""
        n_samples = int(duration_sec * self.sfreq)
        t = np.arange(n_samples) / self.sfreq
        data = np.zeros((self.n_channels, n_samples), dtype=np.float32)

        state_mod = 0.5 * (1.0 + np.sin(2 * np.pi * (1.0 / 20.0) * t))

        for ch_idx, ch_name in enumerate(self.channels):
            phase_shift = ch_idx * 0.4
            delta = 12.0 * np.sin(2 * np.pi * 2.0 * t + phase_shift)
            theta = 8.0 * np.sin(2 * np.pi * 6.0 * t + phase_shift)
            alpha = (18.0 * (1.0 - state_mod) + 4.0) * np.sin(2 * np.pi * 10.5 * t + phase_shift)
            beta = (3.0 + 14.0 * state_mod) * np.sin(2 * np.pi * 20.0 * t + phase_shift)
            gamma = (1.5 + 4.0 * state_mod) * np.sin(2 * np.pi * 36.0 * t + phase_shift)
            pink_noise = np.random.normal(0, 4.0, n_samples)

            sig = delta + theta + alpha + beta + gamma + pink_noise

            if inject_artifacts and ch_name in ["Fp1", "Fp2"]:
                for blink_t in range(8, int(duration_sec), 12):
                    idx0 = int(blink_t * self.sfreq)
                    idx1 = min(n_samples, idx0 + int(0.35 * self.sfreq))
                    blink_wave = 140.0 * np.sin(np.pi * np.linspace(0, 1, idx1 - idx0))
                    sig[idx0:idx1] += blink_wave

            data[ch_idx] = sig

        return data

    def stream_loop(self, data: np.ndarray, loop: bool = True):
        """Streams data in real time in chunk_size packets."""
        n_samples = data.shape[1]
        dt = self.chunk_size / self.sfreq
        idx = 0
        print("[LSL] Streaming started. Press Ctrl+C to stop.")

        try:
            while True:
                next_t = time.perf_counter() + dt
                end_idx = idx + self.chunk_size

                if end_idx <= n_samples:
                    chunk = data[:, idx:end_idx]
                    idx = end_idx
                else:
                    if not loop:
                        break
                    part1 = data[:, idx:]
                    rem = self.chunk_size - part1.shape[1]
                    part2 = data[:, :rem]
                    chunk = np.hstack([part1, part2])
                    idx = rem

                self.outlet.push_chunk(chunk.T.tolist())

                sleep_time = next_t - time.perf_counter()
                if sleep_time > 0:
                    time.sleep(sleep_time)
        except KeyboardInterrupt:
            print("\n[LSL] Streaming stopped by user.")


    def stream_trials(
        self,
        trials: list[tuple[int, np.ndarray, np.ndarray | None]],
        loop: bool = True,
    ):
        """Streams a sequence of trials in real time, printing each trial's ground-truth labels, then loops."""
        if not trials:
            raise ValueError("No trials to stream.")

        total = len(trials)
        print(f"[LSL] Streaming {total} trial(s) in sequence (loop={loop}). Press Ctrl+C to stop.")

        try:
            cycle = 0
            while True:
                cycle += 1
                if cycle > 1:
                    print(f"[LSL] Completed all {total} trials — starting cycle {cycle}.")

                for pos, (trial_idx, data, label) in enumerate(trials, start=1):
                    n_samples = data.shape[1]
                    dur_sec = n_samples / self.sfreq
                    if label is not None and len(label) >= 4:
                        v, a, d, l = (float(label[0]), float(label[1]), float(label[2]), float(label[3]))
                        vn = max(0.0, min(1.0, (v - 1.0) / 8.0))
                        an = max(0.0, min(1.0, (a - 1.0) / 8.0))
                        dn = max(0.0, min(1.0, (d - 1.0) / 8.0))
                        print(
                            f"[LSL] Trial {pos}/{total} (idx={trial_idx}, {dur_sec:.1f}s) | "
                            f"Valence={v:.2f} ({vn:.2f}) | Arousal={a:.2f} ({an:.2f}) | "
                            f"Dominance={d:.2f} ({dn:.2f}) | Liking={l:.2f}"
                        )
                    else:
                        print(f"[LSL] Trial {pos}/{total} (idx={trial_idx}, {dur_sec:.1f}s)")

                    idx = 0
                    while idx < n_samples:
                        end_idx = min(n_samples, idx + self.chunk_size)
                        chunk = data[:, idx:end_idx]
                        chunk_dt = chunk.shape[1] / self.sfreq
                        next_t = time.perf_counter() + chunk_dt

                        self.outlet.push_chunk(chunk.T.tolist())
                        idx = end_idx

                        sleep_time = next_t - time.perf_counter()
                        if sleep_time > 0:
                            time.sleep(sleep_time)

                if not loop:
                    break
        except KeyboardInterrupt:
            print("\n[LSL] Streaming stopped by user.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="NeuroSoundscape LSL EEG Replayer")
    parser.add_argument("--mode", choices=["synthetic", "eegmat", "deap"], default="synthetic")
    parser.add_argument("--file", type=str, default="", help="Path to .edf (EEGMAT) or .dat/.bdf (DEAP)")
    parser.add_argument("--montage", choices=["4ch", "8ch"], default="8ch")
    parser.add_argument("--inject-artifacts", action="store_true", help="Inject synthetic ocular artifacts")
    parser.add_argument(
        "--trial",
        type=int,
        default=None,
        help="DEAP trial index (0..39). Omit to play all trials sequentially and loop.",
    )
    args = parser.parse_args()

    replayer = EEGStreamReplayer(montage=args.montage)
    if args.mode == "eegmat":
        eeg_data = replayer.load_eegmat_edf(args.file)
        replayer.stream_loop(eeg_data, loop=True)
    elif args.mode == "deap":
        trials = replayer.load_deap_trials(args.file, trial_idx=args.trial)
        replayer.stream_trials(trials, loop=True)
    else:
        eeg_data = replayer.generate_synthetic_data(duration_sec=120.0, inject_artifacts=args.inject_artifacts)
        replayer.stream_loop(eeg_data, loop=True)
