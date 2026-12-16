import yaml
import numpy as np
from pathlib import Path
from pythonosc.udp_client import SimpleUDPClient


class NeuroOSCSender:
    """
    Handles sending normalized EEG parameters to JUCE (port 9000),
    maintaining backward compatibility with SuperCollider (57120) and Processing (12000).
    """

    def __init__(self, config_path: str = "config/osc_mapping.yaml"):
        cfg_file = Path(config_path)
        with open(cfg_file, "r", encoding="utf-8") as f:
            self.cfg = yaml.safe_load(f)

        self.addresses = self.cfg["addresses"]
        self.alpha_fast = self.cfg["smoothing"]["ema_alpha_fast"]
        self.alpha_slow = self.cfg["smoothing"]["ema_alpha_slow"]

        self.clients = {}
        targets = self.cfg["targets"]
        for name, target in targets.items():
            if target.get("enabled", False):
                self.clients[name] = SimpleUDPClient(target["ip"], int(target["port"]))

        # Internal state for EMA smoothing
        self.ema_state = {
            "delta": 0.2,
            "theta": 0.2,
            "alpha": 0.3,
            "beta": 0.2,
            "gamma": 0.1,
            "faa": 0.0,
            "tbr": 0.5,
            "focus": 0.5,
            "arousal": 0.5,
            "valence": 0.5,
        }

    def _update_ema(self, key: str, value: float, alpha: float) -> float:
        prev = self.ema_state.get(key, value)
        smoothed = prev * (1.0 - alpha) + float(value) * alpha
        self.ema_state[key] = smoothed
        return smoothed

    def send_dsp_features(self, features: dict, quality: float = 1.0):
        """Sends fast parameters (10 Hz) from the DSP branch."""
        self._broadcast(self.addresses["quality"], float(np.clip(quality, 0.0, 1.0)))

        # Sample-and-Hold: if quality == 0, resend last valid state without updating EMA
        if quality > 0.0:
            for key in ["delta", "theta", "alpha", "beta", "gamma", "tbr"]:
                if key in features:
                    val = np.clip(features[key], 0.0, 1.0)
                    self._update_ema(key, val, self.alpha_fast)

            if "faa" in features:
                val_faa = np.clip(features["faa"], -1.0, 1.0)
                self._update_ema("faa", val_faa, self.alpha_fast)

        for key in ["delta", "theta", "alpha", "beta", "gamma", "faa", "tbr"]:
            self._broadcast(self.addresses[key], float(self.ema_state[key]))

    def send_cognitive_states(self, focus: float, valence: float, arousal: float, quality: float = 1.0):
        """Sends high-level states (4 Hz) inferred by REVE."""
        if quality > 0.0:
            self._update_ema("focus", np.clip(focus, 0.0, 1.0), self.alpha_slow)
            self._update_ema("valence", np.clip(valence, 0.0, 1.0), self.alpha_slow)
            self._update_ema("arousal", np.clip(arousal, 0.0, 1.0), self.alpha_slow)

        f_val = float(self.ema_state["focus"])
        v_val = float(self.ema_state["valence"])
        a_val = float(self.ema_state["arousal"])

        self._broadcast(self.addresses["focus"], f_val)
        self._broadcast(self.addresses["valence"], v_val)
        self._broadcast(self.addresses["arousal"], a_val)

        # Backward compatibility with music.scd and visual.pde ([pos, neg, neu])
        pos = v_val
        neg = (1.0 - v_val) * a_val
        neu = max(0.0, 1.0 - max(pos, neg))
        norm = pos + neg + neu + 1e-8
        legacy_vec = [float(pos / norm), float(neg / norm), float(neu / norm)]

        self._broadcast(self.addresses["legacy_state"], legacy_vec)
        labels = ["POSITIVE", "NEGATIVE", "NEUTRAL"]
        dominant = labels[int(np.argmax(legacy_vec))]
        self._broadcast(self.addresses["legacy_label"], dominant)

    def _broadcast(self, address: str, value):
        for client in self.clients.values():
            client.send_message(address, value)
