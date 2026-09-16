"""服装属性标签 schema（多标签）。

每个属性值对应 multi-hot 向量中的一维。标签字符串在各组之间保持唯一，
便于用 CSV 中以分号分隔的裸值标注（如 "红;通勤;长袖;秋;女;棉"）。

分组与用户档案的「风格/场景/颜色偏好」对齐，方便后续穿搭匹配。
"""

# (分组名, [属性值...])
ATTRIBUTE_GROUPS = [
    ("color", ["黑", "白", "灰", "红", "粉", "橙", "黄", "绿", "蓝",
               "紫", "棕", "米", "金", "银"]),
    ("style", ["简约", "通勤", "休闲", "商务", "运动风", "复古",
               "甜美", "街头", "极简", "轻奢"]),
    ("pattern", ["纯色", "条纹", "格子", "波点", "印花", "拼接", "渐变"]),
    ("sleeve", ["无袖", "短袖", "七分袖", "长袖"]),
    ("length", ["短款", "常规", "长款"]),
    ("season", ["春", "夏", "秋", "冬"]),
    ("gender", ["男", "女", "中性"]),
    ("occasion", ["日常", "上班", "约会", "运动", "旅行", "正式", "居家", "聚会"]),
    ("material", ["棉", "麻", "丝", "羊毛", "涤纶", "牛仔", "皮革"]),
]


def build_attribute_index():
    """返回 (labels, num_classes, group_of)。

    - labels: 有序标签列表（multi-hot 的索引顺序）
    - group_of: {label: group} 映射，用于分组指标统计
    """
    labels: list[str] = []
    group_of: dict[str, str] = {}
    for group, values in ATTRIBUTE_GROUPS:
        for v in values:
            assert v not in group_of, f"标签重复: {v}"
            labels.append(v)
            group_of[v] = group
    return labels, len(labels), group_of


if __name__ == "__main__":
    labels, n, _ = build_attribute_index()
    print(f"总属性数: {n}")
    for g, vs in ATTRIBUTE_GROUPS:
        print(f"  {g}: {len(vs)} 个")
