/// 零录入建档草稿：一张照片 + AI 自动推断的主色与粗分类。
///
/// 用户不填任何表单；品类只作为「对/改一个词」的轻确认，默认由系统推断。
library;

class WardrobeDraft {
  const WardrobeDraft({
    required this.name,
    required this.category,
    required this.color,
    required this.colorHex,
    required this.imageBytes,
  });

  final String name;
  final String category; // top / outer / bottom / shoes / accessory
  final String color;
  final String colorHex;
  final List<int> imageBytes;

  WardrobeDraft copyWith({String? category}) => WardrobeDraft(
        name: name,
        category: category ?? this.category,
        color: color,
        colorHex: colorHex,
        imageBytes: imageBytes,
      );
}
