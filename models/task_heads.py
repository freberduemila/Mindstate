import torch
import torch.nn as nn


class FocusRestHead(nn.Module):
    """
    Head 1 (Cognitive Workload — trained on EEGMAT):
    Maps frozen REVE embeddings (B, embed_dim) -> Focus probability in [0.0, 1.0]
    (0.0 = Rest / Baseline, 1.0 = Active Mental Focus).
    """

    def __init__(self, embed_dim: int, hidden_dim: int = 128, dropout: float = 0.25):
        super().__init__()
        self.net = nn.Sequential(
            nn.LayerNorm(embed_dim),
            nn.Dropout(dropout),
            nn.Linear(embed_dim, hidden_dim),
            nn.GELU(),
            nn.Dropout(dropout),
            nn.Linear(hidden_dim, 1),
        )

    def forward(self, emb: torch.Tensor) -> torch.Tensor:
        """Returns raw logits of shape (B, 1) for BCEWithLogitsLoss."""
        return self.net(emb)

    @torch.no_grad()
    def predict_proba(self, emb: torch.Tensor) -> torch.Tensor:
        """Returns Focus probability in [0.0, 1.0] of shape (B,)."""
        return torch.sigmoid(self.forward(emb)).squeeze(-1)


class AffectiveRegressionHead(nn.Module):
    """
    Head 2 (Affective State — trained on DEAP):
    Maps frozen REVE embeddings (B, embed_dim) -> continuous [Valence, Arousal] in [0.0, 1.0].
    """

    def __init__(self, embed_dim: int, hidden_dim: int = 128, dropout: float = 0.25):
        super().__init__()
        self.net = nn.Sequential(
            nn.LayerNorm(embed_dim),
            nn.Dropout(dropout),
            nn.Linear(embed_dim, hidden_dim),
            nn.GELU(),
            nn.Dropout(dropout),
            nn.Linear(hidden_dim, 2),
            nn.Sigmoid(),
        )

    def forward(self, emb: torch.Tensor) -> torch.Tensor:
        """Returns [Valence, Arousal] predictions in [0.0, 1.0] of shape (B, 2)."""
        return self.net(emb)
