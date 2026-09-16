// [API 12+] 相机拍照页（Navigation destination）
// XComponent 承载预览 surface，CameraService 驱动 PhotoSession；拍照保存沙盒
// wardrobe/camera_*.jpg，路径写入 AppStorage('camera_result_path') 供 AddItem 读取。
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { CameraService } from '../service/CameraService';
import { PermissionService } from '../service/PermissionService';

@Component
export struct CameraCapturePage {
  @State previewReady: boolean = false;
  @Consume('pathStack') pathStack: NavPathStack;
  private xController: XComponentController = new XComponentController();
  private surfaceId: string = '';
  private context: common.UIAbilityContext | null = null;
  private savedPath: string = '';

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  // XComponent 加载完成 → 启动相机
  async onSurfaceReady(): Promise<void> {
    if (this.context === null) {
      return;
    }
    this.surfaceId = this.xController.getXComponentSurfaceId();
    const granted = await PermissionService.requestCamera(this.context);
    if (!granted) {
      promptAction.showToast({ message: '需要相机权限' });
      return;
    }
    const ts = Date.now();
    this.savedPath = `${this.context.filesDir}/wardrobe/camera_${ts}.jpg`;
    const ok = await CameraService.startSession(this.context, this.surfaceId, (path: string) => {
      AppStorage.setOrCreate('camera_result_path', path);
      promptAction.showToast({ message: '拍照成功' });
      this.pathStack.pop();
    });
    if (ok) {
      this.previewReady = true;
    } else {
      promptAction.showToast({ message: '相机启动失败' });
    }
  }

  async takePhoto(): Promise<void> {
    if (this.savedPath.length === 0) {
      return;
    }
    await CameraService.capture(this.savedPath);
  }

  async cancel(): Promise<void> {
    await CameraService.stopSession();
    this.pathStack.pop();
  }

  aboutToDisappear(): void {
    CameraService.stopSession();
  }

  build() {
    NavDestination() {
      Column() {
        XComponent({
          id: 'cameraPreview',
          type: XComponentType.SURFACE,
          controller: this.xController,
        })
          .width('100%')
          .height('100%')
          .onLoad(() => {
            this.onSurfaceReady();
          })

        // 底部操作条
        Row({ space: 40 }) {
          Button('取消')
            .type(ButtonType.Capsule)
            .width(96)
            .height(44)
            .fontSize(14)
            .backgroundColor('#FFFFFF')
            .fontColor('#4B5563')
            .onClick(() => {
              this.cancel();
            })
          Button('拍照')
            .type(ButtonType.Circle)
            .width(72)
            .height(72)
            .backgroundColor('#FFFFFF')
            .border({ width: 4, color: '#6C5CE7' })
            .onClick(() => {
              this.takePhoto();
            })
          Button('重试')
            .type(ButtonType.Capsule)
            .width(96)
            .height(44)
            .fontSize(14)
            .backgroundColor('#FFFFFF')
            .fontColor('#4B5563')
            .onClick(() => {
              this.onSurfaceReady();
            })
        }
        .width('100%')
        .padding({ top: 12, bottom: 24 })
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#000000')
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
    }
    .title('拍摄单品')
    .hideTitleBar(true)
    .backgroundColor('#000000')
  }
}

export default CameraCapturePage
