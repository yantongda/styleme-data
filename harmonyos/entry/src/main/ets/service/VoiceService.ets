// [API 12+] 本地语音服务（对应原 Flutter speech_to_text + flutter_tts）
// 离线识别（online:0）+ 播报，全程本地、零网络。
import { speechRecognizer, textToSpeech } from '@kit.CoreSpeechKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'StyleMeVoice';

export class VoiceService {
  private static asrEngine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private static ttsEngine: textToSpeech.TextToSpeechEngine | null = null;
  private static asrResultHandler: ((text: string) => void) | null = null;

  // ==================== 识别（ASR） ====================

  // 初始化离线识别引擎
  static async initAsr(): Promise<boolean> {
    if (VoiceService.asrEngine !== null) {
      return true;
    }
    try {
      const engine = speechRecognizer.createEngine();
      await engine.init({
        language: 'zh-CN',
        online: 0,
      });
      VoiceService.asrEngine = engine;
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'initAsr failed: %{public}d %{public}s', e.code, e.message);
      return false;
    }
  }

  // 开始监听；识别结果回调 onResult；onEnd 在结束监听后触发
  static async startListening(onResult: (text: string) => void, onEnd: () => void): Promise<boolean> {
    const ok = await VoiceService.initAsr();
    if (!ok) {
      return false;
    }
    const engine = VoiceService.asrEngine;
    if (engine === null) {
      return false;
    }
    VoiceService.asrResultHandler = onResult;
    engine.setListener({
      onStart: (sessionId: number): void => {
        hilog.info(0x0000, TAG, 'asr start session %{public}d', sessionId);
      },
      onResult: (sessionId: number, result: speechRecognizer.RecognitionResult): void => {
        if (VoiceService.asrResultHandler !== null) {
          VoiceService.asrResultHandler(result.result);
        }
      },
      onComplete: (sessionId: number, result: speechRecognizer.RecognitionResult): void => {
        hilog.info(0x0000, TAG, 'asr complete: %{public}s', result.result);
      },
      onError: (sessionId: number, code: number, info: string): void => {
        hilog.error(0x0000, TAG, 'asr error code=%{public}d info=%{public}s', code, info);
      },
      onEvent: (sessionId: number, code: number, info: string): void => {
        hilog.info(0x0000, TAG, 'asr event %{public}d', code);
      }
    });
    try {
      await engine.startListening({
        audioInfo: {
          sampleRate: 16000,
        },
      });
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'startListening failed: %{public}d %{public}s', e.code, e.message);
      return false;
    }
  }

  // 结束监听并释放（回调 onEnd）
  static async stopListening(onEnd: () => void): Promise<void> {
    if (VoiceService.asrEngine === null) {
      return;
    }
    try {
      await VoiceService.asrEngine.finish();
    } catch (err) {
      hilog.error(0x0000, TAG, 'finish failed: %{public}s', JSON.stringify(err));
    }
    onEnd();
  }

  static releaseAsr(): void {
    if (VoiceService.asrEngine !== null) {
      VoiceService.asrEngine.release();
      VoiceService.asrEngine = null;
    }
    VoiceService.asrResultHandler = null;
  }

  // ==================== 播报（TTS） ====================

  static async initTts(): Promise<boolean> {
    if (VoiceService.ttsEngine !== null) {
      return true;
    }
    try {
      const engine = textToSpeech.createEngine();
      await engine.init({
        language: 'zh-CN',
      });
      engine.setListener({
        onComplete: (utteranceId: string): void => {
          hilog.info(0x0000, TAG, 'tts complete %{public}s', utteranceId);
        },
        onError: (code: number, msg: string): void => {
          hilog.error(0x0000, TAG, 'tts error %{public}d %{public}s', code, msg);
        },
        onStart: (utteranceId: string): void => {
          hilog.info(0x0000, TAG, 'tts start %{public}s', utteranceId);
        }
      });
      VoiceService.ttsEngine = engine;
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'initTts failed: %{public}d %{public}s', e.code, e.message);
      return false;
    }
  }

  // 播报一段文本
  static async speak(text: string): Promise<boolean> {
    const ok = await VoiceService.initTts();
    if (!ok) {
      return false;
    }
    const engine = VoiceService.ttsEngine;
    if (engine === null) {
      return false;
    }
    const audioInfo: textToSpeech.AudioInfo = {
      contentType: 'id',
      sampleRate: 16000,
      speed: 1,
      volume: 100,
      pitch: 1,
    };
    try {
      await engine.speak(text, textToSpeech.SpeakMode.QUEUE, audioInfo);
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'speak failed: %{public}d %{public}s', e.code, e.message);
      return false;
    }
  }

  static releaseTts(): void {
    if (VoiceService.ttsEngine !== null) {
      VoiceService.ttsEngine.release();
      VoiceService.ttsEngine = null;
    }
  }

  // 中断当前播报（用户主动打断 / 切换播报），供 SherpaTtsService 回退链路复用。
  static stop(): void {
    if (VoiceService.ttsEngine !== null) {
      try {
        VoiceService.ttsEngine.stop((): void => {});
      } catch (err) {
        hilog.error(0x0000, TAG, 'tts stop ignored %{public}s', JSON.stringify(err));
      }
    }
  }
}
