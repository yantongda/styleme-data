import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import '../core/device_utils.dart';
import '../core/model_type.dart';

/// 模型分组（用于「模型管理」页分组展示与一键下载推荐）。
///
/// - [primary]：主模型（核心大模型，如 LLM）；
/// - [auxiliary]：辅助视觉/声纹模型（图像识别 / 分割 / 声纹 / 扩散）；
/// - [voice]：语音模型（离线 ASR / 自然 TTS，当前系统原生）。
enum ModelGroup {
  /// 主模型（核心）。
  primary,

  /// 辅助模型（视觉 / 声纹 / 扩散）。
  auxiliary,

  /// 语音模型（ASR / TTS）。
  voice;

  /// 中文分组名（UI 标题）。
  String get label {
    switch (this) {
      case ModelGroup.primary:
        return '主模型';
      case ModelGroup.auxiliary:
        return '辅助模型';
      case ModelGroup.voice:
        return '语音模型';
    }
  }

  /// 分组排序权重（决定展示顺序）。
  int get order {
    switch (this) {
      case ModelGroup.primary:
        return 0;
      case ModelGroup.auxiliary:
        return 1;
      case ModelGroup.voice:
        return 2;
    }
  }
}

/// 模型优先级（驱动「一键下载推荐」的默认勾选集）。
///
/// - 1=必需（无则核心功能不可用）；
/// - 2=推荐（默认勾选下载）；
/// - 3=可选（按需下载）；
/// - 4=进阶（高配专属，默认不勾选）。
class ModelPriority {
  static const int required = 1;
  static const int recommended = 2;
  static const int optional = 3;
  static const int advanced = 4;

  /// 是否为「推荐」级别（一键下载默认包含）。
  static bool isRecommended(int priority) => priority <= recommended;
}

/// 单个可下载模型信息（来自 manifest.json 或内置清单）。
///
/// 覆盖「App 内大模型下载」所需的全部元数据：分类（type）、优先级（priority）、
/// 三档轻量 LLM（0.5B / 1.5B / 3B，均 Q4_K_M 量化）以及视觉 / 语音辅助模型。
/// 仅描述「是什么」，下载与校验逻辑在 [ModelDownloadService]。
class ModelInfo {
  final ModelType type;
  final String id;
  final String name;
  final String description;
  final int sizeMb;

  /// 仅文件名（不含路径）；下载落到沙盒 `models/` 目录。
  final String fileName;

  /// 多个下载镜像 URL，依次尝试（主 CDN 失败自动切换备份）。
  final List<String> downloadUrls;

  /// 校验用 MD5（可选；为空跳过校验）。
  final String md5;

  /// 是否为推荐模型（UI 置顶 / 首次引导默认下载）。
  ///
  /// 由 [priority] 推导：priority ≤ 2（必需 / 推荐）即视为推荐。
  final bool recommended;

  /// 优先级（1=必需 / 2=推荐 / 3=可选 / 4=进阶）。
  final int priority;

  /// 最低内存要求（GB）；低于此值的设备不展示 / 不推荐该模型。
  final double minRamGb;

  /// 是否为应用内置模型（随 App 分发，无需下载；首次启动自动拷贝到沙盒）。
  ///
  /// 内置模型不展示下载按钮，标记「已内置」；若内置资源未打包（待正式版附带），
  /// UI 给出占位提示。
  final bool builtin;

  /// 量化规格（如 Q4_K_M），用于详情展示。
  final String? quantization;

  /// 上下文长度（以 K 为单位，如 4096 写作 4096），用于详情展示。
  final int? contextLengthK;

  /// 适用场景说明（如「录入自动识别品类/颜色」），用于详情展示。
  final String? useCase;

  /// 归档类型（模型文件打包格式）。默认 'none'（单文件）；
  /// 'tar.bz2' 表示下载后需解压到 `models/<type>/` 目录（ASR 多文件模型）。
  final String archiveType;

  /// 分片下载地址（按顺序拼接为同一个文件）。为空表示单文件下载。
  ///
  /// 为什么需要分片：部分镜像（如 Gitee 发行版附件）单文件上限 100MB，且其
  /// CDN 实测**不支持 Range**（带 Range 仍返回 200 全量），因此把大模型拆成
  /// 多个 ≤30MB 分片：既绕开单文件上限，又把重试粒度降到单片。
  final List<String> downloadParts;

  /// 各分片字节数（与 [downloadParts] 等长；未知项为 null）。
  /// 用于「已完成分片跳过」与总进度计算，避免重复下载。
  final List<int?> partSizes;

  /// 完整文件字节数（实测值；0 表示未知）。用于进度总长与校验提示。
  final int sizeBytes;

  const ModelInfo({
    required this.type,
    required this.id,
    required this.name,
    required this.description,
    required this.sizeMb,
    required this.fileName,
    required this.downloadUrls,
    this.md5 = '',
    this.recommended = false,
    this.priority = ModelPriority.recommended,
    required this.minRamGb,
    this.builtin = false,
    this.quantization,
    this.contextLengthK,
    this.useCase,
    this.archiveType = 'none',
    this.downloadParts = const <String>[],
    this.partSizes = const <int?>[],
    this.sizeBytes = 0,
  });

  /// 从 JSON 解析（manifest.json 的单条记录）。
  ///
  /// **字段别名兼容**（重要）：清单资源使用简写 `type` / `quant` / `context_length`，
  /// 早期内置清单使用 `model_type` / `quantization` / `context_length_k`。
  /// 两种写法都必须能解析 —— 否则简写字段会被**静默忽略**（量化规格与上下文
  /// 长度全部丢失，且不报错）。
  ///
  /// 兼容字段：downloadUrls 既可为数组也可为单个字符串；model_type 缺省为 llm；
  /// priority 缺省由 recommended 推导（推荐=2，否则=3）。
  factory ModelInfo.fromJson(Map<String, dynamic> json) {
    final dynamic urls = json['download_urls'] ?? json['download_url'];
    final List<String> u = <String>[];
    if (urls is List) {
      for (final dynamic x in urls) {
        final String s = x.toString();
        if (s.isNotEmpty) u.add(s);
      }
    } else if (urls is String && urls.isNotEmpty) {
      u.add(urls);
    }
    // 分片清单：字符串数组，或 [{url: ...}] 对象数组（两种写法都兼容）。
    final dynamic rawParts = json['download_parts'];
    final List<String> parts = <String>[];
    if (rawParts is List) {
      for (final dynamic x in rawParts) {
        if (x is String && x.isNotEmpty) {
          parts.add(x);
        } else if (x is Map && x['url'] is String) {
          parts.add(x['url'] as String);
        }
      }
    }
    final dynamic rawSizes = json['part_sizes'];
    final List<int?> sizes = <int?>[];
    if (rawSizes is List) {
      for (final dynamic x in rawSizes) {
        sizes.add((x as num?)?.toInt());
      }
    }
    final String typeName = (json['model_type'] as String? ??
            json['type'] as String? ??
            'llm')
        .toLowerCase();
    final ModelType type = ModelType.values.firstWhere(
      (ModelType t) => t.name == typeName,
      orElse: () => ModelType.llm,
    );
    final int? rawPriority = (json['priority'] as num?)?.toInt();
    final bool? rawRecommended = json['recommended'] as bool?;
    final int priority = rawPriority ??
        (rawRecommended == true
            ? ModelPriority.recommended
            : ModelPriority.optional);
    return ModelInfo(
      type: type,
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      sizeMb: (json['size_mb'] as num?)?.toInt() ?? 0,
      fileName: (json['file_name'] as String?) ?? '',
      downloadUrls: u,
      md5: (json['md5'] as String?) ?? '',
      recommended: rawRecommended ?? ModelPriority.isRecommended(priority),
      priority: priority,
      minRamGb: (json['min_ram_gb'] as num?)?.toDouble() ?? 0.0,
      builtin: (json['builtin'] as bool?) ?? false,
      quantization: (json['quantization'] ?? json['quant']) as String?,
      contextLengthK:
          ((json['context_length_k'] ?? json['context_length']) as num?)
              ?.toInt(),
      useCase: json['use_case'] as String?,
      archiveType: (json['archive_type'] as String?) ?? 'none',
      downloadParts: parts,
      partSizes: sizes,
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
    );
  }

  /// 序列化（用于缓存 / 调试）。
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'description': description,
        'size_mb': sizeMb,
        'file_name': fileName,
        'download_urls': downloadUrls,
        'md5': md5,
        'recommended': recommended,
        'priority': priority,
        'min_ram_gb': minRamGb,
        'builtin': builtin,
        if (quantization != null) 'quantization': quantization,
        if (contextLengthK != null) 'context_length_k': contextLengthK,
        if (useCase != null) 'use_case': useCase,
        if (archiveType != 'none') 'archive_type': archiveType,
        if (downloadParts.isNotEmpty) 'download_parts': downloadParts,
        if (partSizes.isNotEmpty) 'part_sizes': partSizes,
        if (sizeBytes > 0) 'size_bytes': sizeBytes,
        'model_type': type.name,
      };

  /// 是否满足当前设备内存要求。
  bool isSuitableForDevice(double ramGb) => ramGb >= minRamGb;

  /// 是否系统原生能力（无独立模型文件，无需下载）：当前为 asr / tts。
  bool get isSystemNative =>
      fileName.isEmpty && (type == ModelType.asr || type == ModelType.tts);

  /// 是否应用内置模型（随 App 分发，无需下载）。
  bool get isBuiltin => builtin;

  /// 是否走分片下载（分片清单非空）。
  bool get hasParts => downloadParts.isNotEmpty;

  /// 预计下载时间（文本）。内置 / 系统原生 / 无大小按「无需下载」处理。
  ///
  /// 假设移动网络典型速率 ~12 MB/s，给出粗略估算，仅供 UI 参考。
  String get estimatedDownloadText {
    if (isSystemNative || builtin || sizeMb <= 0) return '无需下载';
    final double minutes = sizeMb / 720; // 720 MB/min ≈ 12 MB/s。
    if (minutes < 1) return '约 1 分钟';
    return '约 ${minutes.ceil()} 分钟';
  }

  /// 所属分组（用于 UI 分组展示）。
  ModelGroup get group => ModelGroupUtils.groupFor(type);
}

/// 模型类型 → 分组的工具（静态方法集合）。
class ModelGroupUtils {
  /// 类型 → 分组。
  static ModelGroup groupFor(ModelType type) {
    switch (type) {
      case ModelType.llm:
        return ModelGroup.primary;
      case ModelType.imageRecognition:
      case ModelType.segmentation:
      case ModelType.voiceprint:
      case ModelType.diffusion:
        return ModelGroup.auxiliary;
      case ModelType.asr:
      case ModelType.tts:
      case ModelType.kws:
        return ModelGroup.voice;
    }
  }

  /// 将模型列表按分组聚合（组内保持传入顺序），返回按分组排序的映射。
  static Map<ModelGroup, List<ModelInfo>> groupModels(List<ModelInfo> all) {
    final Map<ModelGroup, List<ModelInfo>> map =
        <ModelGroup, List<ModelInfo>>{};
    for (final ModelGroup g in ModelGroup.values) {
      map[g] = <ModelInfo>[];
    }
    for (final ModelInfo m in all) {
      map[m.group]!.add(m);
    }
    return map;
  }
}

/// 模型清单服务：**资源清单优先**，可选从 CDN 后台刷新覆盖。
///
/// 加载顺序（保证 UI 任何时候都立刻有内容可显示）：
/// 1. **`assets/models/manifest.json`**（随包分发，含真实下载 URL）—— 首选；
/// 2. 远程 manifest（[endpoints]，**默认空 → 不发起请求**）—— 成功后覆盖缓存；
/// 3. [kDefaultModelManifest]（纯元数据、URL 为空）—— 连资源都读不到时的兜底。
///
/// 隐私约定（与项目零网络红线一致）：
/// - 仅 GET，**不携带任何用户信息、不上传用户数据**；
/// - 清单端点默认占位，未配置不发起任何请求；
/// - 仅当调用方显式传入 `refreshFromRemote: true` 才尝试远程覆盖，且**失败静默**，
///   不会影响已加载的内置清单。
class ModelManifestService {
  ModelManifestService._();

  static final ModelManifestService instance = ModelManifestService._();

  /// 内置资源清单路径（真实下载 URL 都在这里，lib/ 源码保持零 URL 字面量）。
  static const String assetPath = 'assets/models/manifest.json';

  /// 下载端点（多镜像，依次尝试）。**默认为空占位 → 不发起任何请求**。
  List<String> endpoints = kModelManifestUrls;

  /// 内存缓存：最近一次成功加载的清单（含内置回退）。
  List<ModelInfo>? _cache;

  /// 是否正在后台刷新（防重复触发；UI 可显示「检查更新中」）。
  bool refreshing = false;

  /// 是否使用了内置资源清单（远程未覆盖；UI 可据此提示）。
  bool usingBuiltIn = false;

  /// 资源清单声明的版本号（`assets/models/manifest.json` 的 `version`）；无则空串。
  String assetVersion = '';

  /// 拉取模型清单（**资源优先**；[refreshFromRemote] 时后台尝试远程覆盖）。
  ///
  /// [force] 为 true 时忽略缓存重新读取资源清单。
  Future<List<ModelInfo>> fetchManifest({
    bool force = false,
    bool refreshFromRemote = false,
  }) async {
    if (!force && _cache != null) {
      if (refreshFromRemote) _refreshInBackground();
      return _cache!;
    }

    final List<ModelInfo> assets = await _tryLoadAssets();
    if (assets.isNotEmpty) {
      _cache = assets;
      usingBuiltIn = true;
      if (refreshFromRemote) _refreshInBackground();
      return assets;
    }

    // 资源不可用（例如裁剪掉 assets 的构建）：退而尝试远程，最后用纯元数据兜底。
    final List<ModelInfo> remote = await _tryFetchRemote();
    if (remote.isNotEmpty) {
      _cache = remote;
      usingBuiltIn = false;
      return remote;
    }

    _cache = kDefaultModelManifest;
    usingBuiltIn = true;
    return kDefaultModelManifest;
  }

  /// 后台尝试用远程清单覆盖缓存（**不阻塞调用方**，失败静默）。
  void _refreshInBackground() {
    if (endpoints.isEmpty || refreshing) return;
    refreshing = true;
    unawaited(
      () async {
        try {
          final List<ModelInfo> remote = await _tryFetchRemote();
          if (remote.isNotEmpty) {
            _cache = remote;
            usingBuiltIn = false;
          }
        } finally {
          refreshing = false;
        }
      }(),
    );
  }

  /// 从 assets 内置 manifest 加载模型清单（含真实下载 URL；零网络红线合规：
  /// URL 在资源文件而非 lib/ 源码，且仍为 GET-only、用户显式触发下载）。
  Future<List<ModelInfo>> _tryLoadAssets() async {
    try {
      final String json = await rootBundle.loadString(assetPath);
      final dynamic decoded = jsonDecode(json);
      final List<dynamic> list = decoded is Map
          ? (decoded['models'] as List? ?? <dynamic>[])
          : (decoded is List ? decoded : <dynamic>[]);
      if (decoded is Map) {
        assetVersion = (decoded['version'] as String?) ?? '';
      }
      return <ModelInfo>[
        for (final dynamic item in list)
          if (item is Map<String, dynamic>) ModelInfo.fromJson(item),
      ];
    } catch (_) {
      return const <ModelInfo>[];
    }
  }

  /// 尝试远程拉取（不抛异常，失败返回空）。
  Future<List<ModelInfo>> _tryFetchRemote() async {
    if (endpoints.isEmpty) return const <ModelInfo>[];
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    for (final String raw in endpoints) {
      final Uri? uri = Uri.tryParse(raw);
      if (uri == null) continue;
      try {
        final HttpClientRequest request = await client.getUrl(uri);
        final HttpClientResponse response =
            await request.close().timeout(const Duration(seconds: 30));
        if (response.statusCode < 200 || response.statusCode >= 300) continue;
        final String body = await _readAllAsString(response);
        final dynamic decoded = jsonDecode(body);
        final List<dynamic> list = decoded is Map
            ? (decoded['models'] as List? ?? <dynamic>[])
            : (decoded is List ? decoded : <dynamic>[]);
        final List<ModelInfo> infos = <ModelInfo>[
          for (final dynamic item in list)
            if (item is Map<String, dynamic>) ModelInfo.fromJson(item),
        ];
        if (infos.isNotEmpty) return infos;
      } catch (_) {
        // 该镜像失败：尝试下一个。
      }
    }
    client.close(force: true);
    return const <ModelInfo>[];
  }

  /// 按设备内存过滤：剔除内存不足模型，推荐模型置顶。
  ///
  /// [ramGb] 来自 [DeviceUtils.getRamGb]；未配置（<=0）时展示全部（谨慎）。
  /// 系统原生（asr/tts）永远保留（无需下载）。
  List<ModelInfo> filterByDevice(List<ModelInfo> all, double ramGb) {
    final List<ModelInfo> suitable = all
        .where((ModelInfo m) => m.isSystemNative || m.isSuitableForDevice(ramGb))
        .toList();
    suitable.sort((ModelInfo a, ModelInfo b) {
      if (a.recommended != b.recommended) {
        return a.recommended ? -1 : 1;
      }
      return a.group.order.compareTo(b.group.order) == 0
          ? a.sizeMb.compareTo(b.sizeMb)
          : a.group.order.compareTo(b.group.order);
    });
    return suitable;
  }

  /// 一键下载推荐集：priority ≤ 2（必需 / 推荐）且内存达标、非系统原生、未下载的模型。
  ///
  /// [ramGb] 来自设备；返回应被默认勾选下载的模型列表（UI「一键下载推荐」直接使用）。
  List<ModelInfo> recommendedModelsForDevice(
    List<ModelInfo> all,
    double ramGb,
  ) {
    return all
        .where((ModelInfo m) =>
            !m.isSystemNative &&
            ModelPriority.isRecommended(m.priority) &&
            m.isSuitableForDevice(ramGb))
        .toList();
  }

  /// 从已过滤列表中挑推荐模型（无则取首个）。
  ModelInfo? pickRecommended(List<ModelInfo> list) {
    if (list.isEmpty) return null;
    return list.firstWhere(
      (ModelInfo m) => m.recommended,
      orElse: () => list.first,
    );
  }

  /// 读取响应体文本（兼容 byte stream 收集）。
  Future<String> _readAllAsString(HttpClientResponse response) async {
    final List<int> bytes = await response.fold<List<int>>(
      <int>[],
      (List<int> acc, List<int> chunk) => acc..addAll(chunk),
    );
    return String.fromCharCodes(bytes);
  }
}

/// 内置离线清单（远程清单缺失时的回退）。
///
/// 描述全部 6 类预置模型：LLM、图像识别、衣物分割、声纹、离线 ASR、自然 TTS。
/// 系统原生（asr/tts）fileName 为空，标记无需下载；其余 fileName 为预置模型名，
/// 端点待发布前配置（[downloadUrls] 占位为空时不发起请求，符合零网络红线）。
const List<ModelInfo> kDefaultModelManifest = <ModelInfo>[
  ModelInfo(
    type: ModelType.llm,
    id: 'llm',
    name: '本地大模型 Qwen2.5-1.5B',
    description: '核心推理引擎：搭配推荐、穿搭解析、语音对话。Q4_K_M 量化，端侧运行。',
    sizeMb: 1100,
    fileName: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    downloadUrls: <String>[],
    md5: '',
    priority: ModelPriority.required,
    minRamGb: 0,
    quantization: 'Q4_K_M',
    contextLengthK: 4096,
    useCase: '穿搭推荐、衣物解析、语音对话推理',
  ),
  ModelInfo(
    type: ModelType.imageRecognition,
    id: 'image_recognition',
    name: '图像识别（衣物分类 / 颜色 / 图案）',
    description: '录入衣物时自动识别品类、主色与图案，辅助自动填充。MobileNetV3 架构。',
    sizeMb: 18,
    fileName: 'mobilenetv3_clothing.tflite',
    downloadUrls: <String>[],
    md5: '',
    priority: ModelPriority.recommended,
    minRamGb: 0,
    builtin: true,
    quantization: 'INT8',
    useCase: '录入自动识别品类、主色与图案',
  ),
  ModelInfo(
    type: ModelType.segmentation,
    id: 'segmentation',
    name: '衣物分割（自动抠图 / 换背景）',
    description: '上传衣物图自动抠出前景、替换浅灰背景，便于衣橱统一展示。DeepLabV3 架构。',
    sizeMb: 26,
    fileName: 'deeplabv3_clothing.tflite',
    downloadUrls: <String>[],
    md5: '',
    priority: ModelPriority.optional,
    minRamGb: 0,
    builtin: true,
    quantization: 'INT8',
    useCase: '衣物图自动抠图、换浅灰背景',
  ),
  ModelInfo(
    type: ModelType.voiceprint,
    id: 'voiceprint',
    name: '声纹识别（语音锁定）',
    description: '录入声纹后，仅本人可通过语音操控；非本人指令自动拒绝执行。ECAPA-TDNN 架构。',
    sizeMb: 9,
    fileName: 'ecapa_tdnn.onnx',
    downloadUrls: <String>[],
    md5: '',
    priority: ModelPriority.optional,
    minRamGb: 3,
    builtin: true,
    useCase: '声纹录入与语音指令身份校验',
  ),
  ModelInfo(
    type: ModelType.asr,
    id: 'asr',
    name: '离线语音识别（sherpa-onnx）',
    description: '端侧中文流式语音转文字（Zipformer 14M），华为鸿蒙可用，零网络。',
    sizeMb: 71,
    fileName: 'sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23.tar.bz2',
    downloadUrls: <String>[],
    md5: '',
    priority: ModelPriority.recommended,
    minRamGb: 0,
    quantization: 'INT8',
    useCase: '离线中文语音识别（流式，按住说话）',
    archiveType: 'tar.bz2',
  ),
  ModelInfo(
    type: ModelType.tts,
    id: 'tts',
    name: '自然语音合成（TTS·离线神经）',
    description: '端侧中文神经语音合成（VITS / MeloTTS，sherpa-onnx），华为鸿蒙可用，'
        '零网络。模型未下载时自动回退系统原生合成。',
    sizeMb: 45,
    fileName: 'sherpa-onnx-vits-zh-ll.tar.bz2',
    downloadUrls: <String>[],
    md5: '',
    priority: ModelPriority.recommended,
    minRamGb: 0,
    quantization: 'INT8',
    useCase: '离线中文自然语音播报',
    archiveType: 'tar.bz2',
  ),
];

/// 模型清单默认端点（多镜像）。
///
/// ⚠️ 占位地址，发布前需替换为实际托管的 manifest.json（公开 CDN，仅 GET，
/// 不含用户数据）。全部为空时不会发起任何网络请求，符合零网络红线。
const List<String> kModelManifestUrls = <String>[
  // 'https://cdn.workbuddy.cn/models/manifest.json',
  // 'https://mirror.example.com/styleme/models/manifest.json',
];
