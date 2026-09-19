/// 下载失败原因分类（**纯逻辑、零网络、可单测**）。
///
/// 把 [ModelDownloadService] 抛出的自然语言错误文案归类为用户能理解的原因，
/// 供 UI 展示「网络问题 / 存储不足 / 源不可用 / 校验失败 / 已取消」，并给出
/// 是否值得重试的提示。
///
/// 分类是**启发式关键词匹配**（错误信息来自 `HttpClient` 异常、系统 errno、
/// 业务文案），不依赖任何平台能力，因此可在单测中确定性验证。
enum DownloadFailureKind {
  /// 网络连接异常（超时、断连、DNS、连接被重置）。
  network,

  /// 存储空间不足（ENOSPC / No space）。
  storage,

  /// 下载源不可用（镜像/URL 404/403/500、全部镜像失败）。
  sourceUnavailable,

  /// 文件校验失败（MD5 不匹配，可能下载不完整）。
  checksum,

  /// 用户取消。
  cancelled,

  /// 用户暂停（**保留已下载分片**，可继续）。
  paused,

  /// 未知（兜底）。
  unknown,
}

/// 一条归类后的失败信息。
class DownloadFailure {
  const DownloadFailure({
    required this.kind,
    required this.reason,
    required this.canRetry,
  });

  /// 失败类别。
  final DownloadFailureKind kind;

  /// 面向用户的简短原因（中文）。
  final String reason;

  /// 是否建议重试（当前所有类别都可重试，仅作语义占位，便于未来细分）。
  final bool canRetry;
}

/// 将原始错误文案归类为 [DownloadFailure]。
///
/// 优先级：取消 > 校验 > 存储 > 源不可用 > 网络 > 未知。
/// 任一分支都返回可重试的结论，因为网络/存储/源问题在用户操作（切网络、清
/// 空间、换时间）后通常能恢复；是否真的再次发起由调用方决定。
DownloadFailure classifyDownloadFailure(String? error) {
  if (error == null || error.isEmpty) {
    return const DownloadFailure(
      kind: DownloadFailureKind.unknown,
      reason: '下载失败，请稍后重试',
      canRetry: true,
    );
  }
  final String e = error.toLowerCase();

  // 暂停优先于取消：暂停同样中断，但语义是「可继续」而非终止。
  if (error.contains('暂停') || e.contains('pause')) {
    return const DownloadFailure(
      kind: DownloadFailureKind.paused,
      reason: '已暂停，可继续下载',
      canRetry: true,
    );
  }

  if (error.contains('取消') || e.contains('cancel')) {
    return const DownloadFailure(
      kind: DownloadFailureKind.cancelled,
      reason: '已取消下载',
      canRetry: true,
    );
  }

  if (e.contains('md5') || e.contains('校验')) {
    return const DownloadFailure(
      kind: DownloadFailureKind.checksum,
      reason: '文件校验失败（可能不完整），可重试',
      canRetry: true,
    );
  }

  if (e.contains('空间') ||
      e.contains('存储') ||
      e.contains('nospace') ||
      e.contains('enospc') ||
      e.contains('filesystemexception') ||
      e.contains('disk')) {
    return const DownloadFailure(
      kind: DownloadFailureKind.storage,
      reason: '存储空间不足，请清理后重试',
      canRetry: true,
    );
  }

  if (e.contains('源') ||
      e.contains('镜像') ||
      e.contains('所有镜像') ||
      e.contains('404') ||
      e.contains('403') ||
      e.contains('500') ||
      e.contains('url') ||
      e.contains('http') ||
      e.contains('not found')) {
    return const DownloadFailure(
      kind: DownloadFailureKind.sourceUnavailable,
      reason: '下载源暂不可用，可切换网络或稍后重试',
      canRetry: true,
    );
  }

  if (e.contains('网络') ||
      e.contains('连接') ||
      e.contains('timeout') ||
      e.contains('timed out') ||
      e.contains('time out') ||
      e.contains('socket') ||
      e.contains('connection') ||
      e.contains('reset') ||
      e.contains('host') ||
      e.contains('dns')) {
    return const DownloadFailure(
      kind: DownloadFailureKind.network,
      reason: '网络连接异常，请检查网络后重试',
      canRetry: true,
    );
  }

  return const DownloadFailure(
    kind: DownloadFailureKind.unknown,
    reason: '下载失败，请稍后重试',
    canRetry: true,
  );
}
