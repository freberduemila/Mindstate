import numpy as np


class ArtifactGate:
    """
    Lightweight real-time artifact detector tailored for 4- and 8-channel wearable EEG.
    Checks:
      1. Peak-to-peak / max absolute amplitude (ocular blinks, jaw clenches)
      2. Sample-to-sample slew rate (high-frequency EMG bursts, mechanical cable taps)
      3. Channel flatline / contact loss (near-zero standard deviation)
    """

    def __init__(
        self,
        amp_threshold_uv: float = 110.0,
        slew_threshold_uv: float = 30.0,
        flatline_std_uv: float = 0.5,
    ):
        self.amp_threshold = float(amp_threshold_uv)
        self.slew_threshold = float(slew_threshold_uv)
        self.flatline_std = float(flatline_std_uv)

    def evaluate(self, window: np.ndarray) -> tuple[float, dict]:
        """
        Evaluates an EEG window of shape (n_channels, n_samples) in microvolts.
        Returns:
          quality: 1.0 if clean, 0.0 if artifact detected
          diagnostics: dictionary with detailed metrics
        """
        max_abs_amp = float(np.max(np.abs(window)))
        diffs = np.abs(np.diff(window, axis=1))
        max_slew = float(np.max(diffs)) if diffs.size > 0 else 0.0
        min_std = float(np.min(np.std(window, axis=1)))

        amp_ok = max_abs_amp <= self.amp_threshold
        slew_ok = max_slew <= self.slew_threshold
        contact_ok = min_std >= self.flatline_std

        is_clean = amp_ok and slew_ok and contact_ok
        quality = 1.0 if is_clean else 0.0

        diagnostics = {
            "quality": quality,
            "max_abs_amp_uv": round(max_abs_amp, 2),
            "max_slew_uv": round(max_slew, 2),
            "min_channel_std_uv": round(min_std, 2),
            "reason": "OK"
            if is_clean
            else (
                "AMP_SPIKE"
                if not amp_ok
                else ("EMG_SLEW" if not slew_ok else "FLATLINE_CONTACT_LOSS")
            ),
        }
        return quality, diagnostics
