// [API 12+] 应用入口 Ability：负责创建窗口并加载主页面
import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { SherpaTtsService } from '../service/SherpaTtsService';
import { SherpaAsrService } from '../service/SherpaAsrService';

const TAG: string = 'StyleMe';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, 'EntryAbility onCreate');
    // 注入 AbilityContext，供离线神经 TTS/ASR 解析沙盒目录
    // （filesDir/models/tts、filesDir/models/asr、cacheDir 临时 WAV）。
    SherpaTtsService.init(this.context);
    SherpaAsrService.init(this.context);
    // 动态注册 sherpa-onnx（真实包名 sherpa_onnx，HAR + libsherpa_onnx.so）。
    // 未安装时 import 失败，静默回退系统 TTS / 系统识别，不崩溃、不影响其余功能。
    import('sherpa_onnx').then((mod: ESObject): void => {
      const ttsCtor: new (config: Object) => Object = mod.OfflineTts;
      const configCtor: new () => Object = mod.OfflineTtsConfig;
      SherpaTtsService.registerSherpaOnnx(
        ttsCtor as new (config: Object) => Object,
        configCtor as new () => Object
      );
      // ASR（流式识别）构造器：不同 HAR 版本导出名可能不一致，缺失则跳过注册
      // （此时 startListening 返回 false，上层继续走系统 CoreSpeechKit）。
      const asrCtor: ESObject = mod.OnlineRecognizer;
      const asrConfigCtor: ESObject = mod.OnlineRecognizerConfig;
      if (asrCtor !== undefined && asrConfigCtor !== undefined) {
        SherpaAsrService.registerSherpaOnnxAsr(asrCtor as Object, asrConfigCtor as Object);
      } else {
        hilog.warn(0x0000, TAG,
          'sherpa_onnx has no OnlineRecognizer export; ASR falls back to system');
      }
      // 已下载到沙盒的模型：启动即尝试加载（未下载时立即返回 false，无副作用）。
      SherpaTtsService.tryLoadFromDefaultDir().then((ok: boolean): void => {
        hilog.info(0x0000, TAG, 'tts auto-load: %{public}s', ok ? 'ok' : 'none');
      }).catch((): void => {
        // 忽略：无模型属正常情况。
      });
      SherpaAsrService.tryLoadFromDefaultDir().then((ok: boolean): void => {
        hilog.info(0x0000, TAG, 'asr auto-load: %{public}s', ok ? 'ok' : 'none');
      }).catch((): void => {
        // 忽略：无模型属正常情况。
      });
    }).catch(() => {
      hilog.warn(0x0000, TAG, 'sherpa_onnx not bundled; neural TTS/ASR fall back to system');
    });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // 主页面：Index（底部导航容器，内部含 首页/衣橱/我的）
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(0x0000, TAG, 'loadContent succeeded');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(0x0000, TAG, 'EntryAbility onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(0x0000, TAG, 'EntryAbility onForeground');
  }

  onBackground(): void {
    hilog.info(0x0000, TAG, 'EntryAbility onBackground');
  }
}
