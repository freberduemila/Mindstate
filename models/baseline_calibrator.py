import json
from pathlib import Path
import numpy as np


class BaselineCalibrator:
    """
    Records a short resting-state baseline (e.g., 30 seconds at session start)
    across clean windows to normalize individual user offsets and dynamic ranges
    for both Branch A (DSP bands/indices) and Branch B (REVE Focus/Valence/Arousal).
    """

    def __init__(self, target_windows: int = 30, alpha_blend: float = 0.65):
        self.target_windows = max(1, int(target_windows))
        self.alpha_blend = float(np.clip(alpha_blend, 0.0, 1.0))
        self.dsp_samples: dict[str, list[float]] = {}
        self.state_samples: dict[str, list[float]] = {
            "focus": [],
            "valence": [],
            "arousal": [],
        }
        self.dsp_stats: dict[str, tuple[float, float]] = {}
        self.state_stats: dict[str, tuple[float, float]] = {}
        self.is_calibrated: bool = False

    @property
    def progress(self) -> float:
        n_dsp = len(next(iter(self.dsp_samples.values()), []))
        n_state = len(self.state_samples["focus"])
        collected = max(n_dsp, n_state)
        return float(np.clip(collected / self.target_windows, 0.0, 1.0))

    def update_dsp(self, features: dict[str, float]):
        if self.is_calibrated:
            return
        for k, v in features.items():
            if isinstance(v, (int, float, np.floating)) and np.isfinite(v):
                self.dsp_samples.setdefault(k, []).append(float(v))
        self._check_complete()

    def update_states(self, focus: float, valence: float, arousal: float):
        if self.is_calibrated:
            return
        for k, v in (("focus", focus), ("valence", valence), ("arousal", arousal)):
            if np.isfinite(v):
                self.state_samples[k].append(float(v))
        self._check_complete()

    def _check_complete(self):
        n_dsp = len(next(iter(self.dsp_samples.values()), []))
        if n_dsp >= self.target_windows:
            self.finalize()

    def finalize(self):
        for k, vals in self.dsp_samples.items():
            if len(vals) >= 3:
                arr = np.asarray(vals, dtype=np.float64)
                self.dsp_stats[k] = (float(np.mean(arr)), max(float(np.std(arr)), 1e-4))
        for k, vals in self.state_samples.items():
            if len(vals) >= 3:
                arr = np.asarray(vals, dtype=np.float64)
                self.state_stats[k] = (float(np.mean(arr)), max(float(np.std(arr)), 1e-4))
        self.is_calibrated = True

    def normalize_dsp(self, features: dict[str, float]) -> dict[str, float]:
        if not self.is_calibrated or not self.dsp_stats:
            return features
        out = dict(features)
        for k, val in features.items():
            if k not in self.dsp_stats or not isinstance(val, (int, float, np.floating)):
                continue
            mean, std = self.dsp_stats[k]
            z = (float(val) - mean) / std
            if k == "faa":
                z_mapped = float(np.tanh(0.5 * z))
            else:
                # Map z-score around personal resting mean onto [0, 1] (z=0 -> ~0.35 resting baseline)
                z_mapped = float(1.0 / (1.0 + np.exp(-(z - 0.6))))
            out[k] = (1.0 - self.alpha_blend) * float(val) + self.alpha_blend * z_mapped
        return out

    def normalize_states(self, focus: float, valence: float, arousal: float) -> tuple[float, float, float]:
        if not self.is_calibrated or not self.state_stats:
            return focus, valence, arousal
        res = []
        for k, val in (("focus", focus), ("valence", valence), ("arousal", arousal)):
            if k not in self.state_stats:
                res.append(float(val))
                continue
            mean, _ = self.state_stats[k]
            # Center resting baseline near 0.30 for focus and 0.50 for valence/arousal
            target_center = 0.30 if k == "focus" else 0.50
            shifted = float(np.clip(val - (mean - target_center), 0.0, 1.0))
            blended = (1.0 - self.alpha_blend) * float(val) + self.alpha_blend * shifted
            res.append(float(np.clip(blended, 0.0, 1.0)))
        return res[0], res[1], res[2]

    def save(self, path: str | Path):
        payload = {
            "dsp_stats": self.dsp_stats,
            "state_stats": self.state_stats,
            "alpha_blend": self.alpha_blend,
        }
        Path(path).write_text(json.dumps(payload, indent=2), encoding="utf-8")

    def load(self, path: str | Path):
        payload = json.loads(Path(path).read_text(encoding="utf-8"))
        self.dsp_stats = {k: tuple(v) for k, v in payload.get("dsp_stats", {}).items()}
        self.state_stats = {k: tuple(v) for k, v in payload.get("state_stats", {}).items()}
        self.alpha_blend = float(payload.get("alpha_blend", self.alpha_blend))
        self.is_calibrated = True
