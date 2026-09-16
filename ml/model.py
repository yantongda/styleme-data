"""服装属性识别模型定义（MobileNetV3-Small，多标签分类）。

设计要点：
- 归一化（/255 + ImageNet mean/std）烘焙进模型，导出的 TFLite 直接接收
  原始 0..255 像素，移动端无需在 App 内手动归一化。
- 训练与导出共用同一模型结构，保证权重一致。
- 所有训练数据均本地读取，不外传，符合隐私红线。
"""

import torch
import torch.nn as nn
import torchvision

IMG_SIZE = 224
# ImageNet 预训练均值/标准差（输入为 0..255 时，模型内部先 /255 再归一化）。
IMAGENET_MEAN = [0.485, 0.456, 0.406]
IMAGENET_STD = [0.229, 0.224, 0.225]


class Scale(nn.Module):
    """将 0..255 像素缩放为 0..1。"""

    def __init__(self, scale: float) -> None:
        super().__init__()
        self.scale = scale

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return x * self.scale


class Normalize(nn.Module):
    """可学习的常量归一化层（作为模块便于导出到 TFLite）。"""

    def __init__(self, mean, std) -> None:
        super().__init__()
        self.register_buffer('mean', torch.tensor(mean).view(1, 3, 1, 1))
        self.register_buffer('std', torch.tensor(std).view(1, 3, 1, 1))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return (x - self.mean) / self.std


class ClothingAttributeModel(nn.Module):
    """服装属性多标签识别模型。"""

    def __init__(self, num_classes: int, pretrained: bool = True) -> None:
        super().__init__()
        # 前置：/255 + 归一化，输入为 0..255 float。
        self.pre = nn.Sequential(
            Scale(1.0 / 255.0),
            Normalize(IMAGENET_MEAN, IMAGENET_STD),
        )
        weights = (
            torchvision.models.MobileNet_V3_Small_Weights.IMAGENET1K_V1
            if pretrained
            else None
        )
        self.backbone = torchvision.models.mobilenet_v3_small(weights=weights)
        # 替换分类头：backbone.last_channel 对 small 为 576。
        self.backbone.classifier = nn.Sequential(
            nn.Dropout(p=0.2, inplace=False),
            nn.Linear(self.backbone.last_channel, num_classes),
        )

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        x = self.pre(x)
        return self.backbone(x)


class ExportWrapper(nn.Module):
    """导出包装：将输入从 NHWC 转为 NCHW，使 TFLite 输入为 [1,224,224,3]。"""

    def __init__(self, model: nn.Module) -> None:
        super().__init__()
        self.model = model

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        # x: NHWC -> NCHW
        x = x.permute(0, 3, 1, 2)
        return self.model(x)


def build_model(num_classes: int, pretrained: bool = True) -> ClothingAttributeModel:
    return ClothingAttributeModel(num_classes=num_classes, pretrained=pretrained)
