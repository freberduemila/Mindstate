import threading
import time
import numpy as np
from pylsl import StreamInlet, resolve_byprop


class CircularEEGBuffer:
    """
    Thread-safe ring buffer storing the most recent `capacity_samples`
    of multi-channel EEG data with shape (n_channels, capacity_samples).
    """

    def __init__(self, n_channels: int, capacity_samples: int):
        self.n_channels = n_channels
        self.capacity = capacity_samples
        self.buffer = np.zeros((n_channels, capacity_samples), dtype=np.float32)
        self.total_written = 0
        self.lock = threading.Lock()

    def write(self, chunk: np.ndarray):
        """
        Appends new samples to the ring buffer.
        chunk shape: (n_channels, n_new_samples)
        """
        if chunk.ndim != 2 or chunk.shape[0] != self.n_channels:
            raise ValueError(f"Expected shape ({self.n_channels}, N), got {chunk.shape}")

        n_new = chunk.shape[1]
        if n_new == 0:
            return

        with self.lock:
            if n_new >= self.capacity:
                self.buffer[:] = chunk[:, -self.capacity:]
            else:
                self.buffer = np.roll(self.buffer, -n_new, axis=1)
                self.buffer[:, -n_new:] = chunk
            self.total_written += n_new

    def read_latest(self, n_samples: int) -> np.ndarray:
        """Returns a copy of the latest `n_samples` with shape (n_channels, n_samples)."""
        if n_samples > self.capacity:
            raise ValueError(f"Requested {n_samples} samples, buffer capacity is {self.capacity}")
        with self.lock:
            return self.buffer[:, -n_samples:].copy()

    def is_ready(self, min_samples: int) -> bool:
        with self.lock:
            return self.total_written >= min_samples


class LSLReceiverThread(threading.Thread):
    """
    Background thread that resolves an LSL EEG stream, applies causal conditioning,
    and pushes clean chunks into the CircularEEGBuffer.
    """

    def __init__(
        self,
        stream_name: str,
        ring_buffer: CircularEEGBuffer,
        conditioner=None,
        timeout: float = 10.0,
    ):
        super().__init__(daemon=True)
        self.stream_name = stream_name
        self.ring_buffer = ring_buffer
        self.conditioner = conditioner
        self.timeout = timeout
        self._stop_event = threading.Event()
        self.inlet = None

    def connect(self):
        print(f"[LSL Receiver] Searching for stream '{self.stream_name}'...")
        streams = resolve_byprop("name", self.stream_name, timeout=self.timeout)
        if not streams:
            raise RuntimeError(f"LSL stream '{self.stream_name}' not found within {self.timeout}s.")
        self.inlet = StreamInlet(streams[0], max_buflen=4)
        info = self.inlet.info()
        print(
            f"[LSL Receiver] Connected to '{info.name()}' "
            f"({info.channel_count()} ch @ {info.nominal_srate()} Hz)"
        )

    def run(self):
        if self.inlet is None:
            self.connect()

        while not self._stop_event.is_set():
            samples, timestamps = self.inlet.pull_chunk(timeout=0.05)
            if samples:
                # LSL returns (n_samples, n_channels) -> transpose to (n_channels, n_samples)
                chunk = np.asarray(samples, dtype=np.float32).T
                if self.conditioner is not None:
                    chunk = self.conditioner.process_chunk(chunk)
                self.ring_buffer.write(chunk)
            else:
                time.sleep(0.005)

    def stop(self):
        self._stop_event.set()
