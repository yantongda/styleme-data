/// 下载速度与剩余时间估算（**纯逻辑、时间可注入、可单测**）。
///
/// 为什么单独抽出来：`ModelDownloadService` 每收到一个 chunk 就会回调一次进度，
/// 直接用「相邻两次回调」算速度会剧烈抖动（TCP 分片大小不均）。这里做两件事：
/// 1. **节流**：两次记账之间至少间隔 [minSampleInterval]，避免每秒上千次记账；
/// 2. **滑动窗口**：只用最近 [window] 内的采样求平均速率，反映近期真实速度。
class DownloadSpeedEstimator {
  DownloadSpeedEstimator({
    this.minSampleInterval = const Duration(milliseconds: 300),
    this.window = const Duration(seconds: 6),
  });

  /// 两次记账之间的最小间隔。
  final Duration minSampleInterval;

  /// 速度计算窗口（只取窗口内的采样）。
  final Duration window;

  final List<({DateTime at, int bytes})> _samples =
      <({DateTime at, int bytes})>[];

  int _total = 0;

  /// 已记账的采样数（测试与调试用）。
  int get sampleCount => _samples.length;

  /// 记录一次进度。[at] 可注入（测试固定时间用）；[total] 为 -1 表示未知。
  void sample(int received, int total, {DateTime? at}) {
    _total = total;
    final DateTime now = at ?? DateTime.now();
    if (_samples.isNotEmpty &&
        now.difference(_samples.last.at) < minSampleInterval) {
      return; // 节流：间隔太短不记账。
    }
    _samples.add((at: now, bytes: received));
    // 丢弃窗口外的旧样本，但至少保留 2 个（求差需要）。
    while (_samples.length > 2 &&
        now.difference(_samples.first.at) > window) {
      _samples.removeAt(0);
    }
  }

  /// 当前速度（字节 / 秒）。样本不足或时间差为 0 时返回 0。
  double get speedBps {
    if (_samples.length < 2) return 0;
    final ({DateTime at, int bytes}) first = _samples.first;
    final ({DateTime at, int bytes}) last = _samples.last;
    final int ms = last.at.difference(first.at).inMilliseconds;
    if (ms <= 0) return 0;
    final int bytes = last.bytes - first.bytes;
    if (bytes <= 0) return 0;
    return bytes * 1000 / ms;
  }

  /// 剩余秒数；速度未知 / 总量未知 / 已完成时返回 0（UI 显示占位符）。
  int get etaSeconds {
    final double speed = speedBps;
    if (speed <= 0 || _total <= 0 || _samples.isEmpty) return 0;
    final int remain = _total - _samples.last.bytes;
    if (remain <= 0) return 0;
    return (remain / speed).ceil();
  }

  /// 清空（重新开始下载时调用，避免旧速度残留）。
  void reset() {
    _samples.clear();
    _total = 0;
  }
}

/// 速度文案（`B/s` → `KB/s` → `MB/s`）；速度未知返回空串。
String formatSpeed(double bytesPerSecond) {
  if (bytesPerSecond <= 0) return '';
  if (bytesPerSecond < 1024) {
    return '${bytesPerSecond.toStringAsFixed(0)} B/s';
  }
  if (bytesPerSecond < 1024 * 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
}

/// 剩余时间文案；未知返回空串。
///
/// - < 60 秒：`剩余 45 秒`
/// - < 1 小时：`剩余 3 分 20 秒`（整分时省略秒）
/// - 其余：`剩余 1 小时 5 分`
String formatEta(int seconds) {
  if (seconds <= 0) return '';
  if (seconds < 60) return '剩余 $seconds 秒';
  if (seconds < 3600) {
    final int m = seconds ~/ 60;
    final int s = seconds % 60;
    return s == 0 ? '剩余 $m 分' : '剩余 $m 分 $s 秒';
  }
  final int h = seconds ~/ 3600;
  final int m = (seconds % 3600) ~/ 60;
  return '剩余 $h 小时 $m 分';
}

/// 字节数文案（`B` → `KB` → `MB` → `GB`），用于「已下载 / 总量」展示。
///
/// 注意区分量级：早前实现把小字节数直接按 MB 取整，会显示成 `0MB`
/// （例如刚建立连接时），对用户是误导。
String formatBytes(int bytes) {
  if (bytes <= 0) return '0B';
  if (bytes < 1024) return '${bytes}B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)}KB';
  const int mb = 1024 * 1024;
  if (bytes < 1024 * mb) return '${(bytes / mb).toStringAsFixed(0)}MB';
  return '${(bytes / (1024 * mb)).toStringAsFixed(1)}GB';
}
