// [API 12+] 相机服务（对应原 Flutter image_picker 相机部分）
// CameraKit PhotoSession：预览（XComponent surfaceId）+ 拍照保存沙盒。
// 页面侧需提供 XComponent 获取 surfaceId 后调用 startSession。
import { common } from '@kit.AbilityKit';
import { camera } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'StyleMeCamera';

export class CameraService {
  private static cameraManager: camera.CameraManager | null = null;
  private static input: camera.CameraInput | null = null;
  private static previewOutput: camera.PreviewOutput | null = null;
  private static photoOutput: camera.PhotoOutput | null = null;
  private static session: camera.PhotoSession | null = null;
  private static savedPath: string = '';
  private static onSavedCallback: ((path: string) => void) | null = null;

  // 开启预览会话（surfaceId 来自页面 XComponent）
  static async startSession(context: common.UIAbilityContext, surfaceId: string,
    onSaved: (path: string) => void): Promise<boolean> {
    CameraService.onSavedCallback = onSaved;
    try {
      CameraService.cameraManager = camera.getCameraManager(context);
      const devices: Array<camera.CameraDevice> = CameraService.cameraManager.getSupportedCameras();
      if (devices.length === 0) {
        hilog.warn(0x0000, TAG, 'no camera device');
        return false;
      }
      const device: camera.CameraDevice = devices[0];
      const capability: camera.CameraOutputCapability =
        CameraService.cameraManager.getSupportedOutputCapability(device);

      CameraService.input = await CameraService.cameraManager.createCameraInput(device);
      await CameraService.input.open();

      const previewProfile: camera.Profile = capability.previewProfiles[0];
      const photoProfile: camera.Profile = capability.photoProfiles[0];
      CameraService.previewOutput =
        await CameraService.cameraManager.createPreviewOutput(previewProfile, surfaceId);
      CameraService.photoOutput =
        await CameraService.cameraManager.createPhotoOutput(photoProfile);

      // 拍照完成回调：Image 打包 JPEG → 写沙盒
      CameraService.photoOutput.on('photoAvailable', (err: BusinessError, photo: camera.Photo) => {
        if (err) {
          hilog.error(0x0000, TAG, 'photoAvailable err %{public}d', err.code);
          return;
        }
        CameraService.savePhoto(photo);
      });

      CameraService.session =
        (await CameraService.cameraManager.createSession(camera.SceneMode.NORMAL_PHOTO)) as camera.PhotoSession;
      CameraService.session.beginConfig();
      CameraService.session.addInput(CameraService.input);
      CameraService.session.addOutput(CameraService.previewOutput);
      CameraService.session.addOutput(CameraService.photoOutput);
      await CameraService.session.commitConfig();
      await CameraService.session.start();
      hilog.info(0x0000, TAG, 'camera session started');
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'startSession failed: %{public}d %{public}s', e.code, e.message);
      await CameraService.stopSession();
      return false;
    }
  }

  // 拍照；照片异步经 onSaved 回调返回沙盒路径
  static async capture(filePath: string): Promise<boolean> {
    CameraService.savedPath = filePath;
    if (CameraService.photoOutput === null) {
      return false;
    }
    try {
      await CameraService.photoOutput.capture();
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'capture failed: %{public}d %{public}s', e.code, e.message);
      return false;
    }
  }

  private static async savePhoto(photo: camera.Photo): Promise<void> {
    try {
      const imageSource: image.Image = photo.main;
      const packer = image.createImagePacker();
      const data: ArrayBuffer = await packer.packing(imageSource, {
        format: 'image/jpeg',
        quality: 90,
      });
      await packer.release();
      const file = fs.openSync(CameraService.savedPath,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, data);
      fs.closeSync(file);
      hilog.info(0x0000, TAG, 'photo saved %{public}s', CameraService.savedPath);
      if (CameraService.onSavedCallback !== null) {
        CameraService.onSavedCallback(CameraService.savedPath);
      }
    } catch (err) {
      hilog.error(0x0000, TAG, 'savePhoto failed: %{public}s', JSON.stringify(err));
    } finally {
      photo.release();
    }
  }

  static async stopSession(): Promise<void> {
    try {
      if (CameraService.session !== null) {
        await CameraService.session.stop();
        await CameraService.session.release();
        CameraService.session = null;
      }
      if (CameraService.input !== null) {
        await CameraService.input.close();
        CameraService.input = null;
      }
      if (CameraService.previewOutput !== null) {
        await CameraService.previewOutput.release();
        CameraService.previewOutput = null;
      }
      if (CameraService.photoOutput !== null) {
        await CameraService.photoOutput.release();
        CameraService.photoOutput = null;
      }
      CameraService.cameraManager = null;
      CameraService.onSavedCallback = null;
    } catch (err) {
      hilog.error(0x0000, TAG, 'stopSession failed: %{public}s', JSON.stringify(err));
    }
  }
}
