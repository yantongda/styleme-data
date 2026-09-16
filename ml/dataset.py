"""服装属性数据集（多标签）。

CSV 格式（含表头）：image,labels
- image: 图片文件名（相对于 data_dir）
- labels: 以分号分隔的属性值，如 "红;通勤;长袖;秋;女;棉"

数据全部本地读取，不外传。
"""

import os

import pandas as pd
from PIL import Image
from torch.utils.data import Dataset
from torchvision import transforms

from model import IMG_SIZE


class ClothingAttributeDataset(Dataset):
    def __init__(
        self,
        csv_path: str,
        data_dir: str,
        attribute_index: list[str],
        img_size: int = IMG_SIZE,
        train: bool = True,
    ) -> None:
        self.df = pd.read_csv(csv_path)
        self.data_dir = data_dir
        self.attribute_index = attribute_index
        self.num_classes = len(attribute_index)
        self.label2idx = {l: i for i, l in enumerate(attribute_index)}
        self.train = train

        # 训练：随机裁剪 + 水平翻转；输入保持 0..255 float（模型内部归一化）。
        if train:
            self.tf = transforms.Compose([
                transforms.RandomResizedCrop(img_size, scale=(0.8, 1.0)),
                transforms.RandomHorizontalFlip(),
                transforms.ToTensor(),
                transforms.Lambda(lambda t: t.mul(255.0)),
            ])
        else:
            self.tf = transforms.Compose([
                transforms.Resize(int(img_size * 1.14)),
                transforms.CenterCrop(img_size),
                transforms.ToTensor(),
                transforms.Lambda(lambda t: t.mul(255.0)),
            ])

    def __len__(self) -> int:
        return len(self.df)

    def __getitem__(self, idx: int):
        row = self.df.iloc[idx]
        path = os.path.join(self.data_dir, str(row["image"]))
        img = Image.open(path).convert("RGB")
        img = self.tf(img)

        raw = row["labels"]
        labels = str(raw).split(";") if pd.notna(raw) else []
        target = torch.zeros(self.num_classes, dtype=torch.float32)
        for l in labels:
            l = l.strip()
            if l in self.label2idx:
                target[self.label2idx[l]] = 1.0
        return img, target
