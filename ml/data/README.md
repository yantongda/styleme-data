# 60 维核心属性标注基线

`wardrobe_gallery.csv` 由 `tool/wardrobe_assets/export_ml_dataset.py` 从 `attribute_vectors.jsonl` 与 `items.csv` 生成，字段与 [dataset.py](../dataset.py) 一致：`image,labels`。

- **标签契约**：[attributes_schema.py](../attributes_schema.py) 的 **60 维多标签（9 组）**，分号分隔裸值。每行 9 个显著标签（每组 1 个）。
- **image 路径**：相对本目录（`ml/data`），指向 `wardrobe_assets/<风格>/<品类>/<编号>_main.png`，不重复占空间。
- **当前规模**：8 件（已生成的授权图）；每日 09:00 定时任务补图后重跑导出脚本会自动扩充，与 40 件全量同步。

## 训练命令（需 PyTorch / torchvision 环境，当前打包环境未安装）
```bash
python tool/wardrobe_assets/export_ml_dataset.py
python ml/train.py --data_dir ml/data --train_csv ml/data/train.csv --val_csv ml/data/val.csv \
    --epochs 50 --batch_size 8 --output_dir ml/checkpoints
python ml/export_tflite_int8.py ...
```

> 8 件仅作管线自检与 label 契约校验，不足以训练可用模型；真正兑现「端侧自动建档」仍需扩充公开/合成数据集 + 云端蒸馏。
