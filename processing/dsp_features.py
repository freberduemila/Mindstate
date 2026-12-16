from collections import deque
import numpy as np
from scipy.signal import welch


class RollingNormalizer:
    """
    Adaptive rolling quantile scaler (5th to 95th percentile) that maps
    subject-specific physiological ranges smoothly into [0.0, 1.0].
    """

    def __init__(self, maxlen: int = 300, min_history: int = 15):
        # At 10 Hz update rate, maxlen=300 corresponds to a 30-second rolling window
        self.history = {}
        self.maxlen = maxlen
        self.min_history = min_history

    def normalize(self, key: str, value: float, default_low: float, default_high: float) -> float:
        if key not in self.history:
            self.history[key] = deque(maxlen=self.maxlen)
        buf = self.history[key]
        buf.append(float(value))

        if len(buf) >= self.min_history:
            arr = np.asarray(buf, dtype=np.float32)
            p05 = float(np.percentile(arr, 5))
            p95 = float(np.percentile(arr, 95))
            if (p95 - p05) > 1e-6:
                scaled = (value - p05) / (p95 - p05)
                return float(np.clip(scaled, 0.0, 1.0))

        # Fallback linear scaling during initial warm-up seconds
        scaled = (value - default_low) / max(default_high - default_low, 1e-6)
        return float(np.clip(scaled, 0.0, 1.0))


class DSPFeatureExtractor:
    """
    Fast Branch A Feature Extractor (10 Hz).
    Computes Welch PSD on 2.0 s windows and extracts:
      - Absolute & Relative powers for Delta, Theta, Alpha, Beta, Gamma
      - Frontal Alpha Asymmetry (FAA): ln(P_alpha,right) - ln(P_alpha,left)
      - Theta/Beta Ratio (TBR)
    """

    def __init__(
        self,
        channel_names: list[str],
        sfreq: float = 200.0,
        bands_hz: dict = None,
    ):
        self.channels = channel_names
        self.sfreq = float(sfreq)
        self.bands = bands_hz or {
            "delta": [0.5, 4.0],
            "theta": [4.0, 8.0],
            "alpha": [8.0, 13.0],
            "beta": [13.0, 30.0],
            "gamma": [30.0, 45.0],
        }
        self.normalizer = RollingNormalizer(maxlen=300, min_history=15)

        # Resolve electrode indices for FAA and frontal/central TBR
        self.left_idx, self.right_idx = self._resolve_frontal_pair()
        self.tbr_indices = self._resolve_tbr_channels()

    def _resolve_frontal_pair(self) -> tuple[int, int]:
        if "F3" in self.channels and "F4" in self.channels:
            return self.channels.index("F3"), self.channels.index("F4")
        if "Fp1" in self.channels and "Fp2" in self.channels:
            return self.channels.index("Fp1"), self.channels.index("Fp2")
        return 0, min(1, len(self.channels) - 1)

    def _resolve_tbr_channels(self) -> list[int]:
        preferred = [ch for ch in ["F3", "F4", "C3", "C4", "Fp1", "Fp2"] if ch in self.channels]
        if preferred:
            return [self.channels.index(ch) for ch in preferred]
        return list(range(len(self.channels)))

    def extract(self, window: np.ndarray) -> dict:
        """
        Extracts normalized and raw spectral features from a clean window
        of shape (n_channels, n_samples) in microvolts.
        """
        n_samples = window.shape[1]
        nperseg = min(n_samples, int(self.sfreq * 2.0))

        # Welch PSD: freqs shape (n_freqs,), psd shape (n_channels, n_freqs) in uV^2 / Hz
        freqs, psd = welch(window, fs=self.sfreq, nperseg=nperseg, axis=1)
        df = freqs[1] - freqs[0] if len(freqs) > 1 else 1.0

        # Total power across full physiological passband (1.0 - 45.0 Hz)
        total_mask = (freqs >= 1.0) & (freqs <= 45.0)
        total_power_per_ch = np.sum(psd[:, total_mask], axis=1) * df + 1e-12

        abs_bands = {}
        rel_bands = {}

        for band_name, (f_low, f_high) in self.bands.items():
            mask = (freqs >= f_low) & (freqs < f_high)
            band_power_ch = np.sum(psd[:, mask], axis=1) * df + 1e-12
            abs_bands[band_name] = band_power_ch
            rel_bands[band_name] = float(np.mean(band_power_ch / total_power_per_ch))

        # Frontal Alpha Asymmetry (FAA): ln(P_alpha_right) - ln(P_alpha_left)
        alpha_right = float(abs_bands["alpha"][self.right_idx])
        alpha_left = float(abs_bands["alpha"][self.left_idx])
        raw_faa = float(np.log(alpha_right) - np.log(alpha_left))
        # Map typical [-0.8, +0.8] log-power asymmetry smoothly into [-1.0, 1.0]
        norm_faa = float(np.tanh(raw_faa * 1.5))

        # Theta / Beta Ratio (TBR) on frontal/central channels
        theta_fc = float(np.mean(abs_bands["theta"][self.tbr_indices]))
        beta_fc = float(np.mean(abs_bands["beta"][self.tbr_indices]))
        raw_tbr = theta_fc / (beta_fc + 1e-12)
        norm_tbr = self.normalizer.normalize("tbr", raw_tbr, default_low=0.5, default_high=4.0)

        # Normalize relative band powers dynamically into [0, 1] for expressive OSC control
        norm_delta = self.normalizer.normalize("delta", rel_bands["delta"], 0.05, 0.55)
        norm_theta = self.normalizer.normalize("theta", rel_bands["theta"], 0.05, 0.40)
        norm_alpha = self.normalizer.normalize("alpha", rel_bands["alpha"], 0.05, 0.45)
        norm_beta = self.normalizer.normalize("beta", rel_bands["beta"], 0.05, 0.40)
        norm_gamma = self.normalizer.normalize("gamma", rel_bands["gamma"], 0.01, 0.20)

        return {
            # Normalized [0, 1] / [-1, 1] outputs ready for OSC
            "delta": norm_delta,
            "theta": norm_theta,
            "alpha": norm_alpha,
            "beta": norm_beta,
            "gamma": norm_gamma,
            "faa": norm_faa,
            "tbr": norm_tbr,
            # Raw physical values for logging / scientific inspection
            "raw_rel_bands": rel_bands,
            "raw_abs_bands_uv2": {k: float(np.mean(v)) for k, v in abs_bands.items()},
            "raw_faa": raw_faa,
            "raw_tbr": raw_tbr,
        }
