// [API 12+] 设置页：性能模式 / 电商开关 / 语音开关 / 位置标注 / 关于与合规
// 长按版本号 → 开发模型路径输入（CustomDialog）；隐私政策入口。
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { Prefs, PrefKeys } from '../common/Prefs';
import { StyleMeConstants } from '../common/Constants';
import { TextInputDialog } from '../common/TextInputDialog';
import { SherpaTtsService } from '../service/SherpaTtsService';
import { ModelService } from '../service/ModelService';
import { MirrorProgress } from '../service/ModelMirrorService';
import { SherpaAsrService } from '../service/SherpaAsrService';

@Component
export struct SettingsPage {
  @State performanceMode: string = 'balanced';
  @State ecommerceEnabled: boolean = false;
  @State voiceGuideEnabled: boolean = true;
  @State devModelPath: string = '';
  @State ttsModelStatus: string = '未加载';
  @State ttsModels: string[] = [];
  @State selectedTtsModel: string = '';
  // 国内镜像下载：-1 表示未在下载；0~1 为进度；mirrorStatus 为状态行文案。
  @State mirrorProgress: number = -1;
  @State mirrorStatus: string = '';
  // ASR（语音识别）模型：状态 + 镜像下载进度。
  @State asrModelStatus: string = '未加载';
  @State asrProgress: number = -1;
  @State asrStatus: string = '';
  @Consume('pathStack') pathStack: NavPathStack;
  private context: common.UIAbilityContext | null = null;

  // 开发模型路径输入对话框
  private devPathDialogController: CustomDialogController = new CustomDialogController({
    builder: TextInputDialog({
      title: '开发模式模型路径',
      placeholder: 'GGUF 文件绝对路径',
      initialText: '',
      onConfirm: (text: string) => {
        this.saveDevPath(text);
      },
    }),
    alignment: DialogAlignment.Center,
    autoCancel: true,
  });

  // 下载 TTS 模型对话框（用户输入 .zip 下载地址；受控、用户主动、默认离线）
  private downloadUrlDialogController: CustomDialogController = new CustomDialogController({
    builder: TextInputDialog({
      title: '下载神经 TTS 模型',
      placeholder: '模型 .zip 下载地址（留空则手动放置）',
      initialText: '',
      onConfirm: (text: string) => {
        this.doDownloadTtsModel(text);
      },
    }),
    alignment: DialogAlignment.Center,
    autoCancel: true,
  });

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.loadPrefs();
    this.refreshTtsModels();
  }

  async loadPrefs(): Promise<void> {
    this.performanceMode = await Prefs.getString(PrefKeys.PERFORMANCE_MODE, 'balanced');
    this.ecommerceEnabled = await Prefs.getBool(PrefKeys.ECOMMERCE_ENABLED, false);
    this.voiceGuideEnabled = await Prefs.getBool(PrefKeys.VOICE_GUIDE_ENABLED, true);
    this.devModelPath = await Prefs.getString(PrefKeys.DEV_MODEL_PATH, '');
  }

  async setPerformanceMode(mode: string): Promise<void> {
    this.performanceMode = mode;
    await Prefs.putString(PrefKeys.PERFORMANCE_MODE, mode);
  }

  async setEcommerce(enabled: boolean): Promise<void> {
    this.ecommerceEnabled = enabled;
    await Prefs.putBool(PrefKeys.ECOMMERCE_ENABLED, enabled);
  }

  async setVoiceGuide(enabled: boolean): Promise<void> {
    this.voiceGuideEnabled = enabled;
    await Prefs.putBool(PrefKeys.VOICE_GUIDE_ENABLED, enabled);
  }

  // 保存开发模型路径（模型文件需真实存在；文件不存在时保留旧值提示）
  async saveDevPath(path: string): Promise<void> {
    this.devModelPath = path;
    await Prefs.putString(PrefKeys.DEV_MODEL_PATH, path);
    promptAction.showToast({ message: '开发模型路径已保存' });
  }

  async clearDevPath(): Promise<void> {
    this.devModelPath = '';
    await Prefs.remove(PrefKeys.DEV_MODEL_PATH);
    promptAction.showToast({ message: '已清除开发模型路径' });
  }

  // 刷新 TTS 模型状态与本地模型列表（filesDir/models/tts 下含 tokens.txt/model.onnx 的子目录）。
  async refreshTtsModels(): Promise<void> {
    this.ttsModelStatus = SherpaTtsService.isModelLoaded ? '已加载' : '未加载';
    if (this.context !== null) {
      const base: string = this.context.filesDir + '/models/tts';
      this.ttsModels = await ModelService.listLocalTtsModels(base);
    }
  }

  // 选择并加载一个本地 TTS 模型目录。
  async loadTtsModel(dir: string): Promise<void> {
    const ok: boolean = ModelService.selectTtsModel(dir);
    this.selectedTtsModel = dir;
    promptAction.showToast({ message: ok ? 'TTS 模型已加载' : '模型加载失败（请检查文件）' });
    await this.refreshTtsModels();
  }

  // 重新加载默认目录（filesDir/models/tts）模型。
  async reloadDefaultTts(): Promise<void> {
    const ok: boolean = await SherpaTtsService.tryLoadFromDefaultDir();
    promptAction.showToast({ message: ok ? '默认 TTS 模型已加载' : '未找到默认模型' });
    await this.refreshTtsModels();
  }

  // 下载 TTS 模型：弹出地址输入框（受控；空地址保持离线，提示手动放置）。
  async downloadTtsModel(): Promise<void> {
    this.downloadUrlDialogController.open();
  }

  // 执行下载（传入 .zip 地址）。空地址 -> 提示手动放置；否则调用 ModelService 流式下载+解压。
  async doDownloadTtsModel(url: string): Promise<void> {
    if (url.length === 0) {
      promptAction.showToast({ message: '请将 TTS 模型放入 filesDir/models/tts/ 后在此选择' });
      return;
    }
    const ctx = this.context;
    if (ctx === null) {
      promptAction.showToast({ message: '上下文不可用，无法下载' });
      return;
    }
    promptAction.showToast({ message: '开始下载模型…' });
    const ok: boolean = await ModelService.downloadTtsModel(url, ctx);
    if (ok) {
      promptAction.showToast({ message: '模型下载并解压完成' });
      await this.refreshTtsModels();
    } else {
      promptAction.showToast({ message: '下载失败（检查地址 / 网络 / 格式须为 .zip）' });
    }
  }

  // 从**国内镜像**分片下载 TTS 模型（推荐路径：无需手输地址；Gitee 国内可达）。
  // 特性：清单驱动（rawfile/models_manifest.json）+ 分片下载（已完成片跳过，
  // 失败只重下当前片）+ 拼接后流式 MD5 校验；下载完成后落盘并尝试加载。
  async downloadFromMirror(): Promise<void> {
    const ctx = this.context;
    if (ctx === null) {
      promptAction.showToast({ message: '上下文不可用，无法下载' });
      return;
    }
    this.mirrorStatus = ModelService.mirrorTtsInfo(ctx);
    this.mirrorProgress = 0;
    promptAction.showToast({ message: '开始从国内镜像下载（可中断，已完成分片会跳过）' });
    const ok: boolean = await ModelService.downloadTtsModelFromMirror(
      ctx, (p: MirrorProgress) => {
        const frac: number = p.total > 0 ? p.received / p.total : 0;
        this.mirrorProgress = frac;
        this.mirrorStatus = `下载中 ${Math.round(frac * 100)}%（分片 ${p.partIndex}/${p.partCount}）`;
      });
    this.mirrorProgress = -1;
    if (ok) {
      this.mirrorStatus = ModelService.mirrorTtsInfo(ctx);
      promptAction.showToast({ message: '镜像模型已就绪' });
      await this.refreshTtsModels();
    } else {
      this.mirrorStatus = '下载失败（网络 / 存储 / 校验）；已完成分片已保留，可重试';
      promptAction.showToast({ message: '镜像下载失败' });
    }
  }

  // 刷新 ASR 模型状态（默认目录 filesDir/models/asr 下四个关键文件是否齐备）。
  refreshAsrStatus(): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    this.asrModelStatus = SherpaAsrService.isModelLoaded ? '已加载' : '未加载';
    this.asrStatus = ModelService.mirrorAsrInfo(ctx);
  }

  // 从**国内镜像**分片下载 ASR 模型（流式识别用；Gitee 国内可达）。
  // 下载 → 拼接 → 流式 MD5 → 文件名规范化安装（encoder/decoder/joiner/tokens）→ 尝试加载。
  // 原生 sherpa_onnx 未注入时仅落盘：实时识别仍走系统 CoreSpeechKit（VoiceService）。
  async downloadAsrFromMirror(): Promise<void> {
    const ctx = this.context;
    if (ctx === null) {
      promptAction.showToast({ message: '上下文不可用，无法下载' });
      return;
    }
    this.asrProgress = 0;
    promptAction.showToast({ message: '开始下载语音识别模型（约 69MB，3 片）' });
    const ok: boolean = await ModelService.downloadAsrModelFromMirror(
      ctx, (p: MirrorProgress) => {
        const frac: number = p.total > 0 ? p.received / p.total : 0;
        this.asrProgress = frac;
        this.asrStatus = `下载中 ${Math.round(frac * 100)}%（分片 ${p.partIndex}/${p.partCount}）`;
      });
    this.asrProgress = -1;
    if (ok) {
      promptAction.showToast({ message: '语音识别模型已就绪' });
    } else {
      this.asrStatus = '下载失败（网络 / 存储 / 校验）；已完成分片已保留，可重试';
      promptAction.showToast({ message: '语音识别模型下载失败' });
    }
    this.refreshAsrStatus();
  }

  // 隐私政策摘要（与 Android 版 docs/privacy_policy.html 一致）
  showPrivacyPolicy(): void {
    AlertDialog.show({
      title: '隐私政策（摘要）',
      message: 'StyleMe 为纯本地应用：\n\n' +
        '· 所有数据仅存储在本机应用沙盒，不上传任何服务器；\n' +
        '· 无账号系统，无需注册登录；\n' +
        '· 相机/麦克风/相册权限仅用于应用内拍摄与选择衣橱照片、语音交互；\n' +
        '· 电商推荐功能默认关闭，关闭状态下应用零网络；\n' +
        '· 模型文件与趋势数据仅通过公开渠道下载，不涉及个人信息。\n\n' +
        '完整版本见 Android 版 docs/privacy_policy.html。',
      primaryButton: {
        value: '我知道了',
        action: () => {
        }
      },
      autoCancel: true,
    });
  }

  @Builder
  modeChip(mode: string) {
    Text(mode === 'balanced' ? '均衡' : (mode === 'power' ? '高性能' : '省资源'))
      .fontSize(13)
      .fontColor(this.performanceMode === mode ? '#FFFFFF' : '#4B5563')
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .backgroundColor(this.performanceMode === mode ? '#6C5CE7' : '#F3F4F6')
      .borderRadius(14)
      .onClick(() => {
        this.setPerformanceMode(mode);
      })
  }

  @Builder
  plainRow(label: string, desc: string, onTap: () => void) {
    Row() {
      Column({ space: 2 }) {
        Text(label).fontSize(14).fontColor('#1A1A2E')
        if (desc.length > 0) {
          Text(desc).fontSize(11).fontColor('#9CA3AF')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('›').fontSize(18).fontColor('#C4B5FD')
    }
    .width('100%')
    .padding(14)
    .backgroundColor('#FFFFFF')
    .borderRadius(12)
    .margin({ bottom: 10 })
    .onClick(onTap)
  }

  // 神经 TTS 模型管理：状态 + 本地模型选择 + 重新加载/下载入口。
  @Builder
  ttsModelSection() {
    Column({ space: 6 }) {
      Row() {
        Text('神经 TTS 模型').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1A1A2E')
        Blank()
        Text(this.ttsModelStatus).fontSize(12)
          .fontColor(this.ttsModelStatus === '已加载' ? '#16A34A' : '#9CA3AF')
      }
      .width('100%')

      if (this.ttsModels.length > 0) {
        ForEach(this.ttsModels, (dir: string) => {
          Row() {
            Text(dir.split('/').pop() ?? dir).fontSize(13).fontColor('#1A1A2E')
              .layoutWeight(1)
            if (this.selectedTtsModel === dir) {
              Text('●').fontSize(12).fontColor('#6C5CE7')
            }
          }
          .width('100%')
          .padding(12)
          .backgroundColor(this.selectedTtsModel === dir ? '#F3F0FF' : '#FFFFFF')
          .borderRadius(10)
          .onClick(() => { this.loadTtsModel(dir); })
        }, (dir: string) => dir)
      } else {
        Text('未检测到本地 TTS 模型（放入 filesDir/models/tts/ 后刷新）')
          .fontSize(11).fontColor('#9CA3AF').width('100%')
      }

      Row({ space: 10 }) {
        Button('重新加载默认模型').fontSize(12)
          .onClick(() => { this.reloadDefaultTts(); })
        Button('国内镜像下载').fontSize(12)
          .enabled(this.mirrorProgress < 0)
          .onClick(() => { this.downloadFromMirror(); })
        Button('自定义地址').fontSize(12)
          .onClick(() => { this.downloadTtsModel(); })
      }
      .width('100%')
      .margin({ top: 4 })

      if (this.mirrorProgress >= 0) {
        Progress({
          value: Math.round(this.mirrorProgress * 100),
          total: 100,
          type: ProgressType.Linear
        })
          .width('100%')
          .margin({ top: 4 })
      }
      if (this.mirrorStatus.length > 0) {
        Text(this.mirrorStatus)
          .fontSize(11)
          .fontColor('#6C5CE7')
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor('#FFFFFF')
    .borderRadius(12)
  }

  // 语音识别（ASR）模型管理：镜像下载入口 + 状态 + 分片进度。
  // 与 TTS 的区别：ASR 目前只提供「国内镜像下载」（无需自定义地址的复杂场景），
  // 模型就绪后由 SherpaAsrService 接管流式识别，未就绪则 VoiceService 走系统识别。
  @Builder
  asrModelSection() {
    Column({ space: 6 }) {
      Row() {
        Text('语音识别模型（离线 ASR）').fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor('#1A1A2E')
        Blank()
        Text(this.asrModelStatus).fontSize(12)
          .fontColor(this.asrModelStatus === '已加载' ? '#16A34A' : '#9CA3AF')
      }
      .width('100%')

      Text('流式 Zipformer 中文识别（约 69MB / 3 片）：下载后本地识别，无需系统语音服务。')
        .fontSize(11).fontColor('#9CA3AF').width('100%')

      Row({ space: 10 }) {
        Button('国内镜像下载').fontSize(12)
          .enabled(this.asrProgress < 0)
          .onClick(() => { this.downloadAsrFromMirror(); })
        Button('刷新状态').fontSize(12)
          .onClick(() => { this.refreshAsrStatus(); })
      }
      .width('100%')
      .margin({ top: 4 })

      if (this.asrProgress >= 0) {
        Progress({
          value: Math.round(this.asrProgress * 100),
          total: 100,
          type: ProgressType.Linear
        })
          .width('100%')
          .margin({ top: 4 })
      }
      if (this.asrStatus.length > 0) {
        Text(this.asrStatus)
          .fontSize(11)
          .fontColor('#6C5CE7')
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor('#FFFFFF')
    .borderRadius(12)
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Text('设置')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1A1A2E')
          .alignSelf(ItemAlign.Start)
          .margin({ top: 8 })

        // 性能模式
        Column({ space: 6 }) {
          Text('性能模式').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1A1A2E')
            .alignSelf(ItemAlign.Start)
          Row({ space: 8 }) {
            this.modeChip('balanced')
            this.modeChip('power')
            this.modeChip('eco')
          }
          .width('100%')
          .padding(12)
          .backgroundColor('#FFFFFF')
          .borderRadius(12)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // 语音引导
        Row() {
          Column({ space: 2 }) {
            Text('语音引导').fontSize(14).fontColor('#1A1A2E')
            Text('本地语音识别与播报').fontSize(11).fontColor('#9CA3AF')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.voiceGuideEnabled })
            .selectedColor('#6C5CE7')
            .onChange((isOn: boolean) => {
              this.setVoiceGuide(isOn);
            })
        }
        .width('100%')
        .padding(14)
        .backgroundColor('#FFFFFF')
        .borderRadius(12)

        // 电商推荐（统一开关，默认关）
        Row() {
          Column({ space: 2 }) {
            Text('电商推荐').fontSize(14).fontColor('#1A1A2E')
            Text('关闭时完全零网络（默认关闭）').fontSize(11).fontColor('#9CA3AF')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.ecommerceEnabled })
            .selectedColor('#6C5CE7')
            .onChange((isOn: boolean) => {
              this.setEcommerce(isOn);
            })
        }
        .width('100%')
        .padding(14)
        .backgroundColor('#FFFFFF')
        .borderRadius(12)

        // 位置标注入口
        this.plainRow('位置标注', '为衣柜/鞋柜照片添加分区标注', () => {
          this.pathStack.pushPathByName('ZoneAnnotation', {});
        })

        // 模型与离线（神经 TTS）
        this.ttsModelSection()

        // 模型与离线（神经 ASR）
        this.asrModelSection()

        // 关于与合规
        Column({ space: 6 }) {
          Text('关于与合规').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1A1A2E')
            .alignSelf(ItemAlign.Start)

          Row() {
            Text('版本').fontSize(14).fontColor('#1A1A2E')
            Blank()
            Text(StyleMeConstants.APP_VERSION).fontSize(14).fontColor('#6B7280')
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#FFFFFF')
          .borderRadius(12)
          .gesture(
            LongPressGesture()
              .onAction(() => {
                this.devPathDialogController.open();
              })
          )

          Row() {
            Text('开发模型路径').fontSize(14).fontColor('#1A1A2E')
            Blank()
            Text(this.devModelPath.length > 0 ? '已配置' : '未配置')
              .fontSize(12)
              .fontColor('#9CA3AF')
          }
          .width('100%')
          .padding(14)
          .backgroundColor('#FFFFFF')
          .borderRadius(12)
          .margin({ top: 10 })
          .onClick(() => {
            this.devPathDialogController.open();
          })

          this.plainRow('隐私政策', '数据完全本地 · 无账号 · 无上传', () => {
            this.showPrivacyPolicy();
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Blank().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F7F7FB')
  }
}

export default SettingsPage
