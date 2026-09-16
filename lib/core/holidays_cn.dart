/// 中国法定节假日（2026-2027），内置默认，供首页标题展示「今天是什么日子」。
///
/// 仅用于本地展示，**不触发任何网络请求**；后续可由 CDN 下发 JSON 覆盖更新
/// （见 [CnHolidays.overrideFromJson]）。日期为官方放假区间（含调休），
/// 未覆盖到的年份/日期返回 null。
class CnHolidays {
  CnHolidays._();

  /// 放假区间（含起止日）；name 为节日名。
  ///
  /// 注：2026-2027 官方安排为内置默认值，可能与最终公告存在微调，
  /// CDN 下发后以 CDN 为准。
  static final List<({DateTime start, DateTime end, String name})> _ranges =
      <({DateTime start, DateTime end, String name})>[
    // —— 2026 ——
    (start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 1), name: '元旦'),
    (start: DateTime(2026, 2, 15), end: DateTime(2026, 2, 22), name: '春节'),
    (start: DateTime(2026, 4, 4), end: DateTime(2026, 4, 6), name: '清明'),
    (start: DateTime(2026, 5, 1), end: DateTime(2026, 5, 5), name: '劳动节'),
    (start: DateTime(2026, 6, 19), end: DateTime(2026, 6, 21), name: '端午'),
    (start: DateTime(2026, 9, 25), end: DateTime(2026, 9, 27), name: '中秋'),
    (start: DateTime(2026, 10, 1), end: DateTime(2026, 10, 7), name: '国庆'),
    // —— 2027 ——
    (start: DateTime(2027, 1, 1), end: DateTime(2027, 1, 1), name: '元旦'),
    (start: DateTime(2027, 2, 6), end: DateTime(2027, 2, 13), name: '春节'),
    (start: DateTime(2027, 4, 4), end: DateTime(2027, 4, 6), name: '清明'),
    (start: DateTime(2027, 5, 1), end: DateTime(2027, 5, 5), name: '劳动节'),
    (start: DateTime(2027, 6, 9), end: DateTime(2027, 6, 11), name: '端午'),
    (start: DateTime(2027, 9, 15), end: DateTime(2027, 9, 17), name: '中秋'),
    (start: DateTime(2027, 10, 1), end: DateTime(2027, 10, 7), name: '国庆'),
  ];

  /// 运行时覆盖（CDN 下发后写入；key 'yyyy-MM-dd' → 节日名）。
  static Map<String, String>? _override;

  /// 构建内置日期 → 节日名 映射。
  static final Map<String, String> _builtin = _build();

  static Map<String, String> _build() {
    final Map<String, String> map = <String, String>{};
    for (final ({DateTime start, DateTime end, String name}) r in _ranges) {
      final int days = r.end.difference(r.start).inDays;
      for (int i = 0; i <= days; i++) {
        final DateTime d = r.start.add(Duration(days: i));
        map[_key(d)] = r.name;
      }
    }
    return map;
  }

  static String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 用 CDN 下发的 JSON 覆盖（{'2026-10-01':'国庆', ...}）。
  static void overrideFromJson(Map<String, String> json) {
    _override = Map<String, String>.from(json);
  }

  /// 指定日期的节日名；非节假日返回 null。
  static String? nameOf(DateTime d) {
    final String key = _key(d);
    if (_override != null && _override!.containsKey(key)) return _override![key];
    return _builtin[key];
  }

  /// 今天是否为节假日，返回节日名或 null。
  static String? nameOfToday() => nameOf(DateTime.now());

  /// 今天的星期中文（如『星期六』）。
  static String weekdayLabel(DateTime d) {
    const List<String> labels = <String>[
      '星期一',
      '星期二',
      '星期三',
      '星期四',
      '星期五',
      '星期六',
      '星期日',
    ];
    // DateTime.weekday: 1=周一 … 7=周日。
    return labels[d.weekday - 1];
  }

  /// 今天的主标题文本：『8月30日 星期六』。
  static String todayTitle(DateTime d) =>
      '${d.month}月${d.day}日 ${weekdayLabel(d)}';
}
