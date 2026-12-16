import argparse
from pathlib import Path
import yaml
import numpy as np
import torch
import torch.nn as nn
from torch.utils.data import TensorDataset, DataLoader
from sklearn.model_selection import LeaveOneGroupOut, GroupKFold
from sklearn.metrics import balanced_accuracy_score, matthews_corrcoef

from models.reve_backbone import REVEBackboneWrapper
from models.task_heads import FocusRestHead, AffectiveRegressionHead


def concordance_correlation_coefficient(y_true: np.ndarray, y_pred: np.ndarray) -> float:
    """Computes Lin's Concordance Correlation Coefficient (CCC) for continuous regression."""
    y_true = np.asarray(y_true, dtype=np.float64).ravel()
    y_pred = np.asarray(y_pred, dtype=np.float64).ravel()
    mean_t, mean_p = np.mean(y_true), np.mean(y_pred)
    var_t, var_p = np.var(y_true), np.var(y_pred)
    cov = np.mean((y_true - mean_t) * (y_pred - mean_p))
    denom = var_t + var_p + (mean_t - mean_p) ** 2 + 1e-8
    return float((2.0 * cov) / denom)


class CCCLoss(nn.Module):
    """Differentiable 1 - CCC + MSE hybrid loss for Valence & Arousal regression."""

    def forward(self, pred: torch.Tensor, target: torch.Tensor) -> torch.Tensor:
        mse = nn.functional.mse_loss(pred, target)
        loss_ccc = 0.0
        for dim in range(pred.shape[1]):
            p = pred[:, dim]
            t = target[:, dim]
            mean_p, mean_t = p.mean(), t.mean()
            var_p, var_t = p.var(unbiased=False), t.var(unbiased=False)
            cov = ((p - mean_p) * (t - mean_t)).mean()
            ccc = (2.0 * cov) / (var_p + var_t + (mean_p - mean_t) ** 2 + 1e-6)
            loss_ccc = loss_ccc + (1.0 - ccc)
        return mse + 0.5 * (loss_ccc / pred.shape[1])


@torch.no_grad()
def extract_all_embeddings(backbone: REVEBackboneWrapper, X: np.ndarray, batch_size: int = 64) -> torch.Tensor:
    """Pre-computes frozen REVE embeddings once so cross-validation runs in seconds."""
    n = len(X)
    embs = []
    for start in range(0, n, batch_size):
        batch = torch.from_numpy(X[start : start + batch_size])
        embs.append(backbone(batch).cpu())
    return torch.cat(embs, dim=0)


def train_focus_head(
    embeddings: torch.Tensor,
    y: np.ndarray,
    subjects: np.ndarray,
    epochs: int = 35,
    lr: float = 1e-3,
    batch_size: int = 64,
    device: torch.device = torch.device("cpu"),
) -> FocusRestHead:
    unique_subjs = np.unique(subjects)
    splitter = LeaveOneGroupOut() if len(unique_subjs) <= 15 else GroupKFold(n_splits=5)

    all_preds, all_targets = [], []
    embed_dim = embeddings.shape[1]

    print(f"[Train Focus/Rest] Running subject-independent validation across {len(unique_subjs)} subjects...")
    for fold, (train_idx, val_idx) in enumerate(splitter.split(embeddings, y, groups=subjects), start=1):
        head = FocusRestHead(embed_dim=embed_dim).to(device)
        optimizer = torch.optim.AdamW(head.parameters(), lr=lr, weight_decay=1e-2)
        criterion = nn.BCEWithLogitsLoss()

        train_ds = TensorDataset(embeddings[train_idx], torch.from_numpy(y[train_idx]).float())
        train_loader = DataLoader(train_ds, batch_size=batch_size, shuffle=True)

        head.train()
        for _ in range(epochs):
            for bx, by in train_loader:
                bx, by = bx.to(device), by.to(device)
                optimizer.zero_grad()
                logits = head(bx).squeeze(-1)
                loss = criterion(logits, by)
                loss.backward()
                optimizer.step()

        head.eval()
        with torch.no_grad():
            probs = head.predict_proba(embeddings[val_idx].to(device)).cpu().numpy()
        all_preds.append(probs)
        all_targets.append(y[val_idx])

    y_true = np.concatenate(all_targets)
    y_prob = np.concatenate(all_preds)
    y_hat = (y_prob >= 0.5).astype(int)

    bal_acc = balanced_accuracy_score(y_true, y_hat)
    mcc = matthews_corrcoef(y_true, y_hat)
    print(f"[Train Focus/Rest] Out-of-Subject Balanced Accuracy: {bal_acc:.4f} | MCC: {mcc:.4f}")

    # Train final deployment head on all subjects
    final_head = FocusRestHead(embed_dim=embed_dim).to(device)
    optimizer = torch.optim.AdamW(final_head.parameters(), lr=lr, weight_decay=1e-2)
    criterion = nn.BCEWithLogitsLoss()
    full_loader = DataLoader(
        TensorDataset(embeddings, torch.from_numpy(y).float()),
        batch_size=batch_size,
        shuffle=True,
    )
    final_head.train()
    for _ in range(epochs):
        for bx, by in full_loader:
            bx, by = bx.to(device), by.to(device)
            optimizer.zero_grad()
            loss = criterion(final_head(bx).squeeze(-1), by)
            loss.backward()
            optimizer.step()

    final_head.eval()
    return final_head.cpu()


def train_affect_head(
    embeddings: torch.Tensor,
    y: np.ndarray,
    subjects: np.ndarray,
    epochs: int = 45,
    lr: float = 1e-3,
    batch_size: int = 64,
    device: torch.device = torch.device("cpu"),
) -> AffectiveRegressionHead:
    targets = y[:, :2].astype(np.float32)
    unique_subjs = np.unique(subjects)
    splitter = LeaveOneGroupOut() if len(unique_subjs) <= 15 else GroupKFold(n_splits=5)

    all_preds, all_targets = [], []
    embed_dim = embeddings.shape[1]

    print(f"[Train Valence/Arousal] Running subject-independent validation across {len(unique_subjs)} subjects...")
    for fold, (train_idx, val_idx) in enumerate(splitter.split(embeddings, targets, groups=subjects), start=1):
        head = AffectiveRegressionHead(embed_dim=embed_dim).to(device)
        optimizer = torch.optim.AdamW(head.parameters(), lr=lr, weight_decay=1e-2)
        criterion = CCCLoss()

        train_ds = TensorDataset(embeddings[train_idx], torch.from_numpy(targets[train_idx]))
        train_loader = DataLoader(train_ds, batch_size=batch_size, shuffle=True)

        head.train()
        for _ in range(epochs):
            for bx, by in train_loader:
                bx, by = bx.to(device), by.to(device)
                optimizer.zero_grad()
                preds = head(bx)
                loss = criterion(preds, by)
                loss.backward()
                optimizer.step()

        head.eval()
        with torch.no_grad():
            val_preds = head(embeddings[val_idx].to(device)).cpu().numpy()
        all_preds.append(val_preds)
        all_targets.append(targets[val_idx])

    y_true = np.concatenate(all_targets, axis=0)
    y_pred = np.concatenate(all_preds, axis=0)

    ccc_val = concordance_correlation_coefficient(y_true[:, 0], y_pred[:, 0])
    ccc_aro = concordance_correlation_coefficient(y_true[:, 1], y_pred[:, 1])
    print(f"[Train Valence/Arousal] Out-of-Subject CCC -> Valence: {ccc_val:.4f} | Arousal: {ccc_aro:.4f}")

    # Train final deployment head on all subjects
    final_head = AffectiveRegressionHead(embed_dim=embed_dim).to(device)
    optimizer = torch.optim.AdamW(final_head.parameters(), lr=lr, weight_decay=1e-2)
    criterion = CCCLoss()
    full_loader = DataLoader(
        TensorDataset(embeddings, torch.from_numpy(targets)),
        batch_size=batch_size,
        shuffle=True,
    )
    final_head.train()
    for _ in range(epochs):
        for bx, by in full_loader:
            bx, by = bx.to(device), by.to(device)
            optimizer.zero_grad()
            loss = criterion(final_head(bx), by)
            loss.backward()
            optimizer.step()

    final_head.eval()
    return final_head.cpu()


def main():
    parser = argparse.ArgumentParser(description="Train REVE Task Heads (Milestone 4)")
    parser.add_argument("--montage", choices=["4ch", "8ch"], default="8ch")
    parser.add_argument("--data-dir", type=str, default="data/processed")
    parser.add_argument("--ckpt-dir", type=str, default="checkpoints")
    parser.add_argument("--config", type=str, default="config/pipeline_params.yaml")
    parser.add_argument("--offline-backbone", action="store_true", help="Skip Hugging Face download and use local fallback encoder")
    args = parser.parse_args()

    with open(args.config, "r", encoding="utf-8") as f:
        cfg = yaml.safe_load(f)

    channels = cfg["montages"][args.montage]["channels"]
    ckpt_path = Path(args.ckpt_dir)
    ckpt_path.mkdir(parents=True, exist_ok=True)
    data_path = Path(args.data_dir)

    backbone = REVEBackboneWrapper(
        channel_names=channels,
        use_pretrained=not args.offline_backbone,
    )
    device = backbone.device

    # 1. Train Focus/Rest Head on EEGMAT
    eegmat_file = data_path / f"eegmat_{args.montage}.npz"
    if eegmat_file.exists():
        d_eegmat = np.load(eegmat_file)
        embs_eegmat = extract_all_embeddings(backbone, d_eegmat["X"])
        focus_head = train_focus_head(embs_eegmat, d_eegmat["y"], d_eegmat["subjects"], device=device)
        out_focus = ckpt_path / f"head_focus_{args.montage}.pt"
        torch.save(
            {
                "state_dict": focus_head.state_dict(),
                "embed_dim": backbone.embed_dim,
                "channels": channels,
                "is_hf_reve": backbone.is_hf_reve,
            },
            out_focus,
        )
        print(f"[Checkpoint] Saved Focus/Rest head -> {out_focus}")
    else:
        print(f"[Warning] {eegmat_file} not found. Run `python -m training.prepare_eegmat` first.")

    # 2. Train Valence/Arousal Head on DEAP
    deap_file = data_path / f"deap_{args.montage}.npz"
    if deap_file.exists():
        d_deap = np.load(deap_file)
        embs_deap = extract_all_embeddings(backbone, d_deap["X"])
        affect_head = train_affect_head(embs_deap, d_deap["y"], d_deap["subjects"], device=device)
        out_affect = ckpt_path / f"head_affect_{args.montage}.pt"
        torch.save(
            {
                "state_dict": affect_head.state_dict(),
                "embed_dim": backbone.embed_dim,
                "channels": channels,
                "is_hf_reve": backbone.is_hf_reve,
            },
            out_affect,
        )
        print(f"[Checkpoint] Saved Valence/Arousal head -> {out_affect}")
    else:
        print(f"[Warning] {deap_file} not found. Run `python -m training.prepare_deap` first.")


if __name__ == "__main__":
    main()
