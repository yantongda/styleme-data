# -*- coding: utf-8 -*-
"""把 taxonomy.json 从 1.0.0 升级到 1.1.0：补齐受控词表、候选风格与 61 维 ML 映射。

保持已排期的 8 风格 × 5 品类、items.csv、prompts.jsonl 与已生成资产完全兼容。
"""
import json
import os

ROOT = r"D:\StyleMe"
TAX = os.path.join(ROOT, "wardrobe_assets", "taxonomy.json")


def main():
    tax = json.load(open(TAX, encoding="utf-8"))
    tax["version"] = "1.1.0"
    tax["updated_at"] = "2026-12-28"
    tax["note"] = ("标签体系是数据不是代码：风格/材质/色系/工艺/场景随流行演进，只改本文件并升版本。"
                   "active=已排期生产（有 items），planned=候选待排期；vocabularies 为各组受控词表，"
                   "与 ml/attributes_schema.py 的 61 维标签同源。")

    tax["tag_groups"] = ["风格", "品类", "材质", "版型", "工艺", "色系", "图案",
                         "袖长", "衣长", "季节", "场合", "搭配", "场景"]

    # 风格：8 个 active 不变，补 12 个 planned 候选（不进生产，只作标签与趋势入口）
    planned_styles = [
        ("09", "静奢老钱", "低调质感、克制的贵气、天然纤维光泽", "驼色", "#C6A982", ["老钱风", "Quiet Luxury", "静奢风"]),
        ("10", "Clean Fit", "干净合身、无多余装饰、纯色利落", "象牙白", "#F2EDE3", ["极简干净", "干净穿搭"]),
        ("11", "城市通勤", "挺括耐看、轻便好活动、低饱和", "石墨灰", "#6F7175", ["City Commute", "都市通勤"]),
        ("12", "多巴胺", "明快撞色、轻盈愉悦、高饱和点缀", "珊瑚橙", "#E8835C", ["亮色穿搭", "彩色穿搭"]),
        ("13", "芭蕾风", "柔软薄纱、缎带、收腰蓬裙", "雾粉", "#E6C9CE", ["Balletcore", "芭蕾核"]),
        ("14", "City Boy", "宽松层次、工装口袋、日系休闲", "橄榄绿", "#6E7756", ["日系城市", "城市男孩"]),
        ("15", "轻户外", "轻量防水、速干、城市到山野两穿", "鼠尾草绿", "#9BA88F", ["Urban Outdoor", "轻山系"]),
        ("16", "复古港风", "高腰宽肩、水洗牛仔、浓烈配色", "酒红", "#8C3B42", ["港风", "90年代复古"]),
        ("17", "温柔知性", "柔和垂坠、浅色系、细针织", "藕粉", "#D9B8B0", ["知性风", "温柔风"]),
        ("18", "Y2K 回潮", "金属光泽、低腰、机能配饰", "银灰", "#BFC4C8", ["千禧风", "Y2K"]),
        ("19", "度假慵懒", "透气轻薄、宽松飘逸、自然褶皱", "海盐蓝", "#A8C4D4", ["度假风", "海岛风"]),
        ("20", "国风新锐", "改良立领、现代剪裁、暗纹提花", "黛青", "#4F6472", ["新中式改良", "现代国风"]),
    ]
    existing = {s["id"] for s in tax["styles"]}
    for sid, name, seg, color, hexv, aliases in planned_styles:
        if sid not in existing:
            tax["styles"].append({
                "id": sid, "name": name, "status": "planned", "segment": seg,
                "color": color, "hex": hexv, "aliases": aliases, "merged_into": None,
            })
    for s in tax["styles"]:
        s.setdefault("status", "active")

    tax["vocabularies"] = {
        "风格": [s["name"] for s in tax["styles"]],
        "品类": ["上衣", "下装", "外套", "鞋", "包", "帽子", "首饰", "围巾", "连衣裙", "配饰"],
        "材质": ["棉", "麻", "丝", "羊毛", "羊绒", "涤纶", "锦纶", "牛仔", "皮革", "植鞣牛皮",
                 "头层牛皮", "亚麻", "真丝", "雪纺", "摇粒绒", "尼龙", "Cordura 尼龙",
                 "帆布", "呢料", "针织", "罗纹针织", "网眼", "TPU", "EVA", "绒面", "提花缎"],
        "版型": ["合身直身", "修身", "宽松", "宽松微A", "宽松落肩", "箱型短款", "微廓形",
                 "廓形连帽", "高腰直筒", "高腰A字", "高腰阔腿", "中腰直筒", "直筒宽松",
                 "宽松束脚", "贴身工字", "短款微A", "硬挺梯形", "软塌水桶", "方圆廓形"],
        "工艺": ["单排扣", "双排扣", "尖驳领", "平驳领", "暗门襟", "压褶", "压胶缝", "双明线",
                 "铜铆钉", "贝壳扣", "手工盘扣", "斜襟", "立领", "包边领口", "抽绳下摆",
                 "隐藏拉链", "侧隐形拉链", "金属按扣", "织带袢", "压线", "翻边", "固特异缝线",
                 "手工缝线", "千层底", "猫须水洗", "磨边", "镶边", "反光条", "外挂织带"],
        "色系": ["燕麦灰", "奶油白", "靛蓝", "炭黑", "雾灰蓝", "月白", "苔绿", "酒红格",
                 "米杏", "浅灰褐", "深棕", "中蓝", "做旧卡其", "哑光黑", "黑灰", "浅灰",
                 "白蓝", "烟青", "玄黑", "卡其", "深藏蓝", "藏蓝", "驼色", "象牙白",
                 "石墨灰", "珊瑚橙", "雾粉", "橄榄绿", "鼠尾草绿", "酒红", "藕粉",
                 "银灰", "海盐蓝", "黛青", "灰褐", "米白", "浅棕", "深棕", "深蓝"],
        "图案": ["纯色", "条纹", "格子", "波点", "印花", "提花暗纹", "拼色", "拼接", "渐变"],
        "袖长": ["无袖", "短袖", "七分袖", "长袖"],
        "衣长": ["短款", "常规", "长款"],
        "季节": ["春", "夏", "秋", "冬", "四季"],
        "场合": ["日常", "通勤", "会议", "约会", "周末", "度假", "运动", "徒步", "露营",
                 "雅集", "节庆", "学院", "聚会", "正式"],
        "搭配": ["自由文本，逗号或顿号分隔的品名"],
        "场景": ["季节 + 场合组合，斜杠分隔"],
    }

    # 与 ml/attributes_schema.py 61 维标签对齐（图鉴标签 → ML 属性组）
    tax["ml_schema_map"] = {
        "source": "ml/attributes_schema.py",
        "color": ["色系"],
        "style": ["风格"],
        "pattern": ["图案"],
        "sleeve": ["袖长"],
        "length": ["衣长"],
        "season": ["季节"],
        "gender": ["中性"],
        "occasion": ["场合", "场景"],
        "material": ["材质"],
    }

    tax["migrations"].append({
        "from_version": "1.0.0", "to_version": "1.1.0",
        "tag_renames": {"藏青": "深藏蓝", "米色": "米杏", "军绿": "苔绿"},
        "merged_styles": [],
        "added": ["vocabularies", "planned_styles(12)", "ml_schema_map"],
    })

    json.dump(tax, open(TAX, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    print("taxonomy v%s styles=%d active=%d planned=%d vocab_groups=%d ml_groups=%d" % (
        tax["version"], len(tax["styles"]),
        sum(1 for s in tax["styles"] if s["status"] == "active"),
        sum(1 for s in tax["styles"] if s["status"] == "planned"),
        len(tax["vocabularies"]), len(tax["ml_schema_map"]) - 1))


if __name__ == "__main__":
    main()
