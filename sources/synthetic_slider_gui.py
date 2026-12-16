import tkinter as tk
from bridge.osc_sender import NeuroOSCSender


class SyntheticOSCController:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.root.title("NeuroSoundscape — OSC Simulator (EEG Module)")
        self.root.geometry("420x540")
        self.sender = NeuroOSCSender()

        self.sliders = {}
        params = [
            ("quality", "Signal Quality (0 = Artifact Hold)", 0.0, 1.0, 1.0),
            ("delta",   "Delta Band (0.5–4 Hz) [Sub/Drone]", 0.0, 1.0, 0.25),
            ("theta",   "Theta Band (4–8 Hz) [Reverb/Delay]", 0.0, 1.0, 0.30),
            ("alpha",   "Alpha Band (8–13 Hz) [Filter Cutoff]", 0.0, 1.0, 0.45),
            ("beta",    "Beta Band (13–30 Hz) [Granular/LFO]", 0.0, 1.0, 0.35),
            ("gamma",   "Gamma Band (30–45 Hz) [Saturation]", 0.0, 1.0, 0.20),
            ("faa",     "Frontal Alpha Asymmetry (F4-F3) [Pan]", -1.0, 1.0, 0.0),
            ("tbr",     "Theta/Beta Ratio [Envelope Attack]", 0.0, 1.0, 0.50),
            ("focus",   "REVE: Focus vs Rest", 0.0, 1.0, 0.50),
            ("arousal", "REVE: Arousal (Activation)", 0.0, 1.0, 0.50),
            ("valence", "REVE: Valence (Pleasantness)", 0.0, 1.0, 0.50),
        ]

        for key, label, vmin, vmax, default in params:
            frame = tk.Frame(root)
            frame.pack(fill="x", padx=14, pady=3)
            tk.Label(frame, text=label, anchor="w", font=("Segoe UI", 9, "bold")).pack(fill="x")
            scale = tk.Scale(frame, from_=vmin, to=vmax, resolution=0.01, orient="horizontal")
            scale.set(default)
            scale.pack(fill="x")
            self.sliders[key] = scale

        self._tick()

    def _tick(self):
        vals = {k: s.get() for k, s in self.sliders.items()}
        q = vals["quality"]
        self.sender.send_dsp_features(vals, quality=q)
        self.sender.send_cognitive_states(
            focus=vals["focus"],
            valence=vals["valence"],
            arousal=vals["arousal"],
            quality=q,
        )
        self.root.after(100, self._tick)


if __name__ == "__main__":
    root = tk.Tk()
    app = SyntheticOSCController(root)
    root.mainloop()
