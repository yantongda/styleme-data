import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart';

import '../core/model_paths.dart';
import 'sherpa_asr_service.dart';

/// sherpa-onnx 关键词唤醒服务（**前台 KWS，零网络**）。
///
/// 用 [KeywordSpotter] 在**前台持续低功耗监听**唤醒词（如「小衣小衣」），
/// 命中后由上层切换到 [SherpaAsrService] 进行免提手语音识别。
///
/// 模型：专用 KWS 小模型 `sherpa-onnx-kws-zipformer-wenetspeech-3.3M`
/// （约 30MB，encoder/decoder/joiner.onnx + tokens.txt），其 `model_type`
/// 为**空字符串**（与 ASR 的 `zipformer` 不同，不可混用，否则 native 崩溃）。
///
/// 关键词文件格式（每行一个）：`拼音字母空格分隔 @ 中文关键词 [阈值]`，
/// 例如 `x i a o y i x i a o y i @小衣小衣`。
///
/// ⚠️ 平台限制：华为/鸿蒙系统不给普通 App 锁屏/后台常驻唤醒权限（那属于
/// 系统预装语音助手如「小艺」的专属能力），本服务只能做到 **App 在前台
/// 打开时**唤醒。锁屏/后台唤醒需系统级权限，普通应用无法实现。
class SherpaKwsService {
  SherpaKwsService._();

  static final SherpaKwsService instance = SherpaKwsService._();

  /// 默认唤醒词（App 语音角色名「小衣」）。
  static const String defaultWakeWord = '小衣小衣';

  KeywordSpotter? _spotter;
  OnlineStream? _stream;
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _recSub;
  bool _bindingsInited = false;

  /// 模型是否已加载。
  bool get isModelLoaded => _spotter != null;

  /// 是否正在监听唤醒词。
  bool get isListening => _recSub != null;

  /// 解析 KWS 唤醒模型目录（沙盒 `models/kws/`），文件齐全返回路径，否则 null。
  ///
  /// KWS 模型 onnx 文件名带 epoch 前缀（如
  /// `encoder-epoch-12-avg-2-chunk-16-left-64.onnx`），且 tar.bz2 解压后可能带
  /// 顶层文件夹（如 `sherpa-onnx-kws-zipformer-wenetspeech-3.3M-2024-01-01/`）。
  /// 这里在 `kws/` 根与直接子目录里按前缀匹配定位，返回实际含模型的目录。
  static Future<String?> modelDirectory() async {
    try {
      final Directory models = await ModelPaths.modelsDirectory();
      final Directory root = Directory(p.join(models.path, 'kws'));
      if (!await root.exists()) return null;
      final List<Directory> candidates = <Directory>[root];
      await for (final FileSystemEntity e in root.list()) {
        if (e is Directory) candidates.add(e);
      }
      for (final Directory dir in candidates) {
        if (_dirHasKwsFiles(dir)) return dir.path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// [dir] 直接子级是否含 KWS 四个关键文件（前缀匹配，忽略 epoch 后缀）。
  static bool _dirHasKwsFiles(Directory dir) {
    bool has(String prefix, String ext) => dir
        .listSync()
        .whereType<File>()
        .any((File f) =>
            p.basename(f.path).toLowerCase().startsWith(prefix) &&
            p.extension(f.path).toLowerCase() == '.$ext' &&
            f.lengthSync() > 0);
    return has('encoder', 'onnx') &&
        has('decoder', 'onnx') &&
        has('joiner', 'onnx') &&
        has('tokens', 'txt');
  }

  // -------------------- 初始化 --------------------

  /// 初始化 sherpa-onnx 原生绑定（幂等，失败不抛异常）。
  void ensureBindings() {
    if (_bindingsInited) return;
    try {
      initBindings();
      _bindingsInited = true;
      debugPrint('[KWS] sherpa-onnx 绑定已初始化');
    } catch (e, st) {
      _bindingsInited = false;
      debugPrint('[KWS] sherpa-onnx 绑定初始化失败（唤醒不可用）：$e\n$st');
    }
  }

  // -------------------- 模型加载 --------------------

  /// 从 [dir] 加载专用 KWS 模型。
  ///
  /// [dir] 需含 `encoder.onnx` / `decoder.onnx` / `joiner.onnx` / `tokens.txt`。
  /// [wakeWords] 为唤醒词列表（中文），内部转换为拼音关键词文件写入 [dir]。
  /// 返回是否加载成功（失败置 [isModelLoaded]=false，上层禁用唤醒）。
  bool loadModel(String dir, {List<String> wakeWords = const <String>[defaultWakeWord]}) {
    ensureBindings();
    if (!_bindingsInited) {
      _spotter = null;
      return false;
    }

    // ⚠️ KWS 模型的 onnx 文件名常带 epoch 前缀（如
    // encoder-epoch-12-avg-2-chunk-16-left-64.onnx），不可硬编码无前缀名。
    // 按文件名前缀扫描定位，缺一即判定不可用（残缺 onnx 喂 native 会 SIGSEGV）。
    final String? encoder = _findModelFile(dir, 'encoder');
    final String? decoder = _findModelFile(dir, 'decoder');
    final String? joiner = _findModelFile(dir, 'joiner');
    final String? tokens = _findModelFile(dir, 'tokens', ext: 'txt');
    if (encoder == null || decoder == null || joiner == null || tokens == null) {
      debugPrint('[KWS] 模型文件缺失或为空 → 唤醒不可用');
      _spotter = null;
      return false;
    }

    try {
      final String keywordsFile = _writeKeywordsFile(dir, wakeWords);
      if (keywordsFile.isEmpty) {
        _spotter = null;
        return false;
      }
      final OnlineModelConfig model = OnlineModelConfig(
        transducer: OnlineTransducerModelConfig(
          encoder: encoder,
          decoder: decoder,
          joiner: joiner,
        ),
        tokens: tokens,
        numThreads: 1,
        provider: 'cpu',
        debug: false,
        // ⚠️ KWS 专用模型 model_type 为空字符串（不同于 ASR 的 'zipformer'）。
        modelType: '',
      );
      _spotter = KeywordSpotter(KeywordSpotterConfig(
        model: model,
        keywordsFile: keywordsFile,
        keywordsThreshold: 0.5,
        keywordsScore: 1.5,
      ));
      debugPrint('[KWS] 唤醒模型加载成功：$dir（${wakeWords.join('/')}）');
      return true;
    } catch (e, st) {
      debugPrint('[KWS] 唤醒模型加载失败：$e\n$st');
      _spotter = null;
      return false;
    }
  }

  /// 在 [dir] 下按文件名前缀定位模型文件（忽略大小写），不存在/空返回 null。
  String? _findModelFile(String dir, String prefix, {String ext = 'onnx'}) {
    try {
      final Directory d = Directory(dir);
      if (!d.existsSync()) return null;
      final String want = prefix.toLowerCase();
      for (final FileSystemEntity e in d.listSync()) {
        if (e is! File) continue;
        final String name = p.basename(e.path).toLowerCase();
        if (name.startsWith(want) && name.endsWith('.$ext')) {
          if (e.lengthSync() > 0) return e.path;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 卸载模型并释放原生资源。
  void unload() {
    _stream?.free();
    _stream = null;
    _spotter?.free();
    _spotter = null;
  }

  // -------------------- 唤醒监听 --------------------

  /// 开始前台监听唤醒词（持续录音 → KWS 检测）。
  ///
  /// [onWake] 命中唤醒词时回调（回调后本服务会 reset 流继续监听，
  /// 由上层决定是否停止本服务并切换到 ASR 聆听）。
  /// 返回是否成功开始（权限拒绝 / 模型未加载 / 录音失败返回 false）。
  Future<bool> startListening({
    required void Function(String keyword) onWake,
  }) async {
    if (_spotter == null) return false;
    // 防御性清理：上一次监听若未正常 stop 会残留资源，先 cancel。
    await cancel();
    try {
      _recorder = AudioRecorder();
      final bool perm = await _recorder!.hasPermission();
      if (!perm) {
        debugPrint('[KWS] 录音失败：麦克风权限被拒');
        _recorder?.dispose();
        _recorder = null;
        return false;
      }

      _stream = _spotter!.createStream();

      final Stream<Uint8List> pcm = await _recorder!.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );

      _recSub = pcm.listen(
        (Uint8List chunk) {
          if (_stream == null || _spotter == null) return;
          final Float32List samples = SherpaAsrService.pcm16ToFloat32(chunk);
          _stream!.acceptWaveform(samples: samples, sampleRate: 16000);
          while (_spotter!.isReady(_stream!)) {
            _spotter!.decode(_stream!);
          }
          final KeywordResult result = _spotter!.getResult(_stream!);
          if (result.keyword.isNotEmpty) {
            // 命中后 reset 流，继续监听下一次（是否停由上层决定）。
            _spotter!.reset(_stream!);
            onWake(result.keyword);
          }
        },
        onError: (Object e) {
          debugPrint('[KWS] 录音流错误：$e');
        },
      );
      debugPrint('[KWS] 开始前台唤醒监听（16kHz PCM16）');
      return true;
    } catch (e, st) {
      debugPrint('[KWS] 开始唤醒监听失败：$e\n$st');
      await cancel();
      return false;
    }
  }

  /// 停止唤醒监听并释放录音资源（保留模型，可再次 start）。
  Future<void> stop() async {
    await cancel();
  }

  /// 取消监听并丢弃流。
  Future<void> cancel() async {
    await _recSub?.cancel();
    _recSub = null;
    try {
      await _recorder?.cancel();
    } catch (_) {}
    await _recorder?.dispose();
    _recorder = null;
    _stream?.free();
    _stream = null;
  }

  // -------------------- 工具 --------------------

  /// 生成拼音关键词文件（每行 `拼音字母空格分隔 @ 中文词`），返回路径。
  ///
  /// 仅覆盖内置唤醒词所需的汉字拼音；无法转换的唤醒词被跳过（返回空串
  /// 表示没有任何可用唤醒词）。写入 [dir]/keywords.txt。
  String _writeKeywordsFile(String dir, List<String> wakeWords) {
    final List<String> lines = <String>[];
    for (final String word in wakeWords) {
      final String pinyin = _toPinyin(word);
      if (pinyin.isEmpty) continue;
      lines.add('$pinyin @$word');
    }
    if (lines.isEmpty) return '';
    try {
      final File f = File(p.join(dir, 'keywords.txt'));
      f.writeAsStringSync('${lines.join('\n')}\n', flush: true);
      return f.path;
    } catch (e) {
      debugPrint('[KWS] 关键词文件写入失败：$e');
      return '';
    }
  }

  /// 汉字 → 拼音字母序列（空格分隔，如「小衣小衣」→ "x i a o y i x i a o y i"）。
  ///
  /// 仅维护唤醒词常用字的映射（KWS 模型按拼音字母建模，需逐字母展开）。
  static const Map<String, String> _pinyinMap = <String, String>{
    '小': 'xiao',
    '衣': 'yi',
    '助': 'zhu',
    '手': 'shou',
    '你': 'ni',
    '好': 'hao',
  };

  static String _toPinyin(String word) {
    final StringBuffer buf = StringBuffer();
    for (final String ch in word.split('')) {
      final String? py = _pinyinMap[ch];
      if (py == null) return ''; // 含未映射汉字 → 该词不可用
      for (final String letter in py.split('')) {
        if (buf.isNotEmpty) buf.write(' ');
        buf.write(letter);
      }
    }
    return buf.toString();
  }
}
