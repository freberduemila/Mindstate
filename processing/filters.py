import numpy as np
from scipy.signal import butter, sosfilt, sosfilt_zi


class CausalEEGConditioner:
    """
    Stateful causal signal conditioner for real-time EEG streaming.
    Applies:
      1. Causal 4th-order Butterworth bandpass filter (1.0 - 45.0 Hz)
         maintaining internal filter states across consecutive chunks.
      2. Local Common Average Referencing (CAR) across active channels.
    """

    def __init__(
        self,
        n_channels: int,
        sfreq: float = 200.0,
        lowcut: float = 1.0,
        highcut: float = 45.0,
        order: int = 4,
        reference: str = "CAR",
    ):
        self.n_channels = n_channels
        self.sfreq = sfreq
        self.reference = reference.upper()

        nyq = 0.5 * sfreq
        low = lowcut / nyq
        high = highcut / nyq
        self.sos = butter(order, [low, high], btype="bandpass", output="sos")

        # Initialize per-channel filter delay states: shape (n_sections, n_channels, 2)
        zi_single = sosfilt_zi(self.sos)
        self.zi = np.repeat(zi_single[:, np.newaxis, :], n_channels, axis=1)
        self._initialized = False

    def reset(self):
        zi_single = sosfilt_zi(self.sos)
        self.zi = np.repeat(zi_single[:, np.newaxis, :], self.n_channels, axis=1)
        self._initialized = False

    def process_chunk(self, chunk: np.ndarray) -> np.ndarray:
        """
        Filters a multi-channel chunk of shape (n_channels, n_samples) in place
        without boundary discontinuities.
        """
        if chunk.shape[1] == 0:
            return chunk

        # Scale initial filter state to the first sample value to prevent startup step transient
        if not self._initialized:
            zi_single = sosfilt_zi(self.sos)
            for ch in range(self.n_channels):
                self.zi[:, ch, :] = zi_single * chunk[ch, 0]
            self._initialized = True

        filtered, self.zi = sosfilt(self.sos, chunk, axis=1, zi=self.zi)

        # Apply local Common Average Reference across active montage channels
        if self.reference == "CAR" and self.n_channels > 1:
            car_mean = np.mean(filtered, axis=0, keepdims=True)
            filtered = filtered - car_mean

        return filtered.astype(np.float32)
