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
import { MirrorModelEntry, MirrorProgress, ModelMirrorService } from './ModelMirrorService';
import { SherpaAsrService } from './SherpaAsrService';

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
//
// **增量落盘**：dataReceive 里直接 writeSync 写入 fd，不在内存累积分片。
// 旧实现把所有 ArrayBuffer 先收进数组、dataEnd 时再整体拼一份，占内存约为文件大小的
// 2 倍（110MB 模型 -> 220MB+），低端机必然 OOM；现改为与文件大小无关的常量内存。
// 成功返回 true；网络/IO 失败返回 false。
function downloadFile(url: string, destPath: string): Promise<boolean> {
  return new Promise<boolean>((resolve) => {
    const httpRequest = http.createHttp();
    let fd: number = -1;
    let settled: boolean = false;
    const settle = (ok: boolean): void => {
      if (settled) {
        return;
      }
      settled = true;
      if (fd >= 0) {
        try {
          fileIo.closeSync(fd);
        } catch (_) {
          // ignore
        }
        fd = -1;
      }
      try {
        httpRequest.destroy();
      } catch (_) {
        // ignore
      }
      resolve(ok);
    };

    try {
      fd = fileIo.openSync(
        destPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC
      );
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'open dest failed %{public}d %{public}s', e.code, e.message);
      settle(false);
      return;
    }

    httpRequest.on('dataReceive', (data: ArrayBuffer) => {
      if (fd < 0) {
        return;
      }
      try {
        fileIo.writeSync(fd, data);
      } catch (err) {
        const e = err as BusinessError;
        hilog.error(0x0000, TAG, 'download write failed %{public}d %{public}s', e.code, e.message);
        settle(false);
      }
    });
    httpRequest.on('dataEnd', () => {
      settle(true);
    });

    httpRequest.requestInStream(url, {
      method: http.RequestMethod.GET,
      connectTimeout: 60000,
      readTimeout: 600000,
      usingCache: false
    }).then((code: number) => {
      if (code !== http.ResponseCode.OK
        && code !== http.ResponseCode.PARTIAL_CONTENT) {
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

  // 解压 zip 并把模型目录落到 baseDir/<name>（两条下载路径共用）。
  // 流程：@ohos.zlib.decompressFile -> 定位含 model.onnx 的目录 -> renameSync -> 清理临时文件。
  // 约束：@ohos.zlib 仅支持 .zip（tar/tar.bz2 不支持）。
  static async installZip(zipPath: string, baseDir: string, name: string): Promise<boolean> {
    const ts: number = Date.now();
    const extractDir: string = baseDir + '/_extract_' + ts;
    try {
      fileIo.mkdirSync(extractDir, true);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'mkdir extract failed %{public}d %{public}s', e.code, e.message);
      return false;
    }
    const okUnzip: boolean = await ModelService.unzip(zipPath, extractDir);
    if (!okUnzip) {
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }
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
    try {
      if (modelDir !== extractDir) {
        fileIo.rmdirSync(extractDir, true);
      }
    } catch (_) {
      // 忽略清理失败
    }
    ModelService.safeUnlink(zipPath);
    return true;
  }

  // 下载 TTS 模型（零网络红线：仅当 url 非空才发起请求；默认不下载）。
  // 手动 URL 路径：流式下载 .zip 到 filesDir/models/tts/_dl_<ts>.zip -> installZip。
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

    const downloaded: boolean = await downloadFile(url, zipPath);
    if (!downloaded || !fileExists(zipPath)) {
      ModelService.safeUnlink(zipPath);
      return false;
    }
    const installed: boolean = await ModelService.installZip(zipPath, baseDir, name);
    if (!installed) {
      return false;
    }
    const loaded: boolean = SherpaTtsService.loadModel(baseDir + '/' + name);
    if (!loaded) {
      hilog.info(0x0000, TAG, 'model on disk but native engine not bundled; load on next start');
    }
    return true;
  }

  // 从**国内镜像清单**下载 TTS 模型（推荐路径，无需用户手输地址）。
  // 清单：rawfile/models_manifest.json（zip 分片 + MD5）；缺失时用内置兜底清单。
  // 流程：分片下载（已完成片跳过）-> 拼接 -> 流式 MD5 校验 -> installZip -> 尝试加载。
  // 返回 true 表示模型已落盘（原生未注入时仅落盘并记录，下次启动加载）。
  static async downloadTtsModelFromMirror(
    ctx: Context,
    onProgress?: (p: MirrorProgress) => void
  ): Promise<boolean> {
    const entry: MirrorModelEntry | null = ModelMirrorService.findEntry(ctx, 'tts');
    if (entry === null || entry.parts.length === 0) {
      hilog.error(0x0000, TAG, 'mirror entry for tts not found');
      return false;
    }
    const baseDir: string = ctx.filesDir + '/models/tts';
    try {
      fileIo.mkdirSync(baseDir, true);
    } catch (_) {
      // 已存在则忽略。
    }
    const ts: number = Date.now();
    const zipPath: string = baseDir + '/_dl_' + ts + '.zip';
    const merged: string =
      await ModelMirrorService.downloadParts(entry, baseDir, zipPath, onProgress);
    if (merged.length === 0) {
      // 分片可能残留（已完成的片有意保留以便下次续下）：只清合并产物。
      ModelService.safeUnlink(zipPath + '.merged');
      ModelService.safeUnlink(zipPath);
      return false;
    }
    const installed: boolean = await ModelService.installZip(zipPath, baseDir, entry.archiveName);
    if (!installed) {
      return false;
    }
    const loaded: boolean = SherpaTtsService.loadModel(baseDir + '/' + entry.archiveName);
    if (!loaded) {
      hilog.info(0x0000, TAG, 'mirror model on disk; native engine load deferred');
    }
    return true;
  }

  // 镜像条目信息（设置页展示：体积 / 是否已在本地）。
  static mirrorTtsInfo(ctx: Context): string {
    const entry: MirrorModelEntry | null = ModelMirrorService.findEntry(ctx, 'tts');
    if (entry === null) {
      return '镜像清单不可用';
    }
    const name: string = entry.archiveName;
    const dir: string = ctx.filesDir + '/models/tts/' + name;
    const installed: boolean = fileExists(dir + '/tokens.txt') || fileExists(dir + '/model.onnx');
    const parts: number = entry.parts.length;
    const mb: number = Math.round(entry.sizeBytes / 1048576);
    return installed
      ? `${name}（已下载 · 约 ${mb}MB）`
      : `${name}（未下载 · 约 ${mb}MB · ${parts} 片）`;
  }

  // 解压 zip 到已存在的目录（@ohos.zlib 仅支持 .zip）。TTS/ASR 安装共用。
  static async unzip(zipPath: string, extractDir: string): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      const options: zlib.Options = {};
      zlib.decompressFile(zipPath, extractDir, options)
        .then(() => {
          resolve(true);
        })
        .catch((errData: BusinessError) => {
          hilog.error(0x0000, TAG, 'unzip failed %{public}d %{public}s',
            errData.code, errData.message);
          resolve(false);
        });
    });
  }

  // 在解压目录里定位「ASR 模型所在目录」：优先含 tokens.txt 的目录，
  // 其次含任意 .onnx 的目录；先看根，再看一层子目录（上游归档可能带顶层文件夹）。
  private static findAsrSourceDir(root: string): string | null {
    if (fileExists(root + '/tokens.txt') || ModelService.hasOnnxFile(root)) {
      return root;
    }
    try {
      const dir = fileIo.openDirSync(root);
      try {
        let entity = dir.readNext();
        while (entity !== null) {
          if (entity.isDirectory) {
            const sub: string = root + '/' + entity.name;
            if (fileExists(sub + '/tokens.txt') || ModelService.hasOnnxFile(sub)) {
              return sub;
            }
          }
          entity = dir.readNext();
        }
      } finally {
        dir.closeSync();
      }
    } catch (_) {
      // 目录不可读：视为未找到。
    }
    return null;
  }

  // 目录内是否存在 .onnx 文件。
  private static hasOnnxFile(dir: string): boolean {
    try {
      const d = fileIo.openDirSync(dir);
      try {
        let entity = d.readNext();
        while (entity !== null) {
          if (!entity.isDirectory && entity.name.endsWith('.onnx')) {
            return true;
          }
          entity = d.readNext();
        }
      } finally {
        d.closeSync();
      }
    } catch (_) {
      // ignore
    }
    return false;
  }

  // 把 srcDir 内 ASR 相关文件按**规范名**拷到 targetDir：
  // encoder.onnx / decoder.onnx / joiner.onnx / tokens.txt（跳过 .int8.onnx）。
  // 四个关键文件齐备才算成功（否则上层清理并返回失败）。
  private static async copyCanonicalAsrFiles(srcDir: string, targetDir: string): Promise<boolean> {
    const needed: string[] = ['encoder.onnx', 'decoder.onnx', 'joiner.onnx', 'tokens.txt'];
    try {
      const dir = fileIo.openDirSync(srcDir);
      try {
        let entity = dir.readNext();
        while (entity !== null) {
          if (!entity.isDirectory) {
            const canonical: string =
              ModelMirrorService.canonicalAsrName(entity.name);
            if (canonical.length > 0 && needed.indexOf(canonical) >= 0) {
              const dest: string = targetDir + '/' + canonical;
              // 同规范名的第二个候选（如 int8 之后又遇到 fp32）不覆盖已有文件：
              // canonicalAsrName 已跳过 int8，这里只是防御性判断。
              if (!fileExists(dest)) {
                await fileIo.copyFile(srcDir + '/' + entity.name, dest);
              }
            }
          }
          entity = dir.readNext();
        }
      } finally {
        dir.closeSync();
      }
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'copy asr files failed %{public}d %{public}s', e.code, e.message);
      return false;
    }
    for (const f of needed) {
      if (!fileExists(targetDir + '/' + f)) {
        hilog.error(0x0000, TAG, 'asr key file missing after install: %{public}s', f);
        return false;
      }
    }
    return true;
  }

  // 解压 ASR zip 并规范化安装到 baseDir/<name>。
  //
  // 为什么需要改写文件名：上游归档用训练期命名（encoder-epoch-99-avg-1.onnx 等），
  // 直接落盘会让识别器配置耦合上游命名；这里统一成固定四个名字，与 Dart 侧
  // ModelDownloadService.normalizeAsrFileName 口径一致（跳过 int8、优先 fp32）。
  static async installAsrZip(zipPath: string, baseDir: string, name: string): Promise<boolean> {
    const ts: number = Date.now();
    const extractDir: string = baseDir + '/_extract_' + ts;
    try {
      fileIo.mkdirSync(extractDir, true);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'mkdir extract failed %{public}d %{public}s', e.code, e.message);
      return false;
    }
    const okUnzip: boolean = await ModelService.unzip(zipPath, extractDir);
    if (!okUnzip) {
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }
    const srcDir: string | null = ModelService.findAsrSourceDir(extractDir);
    if (srcDir === null) {
      hilog.error(0x0000, TAG, 'no asr files found in zip');
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }
    const targetDir: string = baseDir + '/' + name;
    if (fileExists(targetDir)) {
      try {
        fileIo.rmdirSync(targetDir, true);
      } catch (err) {
        hilog.info(0x0000, TAG, 'rm old asr dir ignored');
      }
    }
    try {
      fileIo.mkdirSync(targetDir, true);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'mkdir target failed %{public}d %{public}s', e.code, e.message);
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }
    const installed: boolean = await ModelService.copyCanonicalAsrFiles(srcDir, targetDir);
    if (!installed) {
      try {
        fileIo.rmdirSync(targetDir, true);
      } catch (err) {
        hilog.info(0x0000, TAG, 'rollback asr dir ignored');
      }
      ModelService.cleanup(zipPath, extractDir);
      return false;
    }
    try {
      fileIo.rmdirSync(extractDir, true);
    } catch (_) {
      // 忽略清理失败
    }
    ModelService.safeUnlink(zipPath);
    return true;
  }

  // 从**国内镜像清单**下载 ASR 模型（分片 → 拼接 → MD5 → 规范化安装 → 尝试加载）。
  // 返回 true 表示模型已落盘（原生未注入时仅落盘并记录，下次启动加载）。
  static async downloadAsrModelFromMirror(
    ctx: Context,
    onProgress?: (p: MirrorProgress) => void
  ): Promise<boolean> {
    const entry: MirrorModelEntry | null = ModelMirrorService.findEntry(ctx, 'asr');
    if (entry === null || entry.parts.length === 0) {
      hilog.error(0x0000, TAG, 'mirror entry for asr not found');
      return false;
    }
    const baseDir: string = ctx.filesDir + '/models/asr';
    try {
      fileIo.mkdirSync(baseDir, true);
    } catch (_) {
      // 已存在则忽略。
    }
    const ts: number = Date.now();
    const zipPath: string = baseDir + '/_dl_' + ts + '.zip';
    const merged: string =
      await ModelMirrorService.downloadParts(entry, baseDir, zipPath, onProgress);
    if (merged.length === 0) {
      ModelService.safeUnlink(zipPath + '.merged');
      ModelService.safeUnlink(zipPath);
      return false;
    }
    const installed: boolean =
      await ModelService.installAsrZip(zipPath, baseDir, entry.archiveName);
    if (!installed) {
      return false;
    }
    const loaded: boolean = SherpaAsrService.loadModel(baseDir + '/' + entry.archiveName);
    if (!loaded) {
      hilog.info(0x0000, TAG, 'asr model on disk; native engine load deferred');
    }
    return true;
  }

  // ASR 镜像条目信息（设置页展示：体积 / 分片数 / 是否已下载）。
  static mirrorAsrInfo(ctx: Context): string {
    const entry: MirrorModelEntry | null = ModelMirrorService.findEntry(ctx, 'asr');
    if (entry === null) {
      return '镜像清单不可用';
    }
    const dir: string = ctx.filesDir + '/models/asr/' + entry.archiveName;
    const installed: boolean = SherpaAsrService.isModelDirReady(dir);
    const mb: number = Math.round(entry.sizeBytes / 1048576);
    return installed
      ? `${entry.archiveName}（已下载 · 约 ${mb}MB）`
      : `${entry.archiveName}（未下载 · 约 ${mb}MB · ${entry.parts.length} 片）`;
  }

  private static safeUnlink(path: string): void {
    try {
      if (fileExists(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_) {
      // ignore
    }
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
