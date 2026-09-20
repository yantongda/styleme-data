// [API 12+] 模型国内镜像：分片下载 → 拼接 → MD5 校验 → 交给调用方解压
//
// 为什么需要本服务（与 Flutter 侧 docs/model_mirror.md 同源）：
//   1. 上游模型只发布在 GitHub Releases，大陆不可达；公共 gh-proxy 实测不可用。
//      → 自建 Gitee 镜像（gitee.com/yan-tongda/styleme-models 发行版 models-v1）。
//   2. Gitee 发行版附件**单文件上限 100MB**，且其附件 CDN **不支持 Range**
//      （带 Range 仍返回 200 全量），单文件内无法续传。
//      → 归档按 <=26MB 分片：既绕过上限，又把重试粒度降到单片。
//   3. **@ohos.zlib 只支持 .zip**（tar/tar.bz2/gzip 均不支持），
//      因此 OHOS 侧使用与 Flutter 侧并列发布的 zip 变体分片。
//
// 关键实现选择（都有明确理由）：
//   - **增量落盘**：dataReceive 里直接 writeSync 到文件，不在内存累积分片。
//     旧实现把所有 ArrayBuffer 存进数组再整体拼一份，110MB 模型会占 >=2 倍内存，
//     低端机必然 OOM。
//   - **不发 Range**：Gitee CDN 忽略 Range（返回 200 全量）会让「续传」变成
//     「追加一份完整数据」→ 分片内容损坏。因此未完成的分片一律整片重下（<=26MB），
//     已完成的分片按 part_sizes 跳过，不再发请求。
//   - **MD5 流式校验**：cryptoFramework 分块 update，避免整包读入内存。
//
// 零网络红线：仅在清单存在且 parts 非空时才发起请求；清单缺失时不做任何下载。
import { Context } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

const TAG: string = 'StyleMeMirror';
const READ_CHUNK: number = 1 << 20; // 1MB 读写块

// 单个模型条目（与 rawfile/models_manifest.json 的字段一一对应）。
export interface MirrorModelEntry {
  id: string;
  displayName: string;
  archiveName: string;
  keyFiles: string[];
  sizeBytes: number;
  md5: string;
  parts: string[];
  partSizes: number[];
}

// 下载进度（received/total 为整个模型口径，partIndex 从 1 开始）。
export interface MirrorProgress {
  received: number;
  total: number;
  partIndex: number;
  partCount: number;
}

// rawfile 读取失败时的兜底清单（保证「清单文件被误删」也能下载 TTS / ASR）。
const FALLBACK_TTS_PARTS: string = '[' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-vits-zh-ll-ohos.zip.001",' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-vits-zh-ll-ohos.zip.002",' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-vits-zh-ll-ohos.zip.003",' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-vits-zh-ll-ohos.zip.004",' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-vits-zh-ll-ohos.zip.005"]';

const FALLBACK_ASR_PARTS: string = '[' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23-ohos.zip.001",' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23-ohos.zip.002",' +
  '"https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23-ohos.zip.003"]';

const FALLBACK_MANIFEST: string = '{"version":"fallback","models":[' +
  '{"id":"tts","display_name":"TTS","archive_name":"sherpa-onnx-vits-zh-ll",' +
  '"key_files":["tokens.txt","model.onnx"],"size_bytes":117134735,"size_mb":112,' +
  '"md5":"9da2a21743634af0fc616d2fa3524d47","parts":' + FALLBACK_TTS_PARTS + ',' +
  '"part_sizes":[27262976,27262976,27262976,27262976,8082831]},' +
  '{"id":"asr","display_name":"ASR","archive_name":"sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23",' +
  '"key_files":["tokens.txt","encoder.onnx","decoder.onnx","joiner.onnx"],' +
  '"size_bytes":72116633,"size_mb":69,"md5":"feaaf846b98231c2fb5a22cf9aa89cee",' +
  '"parts":' + FALLBACK_ASR_PARTS + ',' +
  '"part_sizes":[27262976,27262976,17590681]}]}';

export class ModelMirrorService {
  private static cache: MirrorModelEntry[] | null = null;

  // ---------------- 纯函数（可在 ohosTest 中直接断言） ----------------

  // 解析清单 JSON → 条目列表。字段缺失/类型不符的条目会被丢弃（不抛异常）。
  static parseEntries(json: string): MirrorModelEntry[] {
    const out: MirrorModelEntry[] = [];
    try {
      const root: Record<string, Object> = JSON.parse(json) as Record<string, Object>;
      const rawModels: Object = root.models as Object;
      if (!Array.isArray(rawModels)) {
        return out;
      }
      const list: Object[] = rawModels as Object[];
      for (const item of list) {
        const m: Record<string, Object> = item as Record<string, Object>;
        const id: string = typeof m.id === 'string' ? m.id as string : '';
        const parts: string[] = ModelMirrorService.toStringArray(m.parts);
        if (id.length === 0 || parts.length === 0) {
          continue;
        }
        out.push({
          id: id,
          displayName: typeof m.display_name === 'string' ? m.display_name as string : id,
          archiveName: typeof m.archive_name === 'string' ? m.archive_name as string : id,
          keyFiles: ModelMirrorService.toStringArray(m.key_files),
          sizeBytes: typeof m.size_bytes === 'number' ? m.size_bytes as number : 0,
          md5: typeof m.md5 === 'string' ? m.md5 as string : '',
          parts: parts,
          partSizes: ModelMirrorService.toNumberArray(m.part_sizes)
        });
      }
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'parse manifest failed %{public}s', e.message);
    }
    return out;
  }

  // 需要下载的分片下标：已完整（存在且大小等于声明值）的跳过，其余下载。
  // existingSizes[i] 为本地分片当前字节数（不存在传 0）。
  static planParts(entry: MirrorModelEntry, existingSizes: number[]): number[] {
    const need: number[] = [];
    for (let i = 0; i < entry.parts.length; i++) {
      const want: number = i < entry.partSizes.length ? entry.partSizes[i] : -1;
      const have: number = i < existingSizes.length ? existingSizes[i] : 0;
      if (want > 0 && have === want) {
        continue; // 已完成，跳过（不产生请求）
      }
      need.push(i); // 未下载或大小不符（含被 Range 破坏的情况）→ 整片重下
    }
    return need;
  }

  // 字节数组 → 小写十六进制（MD5 摘要展示用）。
  static toHex(bytes: Uint8Array): string {
    let s: string = '';
    for (let i = 0; i < bytes.length; i++) {
      const h: string = bytes[i].toString(16);
      s += h.length === 1 ? '0' + h : h;
    }
    return s;
  }

  // 归档内 ASR 文件名 → 规范名（encoder.onnx / decoder.onnx / joiner.onnx / tokens.txt）。
  // 返回 '' 表示该文件不参与安装。
  //
  // 与 Dart 侧 ModelDownloadService.normalizeAsrFileName 口径一致：**跳过 .int8.onnx**
  // （优先 float32 版本，兼容性最好），并按关键字匹配 epoch 命名（如
  // encoder-epoch-99-avg-1.onnx）。这样原生识别器只需固定路径，无需感知上游命名。
  static canonicalAsrName(fileName: string): string {
    const slash: number = fileName.lastIndexOf('/');
    const base: string = (slash >= 0 ? fileName.substring(slash + 1) : fileName).toLowerCase();
    if (base === 'tokens.txt') {
      return 'tokens.txt';
    }
    if (base.endsWith('.onnx') && base.indexOf('.int8.onnx') < 0) {
      if (base.indexOf('encoder') >= 0) {
        return 'encoder.onnx';
      }
      if (base.indexOf('decoder') >= 0) {
        return 'decoder.onnx';
      }
      if (base.indexOf('joiner') >= 0) {
        return 'joiner.onnx';
      }
    }
    return '';
  }

  // 16-bit 小端 PCM（ArrayBuffer）→ Float32 归一化样本（[-1, 1)）。
  // 麦克风采集（AudioCapturer, SAMPLE_FORMAT_S16LE）与 sherpa-onnx 的
  // acceptWaveform 之间的必要转换；纯函数，便于单测。
  static int16ToFloat32(buffer: ArrayBuffer): Float32Array {
    const view: DataView = new DataView(buffer);
    const count: number = Math.floor(buffer.byteLength / 2);
    const out: Float32Array = new Float32Array(count);
    for (let i = 0; i < count; i++) {
      out[i] = view.getInt16(i * 2, true) / 32768.0;
    }
    return out;
  }

  private static toStringArray(value: Object): string[] {
    const out: string[] = [];
    if (!Array.isArray(value)) {
      return out;
    }
    const list: Object[] = value as Object[];
    for (const v of list) {
      if (typeof v === 'string' && (v as string).length > 0) {
        out.push(v as string);
      }
    }
    return out;
  }

  private static toNumberArray(value: Object): number[] {
    const out: number[] = [];
    if (!Array.isArray(value)) {
      return out;
    }
    const list: Object[] = value as Object[];
    for (const v of list) {
      out.push(typeof v === 'number' ? v as number : 0);
    }
    return out;
  }

  // ---------------- 清单加载 ----------------

  // 读取 rawfile/models_manifest.json；失败则用内置兜底清单（仍可下载 TTS）。
  static loadEntries(ctx: Context): MirrorModelEntry[] {
    if (ModelMirrorService.cache !== null) {
      return ModelMirrorService.cache as MirrorModelEntry[];
    }
    let json: string = '';
    try {
      const bytes: Uint8Array =
        ctx.resourceManager.getRawFileContentSync('models_manifest.json');
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      json = decoder.decodeToString(bytes);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'read rawfile manifest failed, use fallback %{public}s', e.message);
      json = FALLBACK_MANIFEST;
    }
    let entries: MirrorModelEntry[] = ModelMirrorService.parseEntries(json);
    if (entries.length === 0) {
      entries = ModelMirrorService.parseEntries(FALLBACK_MANIFEST);
    }
    ModelMirrorService.cache = entries;
    return entries;
  }

  static findEntry(ctx: Context, id: string): MirrorModelEntry | null {
    const entries: MirrorModelEntry[] = ModelMirrorService.loadEntries(ctx);
    for (const e of entries) {
      if (e.id === id) {
        return e;
      }
    }
    return null;
  }

  // ---------------- 分片下载 ----------------

  // 下载清单条目的全部分片到 destDir，返回拼接并校验通过的 zip 路径；失败返回 ''。
  // destZipPath 形如 <baseDir>/_dl_<ts>.zip，分片为 <destZipPath>.p0/.p1...
  static async downloadParts(
    entry: MirrorModelEntry,
    destDir: string,
    destZipPath: string,
    onProgress?: (p: MirrorProgress) => void
  ): Promise<string> {
    if (entry.parts.length === 0) {
      return '';
    }
    try {
      fileIo.mkdirSync(destDir, true);
    } catch (_) {
      // 已存在则忽略
    }

    const partPaths: string[] = [];
    for (let i = 0; i < entry.parts.length; i++) {
      partPaths.push(destZipPath + '.p' + i);
    }
    const existing: number[] = [];
    for (const p of partPaths) {
      existing.push(ModelMirrorService.fileSize(p));
    }
    const need: number[] = ModelMirrorService.planParts(entry, existing);

    // 计算已完成分片字节数（进度用）。
    let doneBytes: number = 0;
    for (let i = 0; i < partPaths.length; i++) {
      if (need.indexOf(i) < 0) {
        doneBytes += existing[i];
      } else {
        // 未完成：清掉半截文件，整片重下（Gitee 忽略 Range，不能续写）。
        try {
          if (existing[i] > 0) {
            fileIo.unlinkSync(partPaths[i]);
          }
        } catch (_) {
          // ignore
        }
      }
    }

    for (const idx of need) {
      const url: string = entry.parts[idx];
      const partPath: string = partPaths[idx];
      const base: number = doneBytes;
      const ok: boolean = await ModelMirrorService.downloadOnePart(
        url, partPath, (delta: number): void => {
          if (onProgress !== undefined) {
            onProgress({
              received: base + delta,
              total: entry.sizeBytes,
              partIndex: idx + 1,
              partCount: entry.parts.length
            });
          }
        });
      if (!ok) {
        hilog.error(0x0000, TAG, 'part %{public}d/%{public}d failed',
          idx + 1, entry.parts.length);
        return '';
      }
      doneBytes += ModelMirrorService.fileSize(partPath);
    }

    // 拼接为单个 zip（仍走临时文件，最后才改名，避免半成品被当成成品）。
    const merged: string = destZipPath + '.merged';
    if (!await ModelMirrorService.concatParts(partPaths, merged)) {
      return '';
    }

    // MD5 校验（清单给了才校验；流式计算）。
    if (entry.md5.length > 0) {
      const actual: string = await ModelMirrorService.md5Of(merged);
      if (actual.toLowerCase() !== entry.md5.toLowerCase()) {
        hilog.error(0x0000, TAG, 'md5 mismatch actual=%{public}s expect=%{public}s',
          actual, entry.md5);
        ModelMirrorService.safeUnlink(merged);
        return '';
      }
      hilog.info(0x0000, TAG, 'md5 ok %{public}s', actual);
    }

    try {
      ModelMirrorService.safeUnlink(destZipPath);
      fileIo.renameSync(merged, destZipPath);
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'rename merged failed %{public}d %{public}s', e.code, e.message);
      ModelMirrorService.safeUnlink(merged);
      return '';
    }
    // 分片已并入 zip，清理掉。
    for (const p of partPaths) {
      ModelMirrorService.safeUnlink(p);
    }
    return destZipPath;
  }

  // 单分片流式下载：dataReceive 直接落盘（不驻留内存）；dataEnd 视为完成。
  private static downloadOnePart(
    url: string,
    partPath: string,
    onDelta: (delta: number) => void
  ): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      const req: http.HttpRequest = http.createHttp();
      let fd: number = -1;
      let settled: boolean = false;
      const finish = (ok: boolean): void => {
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
          req.destroy();
        } catch (_) {
          // ignore
        }
        resolve(ok);
      };

      try {
        fd = fileIo.openSync(partPath,
          fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
      } catch (err) {
        const e = err as BusinessError;
        hilog.error(0x0000, TAG, 'open part failed %{public}d %{public}s', e.code, e.message);
        finish(false);
        return;
      }

      req.on('dataReceive', (data: ArrayBuffer) => {
        if (fd < 0) {
          return;
        }
        try {
          fileIo.writeSync(fd, data); // 增量落盘：内存占用与分片大小无关
          onDelta(data.byteLength);
        } catch (err) {
          const e = err as BusinessError;
          hilog.error(0x0000, TAG, 'write part failed %{public}d %{public}s', e.code, e.message);
          finish(false);
        }
      });
      req.on('dataEnd', () => {
        finish(true);
      });

      req.requestInStream(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 30000,
        readTimeout: 900000,
        usingCache: false
      }).then((code: number) => {
        // 200/206 均视为可接受（本实现不发 Range，正常为 200）。
        if (code !== http.ResponseCode.OK && code !== http.ResponseCode.PARTIAL_CONTENT) {
          hilog.error(0x0000, TAG, 'part http code %{public}d', code);
          finish(false);
        }
      }).catch((err: BusinessError) => {
        hilog.error(0x0000, TAG, 'part request failed %{public}d %{public}s', err.code, err.message);
        finish(false);
      });
    });
  }

  // 顺序拼接分片到 destPath（1MB 块流式读写，避免整包驻留内存）。
  private static async concatParts(partPaths: string[], destPath: string): Promise<boolean> {
    let outFd: number = -1;
    try {
      outFd = fileIo.openSync(destPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
      const buf: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
      for (const p of partPaths) {
        const inFd: number = fileIo.openSync(p, fileIo.OpenMode.READ_ONLY);
        try {
          while (true) {
            const n: number = fileIo.readSync(inFd, buf);
            if (n <= 0) {
              break;
            }
            fileIo.writeSync(outFd, n === buf.byteLength ? buf : buf.slice(0, n));
          }
        } finally {
          fileIo.closeSync(inFd);
        }
      }
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'concat failed %{public}d %{public}s', e.code, e.message);
      return false;
    } finally {
      if (outFd >= 0) {
        try {
          fileIo.closeSync(outFd);
        } catch (_) {
          // ignore
        }
      }
    }
  }

  // 流式 MD5（分块 update），用于拼接后完整性校验。
  private static async md5Of(path: string): Promise<string> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('MD5');
    const fd: number = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const buf: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
      while (true) {
        const n: number = fileIo.readSync(fd, buf);
        if (n <= 0) {
          break;
        }
        const chunk: ArrayBuffer = n === buf.byteLength ? buf : buf.slice(0, n);
        const blob: cryptoFramework.DataBlob = { data: new Uint8Array(chunk) };
        await md.update(blob);
      }
      const digest: cryptoFramework.DataBlob = await md.digest();
      return ModelMirrorService.toHex(new Uint8Array(digest.data));
    } finally {
      try {
        fileIo.closeSync(fd);
      } catch (_) {
        // ignore
      }
    }
  }

  private static fileSize(path: string): number {
    try {
      if (!fileIo.accessSync(path)) {
        return 0;
      }
      return fileIo.statSync(path).size;
    } catch (_) {
      return 0;
    }
  }

  private static safeUnlink(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_) {
      // ignore
    }
  }
}
