"""服装属性识别训练脚本（MobileNetV3-Small，多标签分类）。

用法示例：
  python train.py \
      --data_dir ./data/images \
      --train_csv ./data/train.csv \
      --val_csv ./data/val.csv \
      --epochs 50 --batch_size 64 --lr 3e-4 \
      --output_dir ./checkpoints

数据全部本地，不外传。
"""

import argparse
import os

import torch
import torch.nn as nn
from torch.amp import autocast, GradScaler
from torch.optim import AdamW
from torch.optim.lr_scheduler import CosineAnnealingLR
from torch.utils.data import DataLoader

import attributes_schema
from dataset import ClothingAttributeDataset
from model import build_model, IMG_SIZE

try:
    from sklearn.metrics import average_precision_score
    HAS_SKLEARN = True
except ImportError:
    HAS_SKLEARN = False


def parse_args():
    p = argparse.ArgumentParser(description="训练服装属性识别模型")
    p.add_argument("--data_dir", required=True, help="图片根目录")
    p.add_argument("--train_csv", required=True)
    p.add_argument("--val_csv", required=True)
    p.add_argument("--epochs", type=int, default=50)
    p.add_argument("--batch_size", type=int, default=64)
    p.add_argument("--lr", type=float, default=3e-4)
    p.add_argument("--weight_decay", type=float, default=1e-4)
    p.add_argument("--num_workers", type=int, default=4)
    p.add_argument("--img_size", type=int, default=IMG_SIZE)
    p.add_argument("--no_pretrained", action="store_true")
    p.add_argument("--output_dir", default="./checkpoints")
    p.add_argument("--seed", type=int, default=42)
    return p.parse_args()


def compute_pos_weight(dataset: ClothingAttributeDataset, device="cpu"):
    """统计每个属性的正样本数，计算 BCE 的 pos_weight。"""
    acc = torch.zeros(dataset.num_classes)
    for _, target in dataset:
        acc += target.cpu()
    # pos_weight = (负 + 1) / (正 + 1)，避免除零。
    pos_weight = (len(dataset) - acc + 1.0) / (acc + 1.0)
    return pos_weight.to(device)


@torch.no_grad()
def evaluate(model, loader, criterion, device):
    model.eval()
    all_pred, all_tgt = [], []
    total_loss = 0.0
    for x, y in loader:
        x, y = x.to(device), y.to(device)
        with autocast(device_type="cuda", enabled=device.type == "cuda"):
            logits = model(x)
            loss = criterion(logits, y)
        total_loss += loss.item() * x.size(0)
        all_pred.append(torch.sigmoid(logits).cpu())
        all_tgt.append(y.cpu())
    preds = torch.cat(all_pred, 0).numpy()
    tgts = torch.cat(all_tgt, 0).numpy()

    if HAS_SKLEARN:
        aps = []
        for i in range(tgts.shape[1]):
            if tgts[:, i].sum() == 0:
                continue
            aps.append(average_precision_score(tgts[:, i], preds[:, i]))
        map_score = sum(aps) / len(aps) if aps else 0.0
    else:
        # 无 sklearn 时退化为阈值 0.5 的准确率。
        map_score = ((preds > 0.5).astype(float) == tgts).mean()
    return total_loss / len(loader.dataset), float(map_score)


def main():
    args = parse_args()
    torch.manual_seed(args.seed)

    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    print(f"设备: {device}")

    labels, num_classes, _ = attributes_schema.build_attribute_index()
    print(f"属性数: {num_classes}")

    train_ds = ClothingAttributeDataset(
        args.train_csv, args.data_dir, labels, args.img_size, train=True)
    val_ds = ClothingAttributeDataset(
        args.val_csv, args.data_dir, labels, args.img_size, train=False)

    train_loader = DataLoader(
        train_ds, batch_size=args.batch_size, shuffle=True,
        num_workers=args.num_workers, pin_memory=True)
    val_loader = DataLoader(
        val_ds, batch_size=args.batch_size, shuffle=False,
        num_workers=args.num_workers, pin_memory=True)

    model = build_model(num_classes, pretrained=not args.no_pretrained).to(device)
    pos_weight = compute_pos_weight(train_ds, device)
    criterion = nn.BCEWithLogitsLoss(pos_weight=pos_weight)
    optimizer = AdamW(model.parameters(), lr=args.lr, weight_decay=args.weight_decay)
    scheduler = CosineAnnealingLR(optimizer, T_max=args.epochs)
    scaler = GradScaler(enabled=device.type == "cuda")

    os.makedirs(args.output_dir, exist_ok=True)
    best_map = 0.0

    for epoch in range(1, args.epochs + 1):
        model.train()
        running = 0.0
        for x, y in train_loader:
            x, y = x.to(device), y.to(device)
            optimizer.zero_grad()
            with autocast(device_type="cuda", enabled=device.type == "cuda"):
                logits = model(x)
                loss = criterion(logits, y)
            scaler.scale(loss).backward()
            scaler.step(optimizer)
            scaler.update()
            running += loss.item() * x.size(0)
        scheduler.step()

        train_loss = running / len(train_loader.dataset)
        val_loss, val_map = evaluate(model, val_loader, criterion, device)
        print(f"[Epoch {epoch}/{args.epochs}] "
              f"train_loss={train_loss:.4f} val_loss={val_loss:.4f} "
              f"val_mAP={val_map:.4f}")

        if val_map > best_map:
            best_map = val_map
            ckpt = {
                "state_dict": model.state_dict(),
                "num_classes": num_classes,
                "attribute_index": labels,
                "img_size": args.img_size,
            }
            torch.save(ckpt, os.path.join(args.output_dir, "best.pth"))
            print(f"  -> 保存最佳模型 (mAP={best_map:.4f})")

    # 额外导出 TorchScript 供参考（端侧最终使用 TFLite）。
    model.eval()
    dummy = torch.randn(1, 3, args.img_size, args.img_size)
    scripted = torch.jit.trace(model.cpu(), dummy)
    scripted.save(os.path.join(args.output_dir, "model_scripted.pt"))
    print(f"训练完成。最佳 mAP={best_map:.4f}，检查点: {args.output_dir}/best.pth")


if __name__ == "__main__":
    main()
