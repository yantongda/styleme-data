# -*- coding: utf-8 -*-
"""以 ml/attributes_schema.py 的 60 维多标签为核心，把图鉴 40 件编码为 multi-hot 向量。

60 维是唯一权威 schema：云端训练、端侧识别、推荐、衣橱统计均以此为准。
taxonomy.json 的扩展词表（工艺/版型/品类/搭配等）是细粒度补充，不替代核心 60 维。

用法：python tool/wardrobe_assets/attribute_vector.py
输出：wardrobe_assets/attribute_vectors.jsonl（每行 id + labels + vector(60)）
"""
import csv
import json
import os
import sys

ROOT = r"D:\StyleMe"
sys.path.insert(0, os.path.join(ROOT, "ml"))
import attributes_schema  # noqa: E402

ASSETS = os.path.join(ROOT, "wardrobe_assets")
OUT = os.path.join(ASSETS, "attribute_vectors.jsonl")

# 扩展词 → 60 维核心标签的归一映射（只做归一，不新增维度）
CANON = {
    "燕麦灰": "米", "奶油白": "白", "靛蓝": "蓝", "炭黑": "黑", "雾灰蓝": "蓝",
    "月白": "白", "苔绿": "绿", "酒红格": "红", "米杏": "米", "浅灰褐": "灰",
    "深棕": "棕", "中蓝": "蓝", "做旧卡其": "棕", "哑光黑": "黑", "黑灰": "黑",
    "浅灰": "灰", "白蓝": "白", "烟青": "蓝", "玄黑": "黑", "卡其": "棕",
    "深藏蓝": "蓝", "藏蓝": "蓝", "灰褐": "灰", "米白": "米", "浅棕": "棕",
    "深蓝": "蓝", "驼色": "棕", "象牙白": "白", "石墨灰": "灰", "珊瑚橙": "橙",
    "雾粉": "粉", "橄榄绿": "绿", "鼠尾草绿": "绿", "酒红": "红", "藕粉": "粉",
    "银灰": "银", "海盐蓝": "蓝", "黛青": "蓝", "金": "金", "银": "银",
    "极简通勤": "通勤", "法式松弛": "简约", "美式复古": "复古", "街头机能": "街头",
    "运动休闲": "运动风", "新中式": "简约", "户外山系": "休闲", "复古学院": "复古",
    "静奢老钱": "轻奢", "Clean Fit": "极简", "城市通勤": "通勤", "多巴胺": "甜美",
    "芭蕾风": "甜美", "City Boy": "休闲", "轻户外": "运动风", "复古港风": "复古",
    "温柔知性": "简约", "Y2K 回潮": "街头", "度假慵懒": "休闲", "国风新锐": "简约",
    "羊毛混纺": "羊毛", "精纺羊毛混纺": "羊毛", "水洗亚麻": "麻", "水洗亚麻100%": "麻",
    "棉麻混纺": "棉", "重磅纯棉牛仔": "牛仔", "重磅棉帆布": "棉", "防泼水尼龙": "涤纶",
    "弹力尼龙": "涤纶", "三层防泼水面料": "涤纶", "弹力锦纶混纺": "涤纶",
    "透气网眼针织": "涤纶", "桑蚕丝提花": "丝", "重磅真丝": "丝", "丝棉混纺提花": "丝",
    "棉麻鞋面": "麻", "荔枝纹牛皮": "皮革", "头层牛皮": "皮革", "软羊皮": "皮革",
    "油蜡牛皮": "皮革", "植鞣牛皮": "皮革", "光面牛皮": "皮革", "头层牛皮": "皮革",
    "网布+TPU": "涤纶", "飞织网面": "涤纶", "防水尼龙": "涤纶", "Cordura 尼龙": "涤纶",
    "帆布+皮革拼": "棉", "精梳棉呢料": "棉", "挺括呢料": "羊毛", "羊毛混纺呢料": "羊毛",
    "摇粒绒+耐磨拼片": "涤纶", "耐磨格纹尼龙": "涤纶", "反绒皮+防水面料": "皮革",
    "耐磨弹力斜纹": "棉", "耐磨格纹速干面料": "涤纶", "重磅棉帆布": "棉",
    "织锦缎面": "丝", "防水面料": "涤纶", "头层牛皮": "皮革",
}

KEYWORDS = {
    "color": ["黑", "白", "灰", "红", "粉", "橙", "黄", "绿", "蓝", "紫", "棕", "米", "金", "银"],
    "style": ["简约", "通勤", "休闲", "商务", "运动风", "复古", "甜美", "街头", "极简", "轻奢"],
    "pattern": ["纯色", "条纹", "格子", "波点", "印花", "拼接", "渐变"],
    "sleeve": ["无袖", "短袖", "七分袖", "长袖"],
    "length": ["短款", "常规", "长款"],
    "season": ["春", "夏", "秋", "冬"],
    "gender": ["中性"],
    "occasion": ["日常", "上班", "约会", "运动", "旅行", "正式", "居家", "聚会"],
    "material": ["棉", "麻", "丝", "羊毛", "涤纶", "牛仔", "皮革"],
}


def infer_labels(row):
    labels, label_of = [], {}
    for group, vals in attributes_schema.ATTRIBUTE_GROUPS:
        label_of.update({v: group for v in vals})

    def add(label):
        if label in label_of and label not in labels:
            labels.append(label)

    text = " ".join(str(row.get(k, "")) for k in
                    ["风格", "品名", "材质", "版型", "工艺", "色系", "色号", "场景", "搭配"])
    # 1) 核心标签直接命中
    for v in label_of:
        if v in text:
            add(v)
    # 2) 扩展词归一到核心标签
    for k, v in CANON.items():
        if k in text:
            add(v)
    # 3) 兜底：按品类/场景补季节与场合，保证每件至少有多维标注
    if not any(label_of[l] == "color" for l in labels):
        add("米")
    if not any(label_of[l] == "style" for l in labels):
        add("简约")
    if not any(label_of[l] == "material" for l in labels):
        if any(w in text for w in ["尼龙", "涤", "锦纶", "网", "TPU", "EVA"]):
            add("涤纶")
        elif "牛" in text and "仔" in text:
            add("牛仔")
        elif any(w in text for w in ["皮", "革"]):
            add("皮革")
        elif any(w in text for w in ["麻", "亚麻"]):
            add("麻")
        elif any(w in text for w in ["丝", "缎"]):
            add("丝")
        elif any(w in text for w in ["毛", "呢"]):
            add("羊毛")
        else:
            add("棉")
    if not any(label_of[l] == "season" for l in labels):
        season = "夏" if any(w in text for w in ["夏", "短袖", "背心", "短裤"]) else \
                 "冬" if any(w in text for w in ["冬", "冲锋衣", "抓绒", "呢", "靴"]) else \
                 "秋" if "秋" in text else "春"
        add(season)
    if not any(label_of[l] == "occasion" for l in labels):
        occ = "运动" if any(w in text for w in ["运动", "徒步", "跑鞋", "露营"]) else \
              "上班" if any(w in text for w in ["通勤", "会议", "上班"]) else \
              "约会" if "约会" in text else "日常"
        add(occ)
    if not any(label_of[l] == "sleeve" for l in labels):
        sl = "无袖" if any(w in text for w in ["马甲", "背心"]) else \
             "短袖" if "短袖" in text else "长袖"
        add(sl)
    if not any(label_of[l] == "length" for l in labels):
        add("短款" if "短款" in text else "常规")
    add("中性")
    if "格子" in text or "格纹" in text:
        add("格子")
    elif "拼接" in text:
        add("拼接")
    elif "印花" in text:
        add("印花")
    else:
        add("纯色")
    # 每维仅保留一个标签（multi-hot 中每组可多值，但这里按最显著值编码，保证无歧义）
    by_group = {}
    for l in labels:
        by_group.setdefault(label_of[l], []).append(l)
    final = [v[0] for _, v in by_group.items()]
    return final, label_of


def main():
    labels, n, group_of = attributes_schema.build_attribute_index()
    idx = {v: i for i, v in enumerate(labels)}
    rows = list(csv.DictReader(open(os.path.join(ASSETS, "items.csv"), encoding="utf-8-sig")))
    out = []
    for r in rows:
        finals, _ = infer_labels(r)
        vec = [0] * n
        for l in finals:
            vec[idx[l]] = 1
        out.append({
            "id": r["编号"], "style": r["风格"], "category": r["品类"],
            "labels": finals,
            "groups": {g: [l for l in finals if group_of[l] == g]
                       for g, _ in attributes_schema.ATTRIBUTE_GROUPS},
            "vector": vec, "schema_version": "60d-1.0",
        })
    with open(OUT, "w", encoding="utf-8") as f:
        for o in out:
            f.write(json.dumps(o, ensure_ascii=False) + "\n")
    print("schema=%d dims groups=%d items=%d -> %s" % (n, len(attributes_schema.ATTRIBUTE_GROUPS), len(out), OUT))


if __name__ == "__main__":
    main()
