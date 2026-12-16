import argparse
import threading
import time
from collections import deque

import matplotlib.pyplot as plt
from matplotlib.animation import FuncAnimation
from pythonosc.dispatcher import Dispatcher
from pythonosc.osc_server import BlockingOSCUDPServer


class OSCMonitorDashboard:
    """
    Live scrolling dashboard listening to /eeg/* OSC messages so you can visually inspect
    bands, indices, REVE cognitive/affective predictions, and artifact Sample-and-Hold events.
    """

    def __init__(self, ip: str = "127.0.0.1", port: int = 9000, history_len: int = 200):
        self.ip = ip
        self.port = port
        self.history_len = history_len
        self.lock = threading.Lock()

        keys = [
            "quality",
            "delta",
            "theta",
            "alpha",
            "beta",
            "gamma",
            "faa",
            "tbr",
            "focus",
            "valence",
            "arousal",
        ]
        self.buffers = {k: deque([0.0] * history_len, maxlen=history_len) for k in keys}
        self.latest = {k: 0.0 for k in keys}
        self.latest["valence"] = 0.5
        self.latest["arousal"] = 0.5
        self.label = "NEU"

        disp = Dispatcher()
        disp.map("/eeg/status/quality", lambda addr, val: self._update("quality", val))
        disp.map("/eeg/bands/delta", lambda addr, val: self._update("delta", val))
        disp.map("/eeg/bands/theta", lambda addr, val: self._update("theta", val))
        disp.map("/eeg/bands/alpha", lambda addr, val: self._update("alpha", val))
        disp.map("/eeg/bands/beta", lambda addr, val: self._update("beta", val))
        disp.map("/eeg/bands/gamma", lambda addr, val: self._update("gamma", val))
        disp.map("/eeg/indices/faa", lambda addr, val: self._update("faa", val))
        disp.map("/eeg/indices/tbr", lambda addr, val: self._update("tbr", val))
        disp.map("/eeg/states/focus", lambda addr, val: self._update("focus", val))
        disp.map("/eeg/states/valence", lambda addr, val: self._update("valence", val))
        disp.map("/eeg/states/arousal", lambda addr, val: self._update("arousal", val))
        disp.map("/eeg/label", self._update_label)

        self.server = BlockingOSCUDPServer((self.ip, self.port), disp)

    def _update(self, key: str, val: float):
        with self.lock:
            self.latest[key] = float(val)
            self.buffers[key].append(float(val))

    def _update_label(self, addr: str, val: str):
        with self.lock:
            self.label = str(val)

    def start_server_thread(self):
        t = threading.Thread(target=self.server.serve_forever, daemon=True)
        t.start()

    def run_gui(self):
        self.start_server_thread()
        fig, axes = plt.subplots(4, 1, figsize=(11, 8), sharex=True)
        fig.suptitle(f"NeuroSoundscape Live OSC Monitor ({self.ip}:{self.port})", fontsize=13)

        x = list(range(self.history_len))

        # Panel 1: Spectral Bands
        band_names = ["delta", "theta", "alpha", "beta", "gamma"]
        band_lines = {b: axes[0].plot(x, [0.0] * self.history_len, label=b.capitalize())[0] for b in band_names}
        axes[0].set_ylim(-0.05, 1.05)
        axes[0].set_ylabel("Bands")
        axes[0].legend(loc="upper left", ncol=5, fontsize=8)
        axes[0].grid(True, alpha=0.3)

        # Panel 2: DSP Indices (FAA, TBR)
        line_faa, = axes[1].plot(x, [0.0] * self.history_len, color="tab:purple", label="FAA [-1, 1]")
        line_tbr, = axes[1].plot(x, [0.0] * self.history_len, color="tab:brown", label="TBR [0, 1]")
        axes[1].set_ylim(-1.05, 1.05)
        axes[1].set_ylabel("Indices")
        axes[1].legend(loc="upper left", ncol=2, fontsize=8)
        axes[1].grid(True, alpha=0.3)

        # Panel 3: REVE States (Focus, Valence, Arousal)
        line_focus, = axes[2].plot(x, [0.0] * self.history_len, color="tab:red", linewidth=2.0, label="Focus")
        line_val, = axes[2].plot(x, [0.5] * self.history_len, color="tab:green", linewidth=2.0, label="Valence")
        line_aro, = axes[2].plot(x, [0.5] * self.history_len, color="tab:orange", linewidth=2.0, label="Arousal")
        axes[2].set_ylim(-0.05, 1.05)
        axes[2].set_ylabel("REVE States")
        axes[2].legend(loc="upper left", ncol=3, fontsize=8)
        axes[2].grid(True, alpha=0.3)

        # Panel 4: Signal Quality (1 = Clean, 0 = Sample-and-Hold)
        line_qual, = axes[3].plot(x, [0.0] * self.history_len, color="tab:blue", drawstyle="steps-post", label="Quality (1=OK, 0=HOLD)")
        axes[3].set_ylim(-0.1, 1.15)
        axes[3].set_ylabel("Quality")
        axes[3].set_xlabel("Recent Updates")
        axes[3].legend(loc="upper left", fontsize=8)
        axes[3].grid(True, alpha=0.3)

        def animate(_frame):
            with self.lock:
                for b in band_names:
                    band_lines[b].set_ydata(list(self.buffers[b]))
                line_faa.set_ydata(list(self.buffers["faa"]))
                line_tbr.set_ydata(list(self.buffers["tbr"]))
                line_focus.set_ydata(list(self.buffers["focus"]))
                line_val.set_ydata(list(self.buffers["valence"]))
                line_aro.set_ydata(list(self.buffers["arousal"]))
                line_qual.set_ydata(list(self.buffers["quality"]))
                axes[2].set_title(
                    f"State={self.label} | Focus={self.latest['focus']:.2f} "
                    f"Valence={self.latest['valence']:.2f} Arousal={self.latest['arousal']:.2f}",
                    fontsize=9,
                )
            return list(band_lines.values()) + [line_faa, line_tbr, line_focus, line_val, line_aro, line_qual]

        _ani = FuncAnimation(fig, animate, interval=100, blit=False, cache_frame_data=False)
        plt.tight_layout()
        plt.show()


def main():
    parser = argparse.ArgumentParser(description="Live OSC Monitor Dashboard for NeuroSoundscape")
    parser.add_argument("--ip", type=str, default="127.0.0.1")
    parser.add_argument("--port", type=int, default=9000, help="UDP port to listen on (default 9000)")
    args = parser.parse_args()

    monitor = OSCMonitorDashboard(ip=args.ip, port=args.port)
    monitor.run_gui()


if __name__ == "__main__":
    main()
