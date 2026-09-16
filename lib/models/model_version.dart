/// 模型版本记录（本地数据库 model_versions 表）。
///
/// 记录「当前使用的模型版本」，供设置页展示与模型更新回滚参考：
/// - 初始（首次启动 / 预置）：`Qwen2.5-1.5B（预置版）`，来源 preset；
/// - 下载更新：来源 download，含 MD5 校验值与加载参数快照；
/// - 自训练替换：来源 custom。
class ModelVersion {
  final String modelType; // 与 ModelType.name 一致（如 'llm'）
  final String versionLabel; // 如「预置版」「v1」「v2」
  final String displayName; // 如「Qwen2.5-1.5B」
  final String fileName; // 如 qwen2.5-1.5b-instruct-q4_k_m.gguf
  final String filePath; // 沙盒 models/ 下完整路径
  final String md5; // 校验值（下载更新后写入；预置可为空）
  final String source; // preset / download / custom
  final String paramsJson; // 加载参数快照（如 n_ctx、temperature）
  final String updatedAt; // ISO8601
  final int isActive; // 1=当前生效，0=历史（回滚后保留）

  const ModelVersion({
    required this.modelType,
    required this.versionLabel,
    required this.displayName,
    required this.fileName,
    required this.filePath,
    this.md5 = '',
    this.source = 'preset',
    this.paramsJson = '',
    required this.updatedAt,
    this.isActive = 1,
  });

  /// 设置页展示文本：`当前模型：Qwen2.5-1.5B（预置版）`。
  String get displayText =>
      '$displayName（$versionLabel）';

  ModelVersion copyWith({
    String? versionLabel,
    String? displayName,
    String? fileName,
    String? filePath,
    String? md5,
    String? source,
    String? paramsJson,
    String? updatedAt,
    int? isActive,
  }) {
    return ModelVersion(
      modelType: modelType,
      versionLabel: versionLabel ?? this.versionLabel,
      displayName: displayName ?? this.displayName,
      fileName: fileName ?? this.fileName,
      filePath: filePath ?? this.filePath,
      md5: md5 ?? this.md5,
      source: source ?? this.source,
      paramsJson: paramsJson ?? this.paramsJson,
      updatedAt: updatedAt ?? this.updatedAt,
      isActive: isActive ?? this.isActive,
    );
  }

  factory ModelVersion.fromMap(Map<String, Object?> map) {
    return ModelVersion(
      modelType: (map['model_type'] as String?) ?? '',
      versionLabel: (map['version_label'] as String?) ?? '',
      displayName: (map['display_name'] as String?) ?? '',
      fileName: (map['file_name'] as String?) ?? '',
      filePath: (map['file_path'] as String?) ?? '',
      md5: (map['md5'] as String?) ?? '',
      source: (map['source'] as String?) ?? 'preset',
      paramsJson: (map['params_json'] as String?) ?? '',
      updatedAt: (map['updated_at'] as String?) ?? '',
      isActive: (map['is_active'] as int?) ?? 1,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'model_type': modelType,
      'version_label': versionLabel,
      'display_name': displayName,
      'file_name': fileName,
      'file_path': filePath,
      'md5': md5,
      'source': source,
      'params_json': paramsJson,
      'updated_at': updatedAt,
      'is_active': isActive,
    };
  }
}
