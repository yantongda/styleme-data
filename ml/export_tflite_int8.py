"""将训练好的服装属性模型导出为 TFLite INT8（全整数量化）。

流程：PyTorch -> ONNX -> TensorFlow SavedModel -> TFLite INT8
  - 输入：NHWC [1, 224, 224, 3]，原始 0..255 像素（模型内部已含归一化）
  - 输出：[1, num_classes] 的 sigmoid 前 logits（端侧再 sigmoid）
  - INT8 全量化：inference_input_type / output_type = int8，代表性数据集校准

用法：
  python export_tflite_int8.py \
      --checkpoint ./checkpoints/best.pth \
      --calib_dir ./data/calibration \
      --output ./model_int8.tflite

隐私：仅本地转换，产物放入 App 沙盒 models/ 做端侧推理，无网络请求。
"""

import argparse
import os

import numpy as np
import torch
from PIL import Image
from torchvision import transforms

import attributes_schema
from model import ExportWrapper, build_model, IMG_SIZE


def parse_args():
    p = argparse.ArgumentParser(description="导出 TFLite INT8 模型")
    p.add_argument("--checkpoint", required=True)
    p.add_argument("--calib_dir", required=True,
                   help="校准用图片目录（建议 >=200 张，覆盖真实分布）")
    p.add_argument("--output", default="./model_int8.tflite")
    p.add_argument("--img_size", type=int, default=IMG_SIZE)
    p.add_argument("--num_calib", type=int, default=200)
    p.add_argument("--io_float", action="store_true",
                   help="退化为权重 INT8、输入输出 float 的混合量化")
    return p.parse_args()


def load_model(checkpoint_path: str, img_size: int):
    ckpt = torch.load(checkpoint_path, map_location="cpu")
    num_classes = ckpt["num_classes"]
    model = build_model(num_classes, pretrained=False)
    model.load_state_dict(ckpt["state_dict"])
    model.eval()
    return ExportWrapper(model).eval()


def export_onnx(wrapper: torch.nn.Module, img_size: int, onnx_path: str):
    dummy = torch.randn(1, img_size, img_size, 3)  # NHWC
    torch.onnx.export(
        wrapper,
        dummy,
        onnx_path,
        input_names=["input"],
        output_names=["logits"],
        opset_version=13,
        dynamic_axes={"input": {0: "batch"}, "logits": {0: "batch"}},
    )
    print(f"ONNX 已导出: {onnx_path}")


def representative_dataset_gen(calib_dir: str, img_size: int, num_calib: int):
    """生成 NHWC float32 (0..255) 校准样本。"""
    tf = transforms.Compose([
        transforms.Resize(img_size),
        transforms.CenterCrop(img_size),
        transforms.ToTensor(),
        transforms.Lambda(lambda t: t.mul(255.0)),
    ])
    files = [
        f for f in os.listdir(calib_dir)
        if f.lower().endswith((".jpg", ".jpeg", ".png"))
    ]
    files = files[:num_calib]
    for f in files:
        img = Image.open(os.path.join(calib_dir, f)).convert("RGB")
        t = tf(img).numpy()          # CHW, 0..255
        t = t.transpose(1, 2, 0)     # HWC
        t = np.expand_dims(t, 0).astype(np.float32)  # NHWC
        yield [t]


def convert_to_tflite(saved_model_dir: str, output_path: str,
                      rep_gen, io_float: bool):
    import tensorflow as tf

    converter = tf.lite.TFLiteConverter.from_saved_model(saved_model_dir)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    converter.representative_dataset = rep_gen
    if io_float:
        # 混合量化：权重 INT8，激活/输入输出 float。App 端无需量化输入。
        converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS]
    else:
        # 全 INT8 量化：输入输出均为 int8。
        converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
        converter.target_spec.supported_types = [tf.int8]
        converter.inference_input_type = tf.int8
        converter.inference_output_type = tf.int8
    tflite_model = converter.convert()

    with open(output_path, "wb") as f:
        f.write(tflite_model)
    print(f"TFLite 已导出: {output_path} ({len(tflite_model)/1024:.1f} KB)")


def main():
    args = parse_args()

    wrapper = load_model(args.checkpoint, args.img_size)

    onnx_path = os.path.splitext(args.output)[0] + ".onnx"
    export_onnx(wrapper, args.img_size, onnx_path)

    # ONNX -> TensorFlow SavedModel
    import onnx
    from onnx_tf.backend import prepare

    onnx_model = onnx.load(onnx_path)
    tf_rep = prepare(onnx_model)
    saved_model_dir = os.path.splitext(args.output)[0] + "_savedmodel"
    tf_rep.export_graph_to_saved_model(saved_model_dir)
    print(f"SavedModel 已导出: {saved_model_dir}")

    rep_gen = lambda: representative_dataset_gen(
        args.calib_dir, args.img_size, args.num_calib)
    convert_to_tflite(saved_model_dir, args.output, rep_gen, args.io_float)

    # 体积对比
    pt_size = os.path.getsize(args.checkpoint) / 1024
    tfl_size = os.path.getsize(args.output) / 1024
    print(f"检查点: {pt_size:.1f} KB -> TFLite INT8: {tfl_size:.1f} KB "
          f"(压缩 {pt_size / max(tfl_size, 1):.1f}x)")

    # ------------------------------------------------------------------
    # 备选现代路径（无需 TF/onnx-tf，Google 官方 PyTorch->TFLite 工具）：
    #   pip install ai-edge-torch
    #   import ai_edge_torch, ai_edge_torch.quantize as q
    #   sample = (torch.randn(1, args.img_size, args.img_size, 3),)
    #   edge = ai_edge_torch.export(wrapper.eval(), sample)
    #   # 用代表性数据集做 INT8 量化（API 随版本略有差异，请参照官方文档）
    #   quantized = q.quantize_model(wrapper.eval(), q.QuantConfig(
    #       representative_dataset=rep_gen, ...))
    #   edge_q = ai_edge_torch.export(quantized, sample)
    #   edge_q.export(args.output)
    # ------------------------------------------------------------------


if __name__ == "__main__":
    main()
