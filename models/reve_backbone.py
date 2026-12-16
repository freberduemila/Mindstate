import math
import numpy as np
import torch
import torch.nn as nn


# Standard 10-20 3D scalp coordinates (x, y, z) on unit sphere (in meters/normalized MNI-like frame)
# Used both for brain-bzh/reve-positions lookup and built-in fallback encoding.
STANDARD_10_20_COORDS = {
    "Fp1": [-0.0294,  0.0839, -0.0069],
    "Fp2": [ 0.0294,  0.0839, -0.0069],
    "F3":  [-0.0502,  0.0531,  0.0421],
    "F4":  [ 0.0502,  0.0531,  0.0421],
    "C3":  [-0.0653, -0.0116,  0.0643],
    "C4":  [ 0.0653, -0.0116,  0.0643],
    "O1":  [-0.0294, -0.1124,  0.0088],
    "O2":  [ 0.0294, -0.1124,  0.0088],
}


class LightweightREVEFallback(nn.Module):
    """
    Architectural stand-in matching REVE's 4D spatio-temporal patch tokenization
    (200 Hz -> 1.0 s patches of 200 samples + 3D electrode coordinate projection)
    so training and real-time inference work seamlessly offline or without HF credentials.
    """

    def __init__(self, embed_dim: int = 256, patch_size: int = 200):
        super().__init__()
        self.embed_dim = embed_dim
        self.patch_size = patch_size
        self.patch_proj = nn.Sequential(
            nn.Conv1d(1, 64, kernel_size=25, stride=5, padding=12),
            nn.GELU(),
            nn.Conv1d(64, embed_dim, kernel_size=9, stride=4, padding=4),
            nn.AdaptiveAvgPool1d(1),
        )
        self.pos_proj = nn.Linear(4, embed_dim)  # (x, y, z, t_idx)
        encoder_layer = nn.TransformerEncoderLayer(
            d_model=embed_dim,
            nhead=4,
            dim_feedforward=embed_dim * 2,
            dropout=0.1,
            activation="gelu",
            batch_first=True,
        )
        self.transformer = nn.TransformerEncoder(encoder_layer, num_layers=2)
        self.norm = nn.LayerNorm(embed_dim)

    def forward(self, x: torch.Tensor, pos: torch.Tensor) -> torch.Tensor:
        """
        x: (B, C, T) normalized EEG window (e.g., T=600 -> 3 patches of 200 samples)
        pos: (B, C, 3) 3D electrode coordinates
        Returns pooled embedding of shape (B, embed_dim).
        """
        B, C, T = x.shape
        n_patches = max(1, T // self.patch_size)
        x_trimmed = x[:, :, : n_patches * self.patch_size]
        patches = x_trimmed.view(B, C, n_patches, self.patch_size).reshape(-1, 1, self.patch_size)
        tok = self.patch_proj(patches).squeeze(-1).view(B, C, n_patches, self.embed_dim)

        t_grid = torch.linspace(0.0, 1.0, steps=n_patches, device=x.device).view(1, 1, n_patches, 1)
        t_grid = t_grid.expand(B, C, n_patches, 1)
        xyz_grid = pos.unsqueeze(2).expand(B, C, n_patches, 3)
        coords_4d = torch.cat([xyz_grid, t_grid], dim=-1)

        tok = tok + self.pos_proj(coords_4d)
        seq = tok.reshape(B, C * n_patches, self.embed_dim)
        out = self.norm(self.transformer(seq))
        return out.mean(dim=1)


class REVEBackboneWrapper(nn.Module):
    """
    Wraps the frozen `brain-bzh/reve-base` foundation model with:
      - Per-window Z-score standardization and [-15, 15] amplitude clipping
      - 3D electrode coordinate resolution via `brain-bzh/reve-positions` (with fallback)
      - Frozen backbone weights (`requires_grad = False`) for fast, leak-free head training
    """

    def __init__(
        self,
        channel_names: list[str],
        model_id: str = "brain-bzh/reve-base",
        positions_id: str = "brain-bzh/reve-positions",
        use_pretrained: bool = True,
        clip_std: float = 15.0,
        device: str = None,
    ):
        super().__init__()
        self.channel_names = channel_names
        self.clip_std = float(clip_std)
        self.device = torch.device(device or ("cuda" if torch.cuda.is_available() else "cpu"))
        self.is_hf_reve = False

        coords = self._resolve_positions(channel_names, positions_id, use_pretrained)
        self.register_buffer("channel_coords", coords)

        self.encoder = None
        self.embed_dim = 512

        if use_pretrained:
            try:
                from transformers import AutoModel
                print(f"[REVE] Loading pretrained foundation model '{model_id}'...")
                self.encoder = AutoModel.from_pretrained(model_id, trust_remote_code=True)
                self.embed_dim = int(getattr(self.encoder.config, "embed_dim", 512))
                self.is_hf_reve = True
                print(f"[REVE] Loaded '{model_id}' successfully (embed_dim={self.embed_dim}).")
            except Exception as exc:
                print(f"[REVE] Could not load Hugging Face '{model_id}' ({exc}).")
                print("[REVE] Falling back to local LightweightREVEFallback encoder.")

        if self.encoder is None:
            self.embed_dim = 256
            self.encoder = LightweightREVEFallback(embed_dim=self.embed_dim, patch_size=200)

        self.freeze_backbone()
        self.to(self.device)

    def _resolve_positions(
        self, channel_names: list[str], positions_id: str, use_pretrained: bool
    ) -> torch.Tensor:
        if use_pretrained:
            try:
                from transformers import AutoModel
                pos_bank = AutoModel.from_pretrained(positions_id, trust_remote_code=True)
                if hasattr(pos_bank, "get_positions"):
                    pts = pos_bank.get_positions(channel_names)
                    return torch.as_tensor(pts, dtype=torch.float32)
            except Exception:
                pass

        coords = []
        for ch in channel_names:
            if ch not in STANDARD_10_20_COORDS:
                raise ValueError(f"Unknown electrode '{ch}' for 3D coordinate lookup.")
            coords.append(STANDARD_10_20_COORDS[ch])
        return torch.tensor(coords, dtype=torch.float32)

    def freeze_backbone(self):
        self.encoder.eval()
        for param in self.encoder.parameters():
            param.requires_grad = False

    def preprocess_window(self, x: torch.Tensor) -> torch.Tensor:
        """
        Applies per-window channel-wise Z-score normalization and [-15, 15] clipping.
        x: (B, C, T) in microvolts
        """
        mean = x.mean(dim=-1, keepdim=True)
        std = x.std(dim=-1, keepdim=True).clamp(min=1e-6)
        x_norm = (x - mean) / std
        return torch.clamp(x_norm, -self.clip_std, self.clip_std)

    @torch.no_grad()
    def forward(self, x: torch.Tensor) -> torch.Tensor:
        """
        Extracts pooled embeddings of shape (B, embed_dim) from raw EEG windows (B, C, T).
        """
        self.encoder.eval()
        x = x.to(self.device, dtype=torch.float32)
        x_norm = self.preprocess_window(x)
        B = x_norm.shape[0]
        pos = self.channel_coords.unsqueeze(0).expand(B, -1, -1)

        if self.is_hf_reve:
            out = self.encoder(x_norm, pos=pos)
            if isinstance(out, torch.Tensor):
                emb = out
            elif hasattr(out, "last_hidden_state"):
                emb = out.last_hidden_state
            else:
                emb = out[0]

            while emb.ndim > 2:
                emb = emb.mean(dim=1)
            return emb

        return self.encoder(x_norm, pos)
