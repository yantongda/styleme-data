// [API 12+] 模型国内镜像服务测试骨架（hypium）
//
// 运行：DevEco / 云端流水线 `hvigor test`（需 @ohos/hypium 依赖）。
// 覆盖「纯逻辑」部分（可在无网络、无原生库时跑通）：
//   - parseEntries：合法清单解析、缺字段条目丢弃、坏 JSON 不抛异常
//   - planParts：已完成分片跳过，未完成/大小不符的分片需要下载
//   - toHex：MD5 摘要十六进制转换
//   - loadEntries：rawfile 清单可读，且字段与 Gitee 镜像一致（分片数/总字节/MD5 长度）
//
// 需真机 + 网络的集成测试（默认注释，避免无网环境失败）：
//   - downloadParts 真实下载 5 个分片 → 拼接 → MD5 校验通过 → zip 可解压出 model.onnx
//
// 注意：loadEntries 依赖 Context（rawfile 与沙盒），须作为「设备测试（Device Test）」
// 运行；LocalUnitTest（主机侧）无 AbilityContext，请只跑纯函数用例。
import { describe, it, expect } from '@ohos/hypium';
import { common } from '@kit.AbilityKit';
import { MirrorModelEntry, ModelMirrorService } from '../../../main/ets/service/ModelMirrorService';
import { ModelService } from '../../../main/ets/service/ModelService';

// 与 rawfile/models_manifest.json 对应的一小段清单（用于纯函数用例）。
const SAMPLE: string = '{"version":"test","models":[' +
  '{"id":"tts","display_name":"TTS","archive_name":"m","key_files":["tokens.txt",' +
  '"model.onnx"],"size_bytes":100,"md5":"aa","parts":["u1","u2","u3"],' +
  '"part_sizes":[40,40,20]},' +
  '{"id":"","parts":["x"]},' +          // 缺 id -> 丢弃
  '{"id":"no_parts","parts":[]}' +      // 空 parts -> 丢弃
  ']}';

export default function modelMirrorTest(): void {
  describe('ModelMirrorService', () => {
    it('parseEntries 解析合法条目', 0, () => {
      const entries: MirrorModelEntry[] = ModelMirrorService.parseEntries(SAMPLE);
      expect(entries.length).assertEquals(1);
      expect(entries[0].id).assertEquals('tts');
      expect(entries[0].parts.length).assertEquals(3);
      expect(entries[0].partSizes.length).assertEquals(3);
      expect(entries[0].sizeBytes).assertEquals(100);
      expect(entries[0].keyFiles.length).assertEquals(2);
    });

    it('parseEntries 丢弃缺 id / 空 parts 的条目（不抛异常）', 0, () => {
      const entries: MirrorModelEntry[] = ModelMirrorService.parseEntries(SAMPLE);
      for (const e of entries) {
        expect(e.id.length > 0).assertTrue();
        expect(e.parts.length > 0).assertTrue();
      }
    });

    it('parseEntries 面对坏 JSON 返回空数组而不抛', 0, () => {
      expect(ModelMirrorService.parseEntries('{not json').length).assertEquals(0);
      expect(ModelMirrorService.parseEntries('').length).assertEquals(0);
    });

    it('planParts：全部未下载 -> 所有分片都要下', 0, () => {
      const entry: MirrorModelEntry =
        ModelMirrorService.parseEntries(SAMPLE)[0];
      const need: number[] = ModelMirrorService.planParts(entry, [0, 0, 0]);
      expect(need.length).assertEquals(3);
      expect(need[0]).assertEquals(0);
      expect(need[2]).assertEquals(2);
    });

    it('planParts：已完成的分片跳过（不产生请求）', 0, () => {
      const entry: MirrorModelEntry =
        ModelMirrorService.parseEntries(SAMPLE)[0];
      // 第 1、2 片大小等于声明值 -> 跳过；第 3 片缺失 -> 需要下载。
      const need: number[] = ModelMirrorService.planParts(entry, [40, 40, 0]);
      expect(need.length).assertEquals(1);
      expect(need[0]).assertEquals(2);
    });

    it('planParts：大小不符（如被 Range 追加破坏）视为未完成', 0, () => {
      const entry: MirrorModelEntry =
        ModelMirrorService.parseEntries(SAMPLE)[0];
      const need: number[] = ModelMirrorService.planParts(entry, [80, 40, 20]);
      expect(need.length).assertEquals(1);
      expect(need[0]).assertEquals(0);
    });

    it('toHex 输出小写两位十六进制', 0, () => {
      const bytes: Uint8Array = new Uint8Array([0, 15, 16, 171, 255]);
      expect(ModelMirrorService.toHex(bytes)).assertEquals('000f10abff');
    });

    it('loadEntries 读取 rawfile 清单且与 Gitee 镜像一致', 0, () => {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const entries: MirrorModelEntry[] = ModelMirrorService.loadEntries(ctx);
      expect(entries.length >= 1).assertTrue();
      const tts: MirrorModelEntry | null = ModelMirrorService.findEntry(ctx, 'tts');
      expect(tts !== null).assertTrue();
      const entry: MirrorModelEntry = tts as MirrorModelEntry;
      // 5 个 zip 分片（Gitee 单文件限 100MB，且其 CDN 不支持 Range，故按片重试）。
      expect(entry.parts.length).assertEquals(5);
      expect(entry.partSizes.length).assertEquals(5);
      expect(entry.sizeBytes).assertEquals(117134735);
      expect(entry.md5.length).assertEquals(32);
      // 分片大小之和必须等于总字节数（进度与「跳过已完成片」都依赖它）。
      let sum: number = 0;
      for (const s of entry.partSizes) {
        sum += s;
      }
      expect(sum).assertEquals(entry.sizeBytes);
      // 地址必须是可达的国内镜像（Gitee），而不是不可达的 GitHub。
      expect(entry.parts[0].indexOf('gitee.com') >= 0).assertTrue();
    });

    it('mirrorTtsInfo 未下载时给出体积与分片数', 0, () => {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const info: string = ModelService.mirrorTtsInfo(ctx);
      expect(info.length > 0).assertTrue();
    });

    // ---- 真机 + 网络集成测试（默认注释：无网/无设备时不应失败）----
    // it('downloadParts 真实下载 5 片并 MD5 通过', 0, async () => {
    //   const ctx = getContext(this) as common.UIAbilityContext;
    //   const entry = ModelMirrorService.findEntry(ctx, 'tts') as MirrorModelEntry;
    //   const baseDir = ctx.filesDir + '/models/tts';
    //   const zipPath = baseDir + '/_test_dl.zip';
    //   const out = await ModelMirrorService.downloadParts(entry, baseDir, zipPath,
    //     (p: MirrorProgress) => {});
    //   expect(out.length > 0).assertTrue();          // 拼接 + MD5 均通过
    //   const ok = await ModelService.installZip(zipPath, baseDir, 'tts_test');
    //   expect(ok).assertTrue();                      // zip 可解压且含 model.onnx
    // });
  });
}
