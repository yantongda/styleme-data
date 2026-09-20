// [API 12+] 离线神经 ASR（sherpa-onnx 流式 Zipformer zh），零网络、无 GMS 依赖
//
// 架构对齐 Flutter 侧 lib/services/sherpa_asr_service.dart：
//   1. 加载流式识别模型（沙盒 filesDir/models/asr/：encoder.onnx / decoder.onnx /
//      joiner.onnx / tokens.txt —— 安装时已把上游 epoch 命名规范化为这四个固定名）
//   2. 麦克风采集（AudioCapturer：16kHz / 单声道 / S16LE）→ Float32 → acceptWaveform
//      → decode → 增量文本回调
//   3. 模型缺失 / 原生模块未注入 / 采集失败 → startListening 返回 false，
//      上层回退系统 CoreSpeechKit（VoiceService），行为与现状一致
//
// 依赖注入（与 SherpaTtsService 同一套路）：HAR 包名 `sherpa_onnx`，通过
// registerSherpaOnnxAsr 注入 OnlineRecognizer / OnlineRecognizerConfig 构造器，
// 避免静态 import 导致无原生库时模块加载失败、失去优雅回退。
//
// ⚠️ 字段名以**实际安装的 HAR 版本（oh-package.json5 中 pin 的 1.13.3）**声明为准：
// 本文件按 sherpa-onnx JS/OHOS 绑定的通用形状书写（transducer 位于 modelConfig 下）。
// 若本地版本字段不同，只需调整 buildAsrConfigForDir 一处，其余逻辑与路径无关。
import { Context } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { audio } from '@kit.AudioKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ModelMirrorService } from './ModelMirrorService';

const TAG: string = 'StyleMeSherpaAsr';

// ---- 本地类型参考（以真实包声明为准）----
interface OnlineTransducerModelConfig {
  encoder: string;
  decoder: string;
  joiner: string;
}

interface OnlineModelConfig {
  transducer: OnlineTransducerModelConfig;
  tokens: string;
  numThreads: number;
  provider: string;
  debug: number;
  modelType: string;
}

interface FeatureConfig {
  sampleRate: number;
  featureDim: number;
}

export interface OnlineRecognizerConfig {
  featConfig: FeatureConfig;
  modelConfig: OnlineModelConfig;
  decodingMethod: string;
  enableEndpoint: boolean;
  rule1MinTrailingSilence: number;
  rule2MinTrailingSilence: number;
  rule3MinUtteranceLength: number;
}

export interface RecognizerResult {
  text: string;
}

interface OnlineStream {
  acceptWaveform(input: { samples: Float32Array; sampleRate: number }): void;

  inputFinished(): void;
}

interface OnlineRecognizer {
  createStream(): OnlineStream;

  isReady(stream: OnlineStream): boolean;

  decode(stream: OnlineStream): void;

  getResult(stream: OnlineStream): RecognizerResult;

  free(): void;
}

// 可变配置结构（仅用于把路径/线程数写入真实 config 实例的字段）。
interface MutableTransducerConfig { encoder: string; decoder: string; joiner: string; }

interface MutableModelConfig {
  transducer: MutableTransducerConfig;
  tokens: string;
  numThreads: number;
  provider: string;
  debug: number;
}

interface MutableAsrConfig {
  featConfig: FeatureConfig;
  modelConfig: MutableModelConfig;
  decodingMethod: string;
  enableEndpoint: boolean;
}

// 纯函数：为模型目录构造配置。
// 与 Flutter 侧同口径：16kHz / 80 维 fbank 特征、greedy_search、开启端点检测
// （静音自动断句），2 线程（移动端功耗与延迟折中）。
export function buildAsrConfigForDir(dir: string): OnlineRecognizerConfig {
  return {
    featConfig: {
      sampleRate: 16000,
      featureDim: 80
    },
    modelConfig: {
      transducer: {
        encoder: dir + '/encoder.onnx',
        decoder: dir + '/decoder.onnx',
        joiner: dir + '/joiner.onnx'
      },
      tokens: dir + '/tokens.txt',
      numThreads: 2,
      provider: 'cpu',
      debug: 0,
      modelType: 'zipformer2'
    },
    decodingMethod: 'greedy_search',
    enableEndpoint: true,
    rule1MinTrailingSilence: 2.4,
    rule2MinTrailingSilence: 1.2,
    rule3MinUtteranceLength: 20.0
  };
}

// ASR 模型必需文件（安装阶段已规范化为固定名）。
const KEY_FILES: string[] = ['encoder.onnx', 'decoder.onnx', 'joiner.onnx', 'tokens.txt'];

function fileExists(path: string): boolean {
  try {
    return fileIo.accessSync(path);
  } catch (_) {
    return false;
  }
}

export class SherpaAsrService {
  private static recognizer: OnlineRecognizer | null = null;
  private static stream: OnlineStream | null = null;
  private static capturer: audio.AudioCapturer | null = null;
  private static modelDir: string | null = null;
  private static appContext: Context | null = null;
  // 原生构造器（registerSherpaOnnxAsr 注入；未注入时神经 ASR 不可用，走系统回退）。
  private static recognizerCtor: Object | null = null;
  private static configCtor: Object | null = null;
  private static resultHandler: ((text: string) => void) | null = null;
  private static endHandler: (() => void) | null = null;
  private static listening: boolean = false;

  // 应用启动时注入 AbilityContext（供解析沙盒目录）。
  static init(ctx: Context): void {
    SherpaAsrService.appContext = ctx;
  }

  // 注入 sherpa-onnx 导出的 OnlineRecognizer 与 OnlineRecognizerConfig 构造器。
  static registerSherpaOnnxAsr(recognizerCtor: Object, configCtor: Object): void {
    SherpaAsrService.recognizerCtor = recognizerCtor;
    SherpaAsrService.configCtor = configCtor;
    hilog.info(0x0000, TAG, 'sherpa-onnx ASR native ctors registered');
  }

  static get isModelLoaded(): boolean {
    return SherpaAsrService.recognizer !== null;
  }

  static get isListening(): boolean {
    return SherpaAsrService.listening;
  }

  static get currentModelDir(): string | null {
    return SherpaAsrService.modelDir;
  }

  // 模型目录是否含全部必需文件（供设置页展示「已下载」）。
  static isModelDirReady(dir: string): boolean {
    for (const f of KEY_FILES) {
      if (!fileExists(dir + '/' + f)) {
        return false;
      }
    }
    return true;
  }

  // 从 dir 加载流式识别模型；返回是否成功。
  // 未注入原生构造器 / 关键文件缺失 / 构造异常 一律返回 false（上层走系统 ASR 回退）。
  static loadModel(dir: string): boolean {
    if (SherpaAsrService.recognizerCtor === null) {
      hilog.warn(0x0000, TAG, 'sherpa_onnx not registered; ASR falls back to system');
      return false;
    }
    if (!SherpaAsrService.isModelDirReady(dir)) {
      hilog.error(0x0000, TAG, 'model dir incomplete: %{public}s', dir);
      return false;
    }
    try {
      const plain: OnlineRecognizerConfig = buildAsrConfigForDir(dir);
      let config: Object;
      if (SherpaAsrService.configCtor !== null) {
        // 用真实 config 类构造，避免原生侧读到未定义字段。
        const Cfg = SherpaAsrService.configCtor as unknown as (new () => MutableAsrConfig);
        const real: MutableAsrConfig = new Cfg();
        real.featConfig.sampleRate = plain.featConfig.sampleRate;
        real.featConfig.featureDim = plain.featConfig.featureDim;
        real.modelConfig.transducer.encoder = plain.modelConfig.transducer.encoder;
        real.modelConfig.transducer.decoder = plain.modelConfig.transducer.decoder;
        real.modelConfig.transducer.joiner = plain.modelConfig.transducer.joiner;
        real.modelConfig.tokens = plain.modelConfig.tokens;
        real.modelConfig.numThreads = plain.modelConfig.numThreads;
        real.modelConfig.provider = plain.modelConfig.provider;
        real.modelConfig.debug = plain.modelConfig.debug;
        real.decodingMethod = plain.decodingMethod;
        real.enableEndpoint = plain.enableEndpoint;
        config = real;
      } else {
        // 未注入真实配置类时退回鸭子类型纯对象（仅单元测试路径）。
        config = plain;
      }
      SherpaAsrService.unload();
      const ctor =
        SherpaAsrService.recognizerCtor as unknown as (new (config: Object) => OnlineRecognizer);
      SherpaAsrService.recognizer = new ctor(config);
      SherpaAsrService.modelDir = dir;
      hilog.info(0x0000, TAG, 'asr model loaded: %{public}s', dir);
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'loadModel failed %{public}d %{public}s', e.code, e.message);
      SherpaAsrService.unload();
      return false;
    }
  }

  // 尝试从默认目录 filesDir/models/asr/ 自动加载（应用启动时调用）。
  static async tryLoadFromDefaultDir(): Promise<boolean> {
    const ctx = SherpaAsrService.appContext;
    if (ctx === null) {
      return false;
    }
    const dir: string = ctx.filesDir + '/models/asr';
    if (!SherpaAsrService.isModelDirReady(dir)) {
      return false;
    }
    return SherpaAsrService.loadModel(dir);
  }

  // 开始流式识别：麦克风采集 → 增量解码 → onResult(text)。
  // 返回 false 表示无法启动（模型未加载 / 原生未注入 / 麦克风失败），上层应回退系统识别。
  static async startListening(
    onResult: (text: string) => void,
    onEnd: () => void
  ): Promise<boolean> {
    const recognizer = SherpaAsrService.recognizer;
    if (recognizer === null) {
      hilog.warn(0x0000, TAG, 'startListening without loaded model');
      return false;
    }
    if (SherpaAsrService.listening) {
      return true;
    }
    SherpaAsrService.resultHandler = onResult;
    SherpaAsrService.endHandler = onEnd;
    try {
      const capturer: audio.AudioCapturer = await audio.createAudioCapturer({
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: {
          source: audio.SourceType.SOURCE_TYPE_MIC,
          capturerFlags: 0
        }
      });
      SherpaAsrService.capturer = capturer;
      const stream: OnlineStream = recognizer.createStream();
      SherpaAsrService.stream = stream;

      capturer.on('readData', (buffer: ArrayBuffer) => {
        const rec = SherpaAsrService.recognizer;
        const st = SherpaAsrService.stream;
        if (rec === null || st === null) {
          return;
        }
        try {
          // S16LE → Float32（纯函数，见 ModelMirrorService.int16ToFloat32）。
          const samples: Float32Array = ModelMirrorService.int16ToFloat32(buffer);
          st.acceptWaveform({ samples: samples, sampleRate: 16000 });
          while (rec.isReady(st)) {
            rec.decode(st);
          }
          const text: string = rec.getResult(st).text;
          if (text.length > 0 && SherpaAsrService.resultHandler !== null) {
            SherpaAsrService.resultHandler(text);
          }
        } catch (err) {
          const e = err as BusinessError;
          hilog.error(0x0000, TAG, 'decode failed %{public}d %{public}s', e.code, e.message);
        }
      });

      await capturer.start();
      SherpaAsrService.listening = true;
      hilog.info(0x0000, TAG, 'asr listening started');
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'startListening failed %{public}d %{public}s', e.code, e.message);
      await SherpaAsrService.stopListening();
      return false;
    }
  }

  // 结束识别：停止采集 → 冲刷剩余音频 → 释放流 → 回调 onEnd。
  static async stopListening(): Promise<void> {
    SherpaAsrService.listening = false;
    const capturer = SherpaAsrService.capturer;
    if (capturer !== null) {
      try {
        await capturer.stop();
      } catch (err) {
        hilog.info(0x0000, TAG, 'capturer stop ignored');
      }
      try {
        capturer.release();
      } catch (err) {
        hilog.info(0x0000, TAG, 'capturer release ignored');
      }
      SherpaAsrService.capturer = null;
    }
    const rec = SherpaAsrService.recognizer;
    const st = SherpaAsrService.stream;
    if (rec !== null && st !== null) {
      try {
        st.inputFinished();
        while (rec.isReady(st)) {
          rec.decode(st);
        }
      } catch (err) {
        hilog.info(0x0000, TAG, 'final decode ignored');
      }
    }
    SherpaAsrService.stream = null;
    if (SherpaAsrService.endHandler !== null) {
      SherpaAsrService.endHandler();
    }
    SherpaAsrService.resultHandler = null;
    SherpaAsrService.endHandler = null;
  }

  static unload(): void {
    SherpaAsrService.listening = false;
    SherpaAsrService.stream = null;
    if (SherpaAsrService.recognizer !== null) {
      try {
        SherpaAsrService.recognizer.free();
      } catch (err) {
        hilog.info(0x0000, TAG, 'recognizer free ignored');
      }
    }
    SherpaAsrService.recognizer = null;
    SherpaAsrService.modelDir = null;
  }
}
