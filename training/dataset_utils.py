import numpy as np
from scipy.signal import butter, sosfilt, sosfilt_zi, resample_poly
from math import gcd


class CausalOfflinePreprocessor:
    """
    Applies the EXACT same signal conditioning used in live streaming
    (processing/filters.py & processing/artifact_gate.py) to offline dataset trials,
    guaranteeing zero phase or bandwidth mismatch between training and real-time inference.
    """

    def __init__(
        self,
        channel_names: list[str],
        target_sfreq: float = 200.0,
        lowcut: float = 1.0,
        highcut: float = 45.0,
        filter_order: int = 4,
        order: int = None,
        reference: str = "CAR",
        amp_threshold_uv: float = 110.0,
        slew_threshold_uv: float = 30.0,
        flatline_std_uv: float = 0.5,
    ):
        self.channels = channel_names
        self.n_channels = len(channel_names)
        self.target_sfreq = float(target_sfreq)
        self.reference = reference.upper()

        self.amp_threshold = float(amp_threshold_uv)
        self.slew_threshold = float(slew_threshold_uv)
        self.flatline_std = float(flatline_std_uv)

        effective_order = int(order) if order is not None else int(filter_order)
        nyq = 0.5 * self.target_sfreq
        self.sos = butter(
            effective_order,
            [lowcut / nyq, highcut / nyq],
            btype="bandpass",
            output="sos",
        )

    def resample_to_target(self, data_uv: np.ndarray, orig_sfreq: float) -> np.ndarray:
        """Polyphase anti-aliased resampling to target_sfreq (200 Hz)."""
        if abs(orig_sfreq - self.target_sfreq) < 1e-3:
            return data_uv.astype(np.float32)

        up = int(round(self.target_sfreq))
        down = int(round(orig_sfreq))
        divisor = gcd(up, down)
        up //= divisor
        down //= divisor
        resampled = resample_poly(data_uv, up=up, down=down, axis=1)
        return resampled.astype(np.float32)

    def filter_and_reference(self, data_uv: np.ndarray) -> np.ndarray:
        """Applies causal Butterworth filtering and local CAR referencing."""
        if data_uv.shape[1] == 0:
            return data_uv.astype(np.float32)

        zi_single = sosfilt_zi(self.sos)
        zi = np.repeat(zi_single[:, np.newaxis, :], self.n_channels, axis=1)
        for ch in range(self.n_channels):
            zi[:, ch, :] = zi_single * data_uv[ch, 0]

        filtered, _ = sosfilt(self.sos, data_uv, axis=1, zi=zi)

        if self.reference == "CAR" and self.n_channels > 1:
            filtered = filtered - np.mean(filtered, axis=0, keepdims=True)

        return filtered.astype(np.float32)

    def is_clean_window(self, window_uv: np.ndarray) -> bool:
        """Mirrors ArtifactGate.evaluate() so corrupted segments are excluded from training."""
        max_abs = float(np.max(np.abs(window_uv)))
        if max_abs > self.amp_threshold:
            return False

        diffs = np.abs(np.diff(window_uv, axis=1))
        if diffs.size > 0 and float(np.max(diffs)) > self.slew_threshold:
            return False

        if float(np.min(np.std(window_uv, axis=1))) < self.flatline_std:
            return False

        return True

    def extract_windows(
        self,
        continuous_uv: np.ndarray,
        window_sec: float = 3.0,
        stride_sec: float = 1.0,
        reject_artifacts: bool = True,
    ) -> np.ndarray:
        """
        Slices a conditioned recording (n_channels, n_samples) into clean windows
        of shape (n_windows, n_channels, window_samples).
        """
        win_samples = int(round(window_sec * self.target_sfreq))
        step_samples = int(round(stride_sec * self.target_sfreq))
        n_total = continuous_uv.shape[1]

        windows = []
        for start in range(0, n_total - win_samples + 1, step_samples):
            seg = continuous_uv[:, start : start + win_samples]
            if not reject_artifacts or self.is_clean_window(seg):
                windows.append(seg)

        if not windows:
            return np.empty((0, self.n_channels, win_samples), dtype=np.float32)

        return np.stack(windows, axis=0).astype(np.float32)