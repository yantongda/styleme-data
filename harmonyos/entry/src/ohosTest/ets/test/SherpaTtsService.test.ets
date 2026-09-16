// [API 12+] OHOS TTS 单元/集成测试骨架（hypium）
//
// 运行：DevEco / 云端流水线 `hvigor test`（需 @ohos/hypium 依赖）。
// 本骨架覆盖「不依赖原生 sherpa-onnx 模块」的部分，可在无 NAPI 库时跑通：
//   - 未注册原生模块时的降级契约（isModelLoaded=false、loadModel 返回 false 不抛异常）
//   - buildTtsConfigForDir 路径解析（纯函数）
//   - writeWav 写出合法 16-bit PCM WAV 头（纯函数 + 文件 IO）
//
// 需接入原生模块后补充的集成测试（本文件不含，避免无库时无法加载）：
//   - registerSherpaOnnx 后 loadModel(真实模型目录) 返回 true
//   - speak('你好') 经合成 + TtsAudioPlayer 播放（设备测试，需真机/模拟器）
//
// 注意：writeWav 用例用到 getContext().cacheDir，须作为「设备测试（Device Test）」
// 运行；LocalUnitTest（主机侧）无沙盒上下文，请改用临时目录或移除该用例。
import { describe, it, expect } from '@ohos/hypium';
import { fileIo } from '@kit.CoreFileKit';
import { SherpaTtsService, buildTtsConfigForDir, writeWav } from '../../../main/ets/service/SherpaTtsService';

export default function sherpaTtsTest(): void {
  describe('SherpaTtsService', () => {
    it('未注册原生模块时 isModelLoaded 为 false', 0, () => {
      expect(SherpaTtsService.isModelLoaded).assertFalse();
    });

    it('loadModel 缺失目录返回 false 且不抛异常', 0, () => {
      const ok: boolean = SherpaTtsService.loadModel('/this/path/does/not/exist');
      expect(ok).assertFalse();
      expect(SherpaTtsService.isModelLoaded).assertFalse();
    });

    it('buildTtsConfigForDir 解析 VITS 路径', 0, () => {
      const cfg = buildTtsConfigForDir('/data/models/tts');
      expect(cfg.model.vits.model).assertEquals('/data/models/tts/model.onnx');
      expect(cfg.model.vits.tokens).assertEquals('/data/models/tts/tokens.txt');
    });

    it('writeWav 写出合法 16-bit PCM WAV', 0, () => {
      const path: string = getContext().cacheDir + '/tts_unit_test.wav';
      const samples: Float32Array = new Float32Array([0, 0.5, -0.5, 1.0, -1.0]);
      const sr: number = 22050;
      writeWav(path, samples, sr);
      const size: number = fileIo.statSync(path).size;
      expect(size).assertEquals(44 + samples.length * 2);
      try {
        fileIo.unlinkSync(path);
      } catch (_) {
        // 清理失败不阻塞。
      }
    });
  });

  // ============================================================================
  // 注入式集成测试（不依赖真实 sherpa_onnx HAR，用假引擎验证依赖注入链路）
  //
  // 目的：证明 registerSherpaOnnx(ttsCtor, configCtor) -> loadModel 正确构造
  //       OfflineTtsConfig（写入 vits 路径 + numThreads=2）并传给注入构造器，
  //       speak 经 generateAsync + writeWav 写出 WAV。整条神经合成管线可端到端跑通，
  //       无需原生库或真实模型文件。
  // 运行：可作 Device Test（speak 用例需 getContext().cacheDir 与 AVPlayer）。
  // ============================================================================
  describe('SherpaTtsService.injected', () => {
    // 可变配置占位（结构对齐 MutableTtsConfig：model.vits.{model,tokens,lexicon,dataDir} + numThreads）
    class FakeOfflineTtsConfig {
      model: { vits: { model: string; tokens: string; lexicon: string; dataDir: string }; numThreads: number };
      constructor() {
        this.model = { vits: { model: '', tokens: '', lexicon: '', dataDir: '' }, numThreads: 0 };
      }
    }
    // 假引擎：接收 config、返回固定样本；记录最后一次 config 供断言。
    class FakeOfflineTts {
      static lastConfig: Object | null = null;
      constructor(config: Object) {
        FakeOfflineTts.lastConfig = config;
      }
      async generateAsync(input: { text: string; sid: number; speed: number }): Promise<{ samples: Float32Array; sampleRate: number }> {
        return { samples: new Float32Array([0.1, -0.2, 0.3, 0.4]), sampleRate: 22050 };
      }
      free(): void {}
    }

    beforeEach(() => {
      SherpaTtsService.init(getContext());
      SherpaTtsService.registerSherpaOnnx(FakeOfflineTts, FakeOfflineTtsConfig);
    });

    it('注册注入构造器后 loadModel 返回 true 且配置路径正确', 0, () => {
      const ok: boolean = SherpaTtsService.loadModel('/mock/tts/vits');
      expect(ok).assertTrue();
      expect(SherpaTtsService.isModelLoaded).assertTrue();
      const cfg = FakeOfflineTts.lastConfig as {
        model: { vits: { model: string; tokens: string }; numThreads: number };
      };
      expect(cfg.model.vits.model).assertEquals('/mock/tts/vits/model.onnx');
      expect(cfg.model.vits.tokens).assertEquals('/mock/tts/vits/tokens.txt');
      expect(cfg.model.numThreads).assertEquals(2);
    });

    it('unload 后置为未加载', 0, () => {
      SherpaTtsService.loadModel('/mock/tts/vits');
      SherpaTtsService.unload();
      expect(SherpaTtsService.isModelLoaded).assertFalse();
    });

    it('speak 经注入引擎合成并写出 WAV（设备测试）', 0, async () => {
      SherpaTtsService.loadModel('/mock/tts/vits');
      await SherpaTtsService.speak('你好');
      // 合成由注入引擎完成，generateToWav 写出 styleme_tts_*.wav 到 cacheDir。
      const dir = fileIo.openDirSync(getContext().cacheDir);
      let found: boolean = false;
      try {
        let entity = dir.readNext();
        while (entity !== null) {
          if (entity.name.startsWith('styleme_tts_') && entity.name.endsWith('.wav')) {
            found = true;
            try {
              fileIo.unlinkSync(getContext().cacheDir + '/' + entity.name);
            } catch (_) {
              // 清理失败不阻塞。
            }
          }
          entity = dir.readNext();
        }
      } finally {
        dir.closeSync();
      }
      expect(found).assertTrue();
      SherpaTtsService.unload();
    });
  });

  // ============================================================================
  // 真实 HAR 集成测试模板（需 sherpa_onnx HAR + 真机/模拟器 + 真实模型文件）
  //
  // 启用步骤：
  //   1) entry/oh-package.json5 已加 "sherpa_onnx": "<版本>"，并执行 ohpm install。
  //   2) EntryAbility 已动态 import('sherpa_onnx') 并 registerSherpaOnnx(OfflineTts, OfflineTtsConfig)。
  //   3) 将真实中文 VITS 模型（model.onnx + tokens.txt + 可选 lexicon.txt/espeak-ng-data）
  //      放入 getContext().filesDir + '/models/tts/<modelName>/'。
  //   4) 取消下方注释，把上面的 Fake* 替换为真实导入：
  //
  //   import sherpa from 'sherpa_onnx';
  //   describe('SherpaTtsService.native', () => {
  //     beforeEach(() => {
  //       SherpaTtsService.init(getContext());
  //       SherpaTtsService.registerSherpaOnnx(sherpa.OfflineTts, sherpa.OfflineTtsConfig);
  //     });
  //     it('loadModel(真实模型目录) 返回 true', 0, () => {
  //       const dir = getContext().filesDir + '/models/tts/vits-zh';
  //       expect(SherpaTtsService.loadModel(dir)).assertTrue();
  //     });
  //     it('speak("你好") 合成并播放', 0, async () => {
  //       SherpaTtsService.loadModel(getContext().filesDir + '/models/tts/vits-zh');
  //       await SherpaTtsService.speak('你好');
  //     });
  //   });
  //
  // 注意：真实 HAR 未安装时 import 'sherpa_onnx' 会失败；该模板默认注释以避免无库构建报错。
  // ============================================================================
}
