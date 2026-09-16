// [API 12+] 模型管理（TTS 等离线模型）：本地模型扫描 / 选择加载 / 受控下载
//
// 零网络红线：downloadTtsModel 仅在 url 非空时才发起请求，默认空端点即零网络，
// 与 Flutter 侧 ModelDownloadService / assets/model_manifest.json 的约定一致。
//
// 下载实现：@ohos.net.http 流式下载（突破单次 5MB 限制，适配大模型文件）
//            + @ohos.zlib.decompressFile 解压。
// 重要约束：@ohos.zlib 仅支持 .zip 格式（inFile 扩展名必须为 .zip，outFile 须为
//           已存在的目录）。因此 OHOS 侧 TTS 模型包须打包为 .zip（不要用 Flutter 侧
//           的 .tar.bz2）。如需支持 tar.bz2 需引入额外 tar 解析器，当前不做。
// 权限：需 ohos.permission.INTERNET（见 module.json5）。声明权限不等于默认联网，
//       仅有非空 url 时才会发起请求。
import { Context } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import { BusinessError, zlib } from '@kit.BasicServicesKit';
import { SherpaTtsService } from './SherpaTtsService';

const TAG: string = 'StyleMeModel';

function fileExists(path: string): boolean {
  try {
    return fileIo.accessSync(path);
  } catch (_) {
    return false;
  }
}

// 取 URL 最后一段，去掉 .zip 扩展名作为模型目录名。
function modelNameFromUrl(url: string): string {
  const lastSlash: number = url.lastIndexOf('/');
  let name: string = lastSlash >= 0 ? url.substring(lastSlash + 1) : url;
  if (name.endsWith('.zip')) {
    name = name.substring(0, name.length - 4);
  }
  const q: number = name.indexOf('?');
  if (q >= 0) {
    name = name.substring(0, q);
  }
  return name.length > 0 ? name : 'tts_model';
}

// 流式下载 url 到 destPath（突破 @ohos.net.http 单次 5MB 限制）。
// 成功返回 true；网络/IO 失败返回 false。
function downloadFile(url: string, destPath: string): Promise<boolean> {
  return new Promise<boolean>((resolve) => {
    const httpRequest = http.createHttp();
    const chunks: ArrayBuffer[] = [];
    let total: number = 0;
    let settled: boolean = false;
    const settle = (ok: boolean): void => {
      if (settled) {
        return;
      }
      settled = true;
      try {
        httpRequest.destroy();
      } catch (_) {
        // ignore
      }
      resolve(ok);
    };

    httpRequest.on('dataReceive', (data: ArrayBuffer) => {
      chunks.push(data);
      total += data.byteLength;
    });
    httpRequest.on('dataEnd', () => {
      try {
        const buf: ArrayBuffer = new ArrayBuffer(total);
        const view: Uint8Array = new Uint8Array(buf);
        let offset: number = 0;
        for (const c of chunks) {
          view.set(new Uint8Array(c), offset);
          offset += c.byteLength;
        }
        const file = fileIo.openSync(
          destPath,
          fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC
        );
        try {
          fileIo.writeSync(file.fd, buf);
        } finally {
          fileIo.closeSync(file);
        }
        settle(true);
      } catch (err) {
        const e = err as BusinessError;
        hilog.error(0x0000, TAG, 'download write failed %{public}d %{public}s', e.code, e.message);
        settle(false);
      }
    });

    httpRequest.requestInStream(url, {
      method: http.RequestMethod.GET,
      connectTimeout: 60000,
      readTimeout: 600000,
      usingCache: false
    }).then((code: number) => {
      if (code !== http.ResponseCode.OK) {
        hilog.error(0x0000, TAG, 'download http code %{public}d', code);
        settle(false);
      }
    }).catch((err: BusinessError) => {
      hilog.error(0x0000, TAG, 'download request failed %{public}d %{public}s', err.code, err.message);
      settle(false);
    });
  });
}

// 找到真正含 model.onnx 的目录：zip 根直接含则用之；否则取唯一子目录。
function resolveModelDir(extractDir: string): string | null {
  if (fileExists(extractDir + '/model.onnx')) {
    return extractDir;
  }
  try {
    const dir = fileIo.openDirSync(extractDir);
    try {
      let entity = dir.readNext();
      let candidate: string | null = null;
      while (entity !== null) {
        if (entity.isDirectory) {
          const sub: string = extractDir + '/' + entity.name;
          if (fileExists(sub + '/model.onnx')) {
            if (candidate !== null) {
              return null; // 多个候选，无法唯一确定。
            }
            candidate = sub;
          }
        }
        entity = dir.readNext();
      }
      return candidate;
    } finally {
      dir.closeSync();
    }
  } catch (_) {
    return null;
  }
}

export class ModelService {
  // 列出 baseDir 下所有可用本地 TTS 模型目录（含 tokens.txt 或 model.onnx 视为可用）。
  static async listLocalTtsModels(baseDir: string): Promise<string[]> {
    const models: string[] = [];
    try {
      const dir = fileIo.openDirSync(baseDir);
      try {
        let entity = dir.readNext();
        while (entity !== null) {
          if (entity.isDirectory) {
            const sub: string = baseDir + '/' + entity.name;
            if (fileExists(sub + '/tokens.txt') || fileExists(sub + '/model.onnx')) {
              models.push(sub);
            }
          }
          entity = dir.readNext();
        }
      } finally {
        dir.closeSync();
      }
    } catch (err) {
      // 目录不存在（尚未放入任何模型）：返回空列表。
      hilog.info(0x0000, TAG, 'listLocalTtsModels: no models dir yet');
    }
    return models;
  }

  // 选择并加载一个本地 TTS 模型目录。
  static selectTtsModel(dir: string): boolean {
    return SherpaTtsService.loadModel(dir);
  }

  // 下载 TTS 模型（零网络红线：仅当 url 非空才发起请求；默认不下载）。
  // 流程：非空 url -> 流式下载 .zip 到 filesDir/models/tts/_dl/<ts>.zip
  //      -> @ohos.zlib.decompressFile 解压到临时目录
  //      -> 定位含 model.onnx 的目录 -> 落到 filesDir/models/tts/<name>/
  //      -> 尝试加载（原生未注入时仅落盘，不报错）
  // 约束：模型包必须是 .zip（@ohos.zlib 仅支持 zip；tar.bz2 需额外 tar 解析器）。
  // 返回 true 表示下载+解压成功（模型已落盘）；false 表示未下载或失败。
  static async downloadTtsModel(url: string, ctx: Context): Promise<boolean> {
    if (url.length === 0) {
      return false;
    }
    const baseDir: string = ctx.filesDir + '/models/tts';
    try {
      fileIo.mkdirSync(baseDir, true);
    } catch (_) {
      // 已存在则忽略。
    }
    const name: string = modelNameFromUrl(url);
    const ts: number = Date.now();
    const zipPath: string = baseDir + '/_dl_' + ts + '.zip';
    const extractDir: string = baseDir + '/_extract_' + ts;
    try {
      fileIo.mkdirSync(extractDir, true);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'mkdir extract failed %{public}d %{public}s', e.code, e.message);
      return false;
    }

    // 1) 流式下载。
    const downloaded: boolean = await downloadFile(url, zipPath);
    if (!downloaded || !fileExists(zipPath)) {
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }

    // 2) 解压（@ohos.zlib 仅支持 .zip）。
    const okUnzip: boolean = await new Promise<boolean>((resolve) => {
      const options: zlib.Options = {};
      zlib.decompressFile(zipPath, extractDir, options)
        .then(() => {
          resolve(true);
        })
        .catch((errData: BusinessError) => {
          hilog.error(0x0000, TAG, 'unzip failed %{public}d %{public}s', errData.code, errData.message);
          resolve(false);
        });
    });
    if (!okUnzip) {
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }

    // 3) 定位模型目录并落到最终位置。
    const modelDir: string | null = resolveModelDir(extractDir);
    if (modelDir === null) {
      hilog.error(0x0000, TAG, 'no model.onnx found in zip');
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }
    const targetDir: string = baseDir + '/' + name;
    if (fileExists(targetDir)) {
      try {
        fileIo.rmdirSync(targetDir, true);
      } catch (err) {
        const e = err as BusinessError;
        hilog.error(0x0000, TAG, 'rm old failed %{public}d %{public}s', e.code, e.message);
      }
    }
    try {
      fileIo.renameSync(modelDir, targetDir);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'rename failed %{public}d %{public}s', e.code, e.message);
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }

    // 4) 清理压缩包与临时解压目录（模型已移动到 targetDir）。
    try {
      if (modelDir !== extractDir) {
        fileIo.rmdirSync(extractDir, true);
      }
    } catch (_) {
      // 忽略清理失败。
    }
    try {
      fileIo.unlinkSync(zipPath);
    } catch (_) {
      // 忽略。
    }

    // 5) 尝试加载（原生未注入时仅落盘，不报错）。
    const loaded: boolean = SherpaTtsService.loadModel(targetDir);
    if (!loaded) {
      hilog.info(0x0000, TAG, 'model on disk but native engine not bundled; load on next start');
    }
    return true;
  }

  private static cleanup(zipPath: string, extractDir: string): void {
    try {
      if (fileExists(zipPath)) {
        fileIo.unlinkSync(zipPath);
      }
    } catch (_) {
      // ignore
    }
    try {
      if (fileExists(extractDir)) {
        fileIo.rmdirSync(extractDir, true);
      }
    } catch (_) {
      // ignore
    }
  }
}
