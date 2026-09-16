/// 结构化天气信息（LLM 推荐 Prompt 的 `[WEATHER]` 段输入）。
///
/// 应用当前无网络权限，天气由**用户手动录入或语音录入**（零网络红线），
/// 常见形态是「中雨 20°C」「晴 25°C」这类自由文本。本类负责：
/// - [WeatherInfo.fromText]：从自由文本解析出温度 / 天气状况 / 风力；
/// - [toPromptLine]：输出给 LLM 的结构化一行（如「20°C，中雨，微风」）。
///
/// 无法解析的字段留空，Prompt 中自动省略（不臆造天气）。
class WeatherInfo {
  /// 摄氏温度（无法解析为 null）。
  final double? temperature;

  /// 天气状况：晴 / 多云 / 阴 / 小雨 / 中雨 / 大雨 / 雪 / 风 …（空为未识别）。
  final String condition;

  /// 风力描述（如「微风」「3-4级」），空为未识别。
  final String wind;

  /// 原始文本（兜底展示与规则过滤复用）。
  final String raw;

  const WeatherInfo({
    this.temperature,
    this.condition = '',
    this.wind = '',
    this.raw = '',
  });

  /// 是否没有任何可用信息（全空）。
  bool get isEmpty =>
      temperature == null && condition.isEmpty && wind.isEmpty && raw.isEmpty;

  /// 已知天气状况关键词（按匹配优先级：先长后短，避免「小雨」被「雨」抢先）。
  static const List<String> kConditionKeywords = <String>[
    '雷阵雨',
    '阵雨',
    '小雨',
    '中雨',
    '大雨',
    '暴雨',
    '雨夹雪',
    '小雪',
    '中雪',
    '大雪',
    '阴',
    '多云',
    '晴',
    '雪',
    '雨',
    '雾',
    '霾',
  ];

  /// 从自由文本解析（如「中雨 20°C」「晴 25°C 微风」）。
  ///
  /// - 温度：匹配 `-?\d+(\.\d+)?` + 可选 `°C / ℃ / 度`；
  /// - 状况：按 [kConditionKeywords] 首个命中；
  /// - 风力：匹配「微风」「无风」或 `N-N 级`。
  factory WeatherInfo.fromText(String text) {
    final String raw = text.trim();
    if (raw.isEmpty) return WeatherInfo(raw: raw);

    // 1) 温度：优先匹配带单位的（20°C / 20℃ / 20度），否则取首个数字。
    double? temp;
    final RegExpMatch? withUnit =
        RegExp(r'(-?\d+(?:\.\d+)?)\s*(?:°C|℃|度)').firstMatch(raw);
    if (withUnit != null) {
      temp = double.tryParse(withUnit.group(1)!);
    } else {
      final RegExpMatch? bare = RegExp(r'(-?\d+(?:\.\d+)?)').firstMatch(raw);
      // 裸数字仅在合理气温范围（-40 ~ 50）内才认定为温度。
      if (bare != null) {
        final double? v = double.tryParse(bare.group(1)!);
        if (v != null && v >= -40 && v <= 50) temp = v;
      }
    }

    // 2) 天气状况：关键词首个命中（列表已按「长词优先」排列）。
    String condition = '';
    for (final String key in kConditionKeywords) {
      if (raw.contains(key)) {
        condition = key;
        break;
      }
    }

    // 3) 风力。
    String wind = '';
    final RegExpMatch? windMatch =
        RegExp(r'(微风|无风|\d\s*[-~至]\s*\d\s*级|\d\s*级)').firstMatch(raw);
    if (windMatch != null) wind = windMatch.group(1)!.replaceAll(' ', '');

    return WeatherInfo(
      temperature: temp,
      condition: condition,
      wind: wind,
      raw: raw,
    );
  }

  /// 温度整数（四舍五入）；无温度返回 null。
  int? get temperatureInt => temperature?.round();

  /// 冷 / 凉 / 温 / 热 四档体感（供 Prompt 与规则过滤共用）。
  ///
  /// 阈值：`<= 8` 冷，`9 ~ 17` 凉，`18 ~ 27` 温，`>= 28` 热。
  String get temperatureBand {
    final int? t = temperatureInt;
    if (t == null) return '';
    if (t <= 8) return '冷';
    if (t <= 17) return '凉';
    if (t <= 27) return '温';
    return '热';
  }

  /// 是否降水天气（雨 / 雪）。
  bool get isPrecipitation =>
      condition.contains('雨') || condition.contains('雪');

  /// 输出给 LLM 的一行结构化描述（如「20°C，中雨，微风，体感凉」）。
  ///
  /// 无法解析任何字段时回退原始文本；若原始文本也为空则返回空串。
  String toPromptLine() {
    final List<String> parts = <String>[];
    final int? t = temperatureInt;
    if (t != null) parts.add('$t°C');
    if (condition.isNotEmpty) parts.add(condition);
    if (wind.isNotEmpty) parts.add(wind);
    final String band = temperatureBand;
    if (band.isNotEmpty) parts.add('体感$band');
    if (parts.isEmpty) return raw;
    return parts.join('，');
  }

  @override
  String toString() => 'WeatherInfo(temp: $temperature, condition: '
      '$condition, wind: $wind, raw: $raw)';
}
