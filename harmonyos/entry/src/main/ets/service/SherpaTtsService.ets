// [API 12+] 离线神经 TTS 合成层（sherpa-onnx，零网络、无 GMS 依赖）
//
// 架构对齐 Flutter 侧 lib/services/sherpa_tts_service.dart：
//   1. 加载 VITS / MeloTTS 等中文音色模型（应用沙盒 filesDir/models/tts/）
//   2. 合成 Float32 PCM -> 写 16-bit WAV 临时文件
//   3. 经 TtsAudioPlayer（AVPlayer）本地播放
//   4. 模型缺失 / 加载失败 / 播放异常 -> 自动回退系统 CoreSpeechKit 播报（VoiceService）
//
// 依赖注入：真实 sherpa-onnx OHOS 包名为 `sherpa_onnx`（HAR，底层 libsherpa_onnx.so）。
// 通过 registerSherpaOnnx 注入 OfflineTts 与 OfflineTtsConfig 两个构造器，
// 避免静态 import 导致模块在无原生库时无法加载（从而失去优雅回退能力）。
// 接入步骤：将 `sherpa_onnx` 加入 entry/oh-package.json5 依赖后，在 EntryAbility
// 动态 import('sherpa_onnx') 并调用 SherpaTtsService.registerSherpaOnnx(OfflineTts, OfflineTtsConfig)。
import { Context } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { TtsAudioPlayer } from './TtsAudioPlayer';
import { VoiceService } from './VoiceService';

const TAG: string = 'StyleMeSherpaTts';

// ---- 本地类型参考（以真实包声明为准）----
interface OfflineTtsVitsModelConfig {
  model: string;
  tokens: string;
  lexicon: string;
  dataDir: string;
}
interface OfflineTtsModelConfig {
  vits: OfflineTtsVitsModelConfig;
}
interface OfflineTtsConfig {
  model: OfflineTtsModelConfig;
  ruleFsts?: string;
}
interface GeneratedAudio {
  samples: Float32Array;
  sampleRate: number;
}
// 神经 TTS 引擎抽象（由注入的原生构造器创建）。对齐 sherpa_onnx 的 OfflineTts：
// generateAsync(input) 异步合成，返回 { samples: Float32Array, sampleRate }。
interface OfflineTts {
  generateAsync(input: { text: string; sid: number; speed: number }): Promise<GeneratedAudio>;
  free(): void;
}

// 可变配置结构（仅用于在运行时把路径写入真实 OfflineTtsConfig 实例的字段）。
interface MutableVitsModelConfig { model: string; tokens: string; lexicon: string; dataDir: string; }
interface MutableModelConfig { vits: MutableVitsModelConfig; numThreads: number; }
interface MutableTtsConfig { model: MutableModelConfig; }

export class SherpaTtsService {
  private static tts: OfflineTts | null = null;
  private static modelDir: string | null = null;
  private static appContext: Context | null = null;
  // 原生构造器（由 registerSherpaOnnx 注入；未注入时神经 TTS 不可用，走系统回退）。
  private static ttsCtor: Object | null = null;
  // OfflineTtsConfig 构造器（可选注入；未注入时 loadModel 退回鸭子类型纯对象）。
  private static configCtor: Object | null = null;

  // 说话人 id（多音色模型用；中文 VITS / MeloTTS 多为单说话人，默认 0）
  private static sid: number = 0;
  // 语速（1.0 = 原速）
  private static speed: number = 1.0;

  // 状态回调（驱动 UI 的播报状态机，对齐 Flutter VoiceStatus）
  private static onStart: (() => void) | null = null;
  private static onComplete: (() => void) | null = null;
  private static onCancel: (() => void) | null = null;
  private static onError: ((e: Object) => void) | null = null;

  // 应用启动时注入 AbilityContext（供获取 filesDir / cacheDir）。
  static init(ctx: Context): void {
    SherpaTtsService.appContext = ctx;
  }

  // 注入 sherpa-onnx 导出的 OfflineTts 与 OfflineTtsConfig 构造器（以 Object 接收，内部转型）。
  static registerSherpaOnnx(ttsCtor: Object, configCtor: Object): void {
    SherpaTtsService.ttsCtor = ttsCtor;
    SherpaTtsService.configCtor = configCtor;
    hilog.info(0x0000, TAG, 'sherpa-onnx native ctors registered');
  }

  static setSpeakStartHandler(cb: () => void): void { SherpaTtsService.onStart = cb; }
  static setSpeakCompletionHandler(cb: () => void): void { SherpaTtsService.onComplete = cb; }
  static setSpeakCancelHandler(cb: () => void): void { SherpaTtsService.onCancel = cb; }
  static setSpeakErrorHandler(cb: (e: Object) => void): void { SherpaTtsService.onError = cb; }

  static get isModelLoaded(): boolean { return SherpaTtsService.tts !== null; }
  static get currentModelDir(): string | null { return SherpaTtsService.modelDir; }

  // 从 dir 加载离线 TTS 模型；返回是否成功（失败则上层走系统 TTS 回退）。
  static loadModel(dir: string): boolean {
    if (SherpaTtsService.ttsCtor === null) {
      hilog.warn(0x0000, TAG, 'sherpa_onnx not registered; TTS falls back to system');
      return false;
    }
    try {
      const plain: OfflineTtsConfig = buildTtsConfigForDir(dir);
      let config: Object;
      if (SherpaTtsService.configCtor !== null) {
        // 用真实 OfflineTtsConfig 类构造合法配置实例，避免原生侧读到未定义字段。
        const Cfg = SherpaTtsService.configCtor as unknown as (new () => MutableTtsConfig);
        const real = new Cfg();
        real.model.vits.model = plain.model.vits.model;
        real.model.vits.tokens = plain.model.vits.tokens;
        real.model.vits.lexicon = plain.model.vits.lexicon;
        real.model.vits.dataDir = plain.model.vits.dataDir;
        real.model.numThreads = 2;
        config = real;
      } else {
        // 未注入真实配置类时退回鸭子类型纯对象（仅单元测试路径）。
        config = plain;
      }
      if (SherpaTtsService.tts !== null) {
        SherpaTtsService.tts.free();
      }
      const ctor = SherpaTtsService.ttsCtor as unknown as (new (config: Object) => OfflineTts);
      SherpaTtsService.tts = new ctor(config);
      SherpaTtsService.modelDir = dir;
      hilog.info(0x0000, TAG, 'model loaded: %{public}s', dir);
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'loadModel failed %{public}d %{public}s', e.code, e.message);
      if (SherpaTtsService.tts !== null) {
        SherpaTtsService.tts.free();
      }
      SherpaTtsService.tts = null;
      SherpaTtsService.modelDir = null;
      return false;
    }
  }

  // 尝试从默认目录 filesDir/models/tts/ 自动加载（应用启动时调用）。
  static async tryLoadFromDefaultDir(): Promise<boolean> {
    if (SherpaTtsService.appContext === null) {
      return false;
    }
    const ttsDir: string = SherpaTtsService.appContext.filesDir + '/models/tts';
    if (!fileExists(ttsDir + '/tokens.txt')) {
      return false;
    }
    return SherpaTtsService.loadModel(ttsDir);
  }

  static unload(): void {
    if (SherpaTtsService.tts !== null) {
      SherpaTtsService.tts.free();
    }
    SherpaTtsService.tts = null;
    SherpaTtsService.modelDir = null;
  }

  // 播报文本：神经合成 + 本地播放；失败/缺失自动回退系统 TTS。
  static async speak(text: string): Promise<void> {
    const content: string = text.trim();
    if (content.length === 0) {
      return;
    }

    if (SherpaTtsService.tts === null) {
      SherpaTtsService.fireStart();
      await VoiceService.speak(content);
      SherpaTtsService.fireComplete();
      return;
    }

    try {
      SherpaTtsService.fireStart();
      const wavPath: string | null = await SherpaTtsService.generateToWav(content);
      if (wavPath === null) {
        await VoiceService.speak(content);
        return;
      }
      const played: boolean = await TtsAudioPlayer.playWav(wavPath);
      if (!played) {
        // 原生 WAV 播放不可用：用系统 TTS 朗读文本兜底（WAV 尚未实际播放，不会双重发声）。
        await VoiceService.speak(content);
      }
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'speak failed %{public}d %{public}s', e.code, e.message);
      SherpaTtsService.fireError(e);
      try {
        await VoiceService.speak(content);
      } catch (_) {
        // 连系统 TTS 也失败：仅记录，不抛给上层。
      }
    } finally {
      SherpaTtsService.fireComplete();
    }
  }

  // 停止播报（用户主动打断）：中断神经播放并停止系统 TTS。
  static async stop(): Promise<void> {
    await TtsAudioPlayer.stop();
    VoiceService.stop();
    SherpaTtsService.fireCancel();
  }

  // 合成文本为 WAV 文件，返回路径；失败返回 null。
  private static async generateToWav(text: string): Promise<string | null> {
    const tts = SherpaTtsService.tts;
    if (tts === null || SherpaTtsService.appContext === null) {
      return null;
    }
    try {
      const audio: GeneratedAudio = await tts.generateAsync({
        text,
        sid: SherpaTtsService.sid,
        speed: SherpaTtsService.speed
      });
      if (audio.samples.length === 0) {
        return null;
      }
      const path: string = SherpaTtsService.appContext.cacheDir + `/styleme_tts_${Date.now()}.wav`;
      writeWav(path, audio.samples, audio.sampleRate);
      return path;
    } catch (err) {
      hilog.error(0x0000, TAG, 'generateToWav failed %{public}s', JSON.stringify(err));
      return null;
    }
  }

  private static fireStart(): void { SherpaTtsService.onStart?.(); }
  private static fireComplete(): void { SherpaTtsService.onComplete?.(); }
  private static fireCancel(): void { SherpaTtsService.onCancel?.(); }
  private static fireError(e: Object): void { SherpaTtsService.onError?.(e); }
}

// 文件是否存在（同步）。
function fileExists(path: string): boolean {
  try {
    return fileIo.accessSync(path);
  } catch (_) {
    return false;
  }
}

// 构造 sherpa-onnx TTS 配置（自动探测 VITS 布局：model.onnx + tokens.txt
// + 可选 lexicon.txt / espeak-ng-data）。TODO：若 dir 含 tts_config.json 应优先按其加载。
export function buildTtsConfigForDir(dir: string): OfflineTtsConfig {
  const model: string = dir + '/model.onnx';
  const tokens: string = dir + '/tokens.txt';
  const lexicon: string = fileExists(dir + '/lexicon.txt') ? dir + '/lexicon.txt' : '';
  const dataDir: string = fileExists(dir + '/espeak-ng-data') ? dir + '/espeak-ng-data' : '';
  const config: OfflineTtsConfig = {
    model: {
      vits: { model, tokens, lexicon, dataDir }
    }
  };
  return config;
}

// 写 16-bit PCM WAV（Float32 [-1,1] -> Int16）。导出以便单测校验。
export function writeWav(path: string, samples: Float32Array, sampleRate: number): void {
  const numChannels: number = 1;
  const bitsPerSample: number = 16;
  const bytesPerSample: number = bitsPerSample / 8;
  const dataSize: number = samples.length * bytesPerSample;
  const buffer: ArrayBuffer = new ArrayBuffer(44 + dataSize);
  const view: DataView = new DataView(buffer);

  const writeStr = (offset: number, s: string): void => {
    for (let i = 0; i < s.length; i++) {
      view.setUint8(offset + i, s.charCodeAt(i));
    }
  };

  writeStr(0, 'RIFF');
  view.setUint32(4, 36 + dataSize, true);
  writeStr(8, 'WAVE');
  writeStr(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); // PCM
  view.setUint16(22, numChannels, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * numChannels * bytesPerSample, true);
  view.setUint16(32, numChannels * bytesPerSample, true);
  view.setUint16(34, bitsPerSample, true);
  writeStr(36, 'data');
  view.setUint32(40, dataSize, true);

  let offset: number = 44;
  for (let i = 0; i < samples.length; i++) {
    let s: number = samples[i];
    if (s > 1.0) {
      s = 1.0;
    } else if (s < -1.0) {
      s = -1.0;
    }
    view.setInt16(offset, s < 0 ? s * 0x8000 : s * 0x7fff, true);
    offset += 2;
  }

  const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
  try {
    fileIo.writeSync(file.fd, buffer);
  } finally {
    fileIo.closeSync(file);
  }
}
