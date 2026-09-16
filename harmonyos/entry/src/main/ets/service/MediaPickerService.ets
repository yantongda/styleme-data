// [API 12+] 相册选图 + 保存到沙盒（对应原 Flutter image_picker 相册部分）
// 选中照片后复制到应用沙盒 wardrobe/ 目录，返回沙盒绝对路径供 Image 展示。
import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PermissionService } from './PermissionService';

const TAG: string = 'StyleMeMedia';

export class MediaPickerService {
  // 从相册选择一张图片，复制到沙盒 wardrobe/ 目录，返回沙盒路径；取消/失败返回 ''
  static async pickAndSave(context: common.UIAbilityContext, fileName: string): Promise<string> {
    const granted = await PermissionService.requestMedia(context);
    if (!granted) {
      return '';
    }
    try {
      const photoHelper: photoAccessHelper.PhotoAccessHelper =
        photoAccessHelper.getPhotoAccessHelper(context);
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const uris: Array<string> = await photoHelper.selectPhotoUri(options);
      if (uris.length === 0) {
        return '';
      }
      const srcUri: string = uris[0];
      const destPath: string = `${context.filesDir}/wardrobe/${fileName}`;
      // 确保目录存在
      const dir = `${context.filesDir}/wardrobe`;
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
      // 读取源文件
      const srcFile = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(srcFile.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(srcFile.fd, buf);
      fs.closeSync(srcFile);
      // 写沙盒
      const destFile = fs.openSync(destPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(destFile.fd, buf);
      fs.closeSync(destFile);
      hilog.info(0x0000, TAG, 'image saved: %{public}s', destPath);
      return destPath;
    } catch (err) {
      hilog.error(0x0000, TAG, 'pickAndSave failed: %{public}s', JSON.stringify(err));
      return '';
    }
  }

  // 从沙盒路径解析 File URI（供 Image($r) 之外的本地文件显示）
  static toFileUri(path: string): string {
    return `file://${path}`;
  }
}
