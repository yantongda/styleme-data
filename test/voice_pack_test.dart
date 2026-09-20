import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/core/model_type.dart';
import 'package:styleme/services/model_manifest_service.dart';
import 'package:styleme/services/purchase_service.dart';
import 'package:styleme/services/voice_pack_service.dart';

/// Windows 宿主无独立 sqlite3.dll，改用系统自带的 winsqlite3.dll。
/// 该函数需为顶层/静态函数，才能被 sqflite_common_ffi 传入后台 isolate 执行。
void _ffiInit() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
}

/// 语音包系统测试：manifest 商业化字段 / composePacks 纯函数 /
/// 兑换码校验 / 试用计算 / 下载信息映射 / v17 购买记录表。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // -------------------- manifest 商业化字段 --------------------

  group('manifest voice_packs', () {
    late final Map<String, dynamic> raw;
    late final List<VoicePackManifestEntry> packs;

    setUpAll(() {
      // 测试运行目录为包根，直接读资产文件（不经 rootBundle，便于纯 dart 环境）。
      final String text =
          File('assets/models/manifest.json').readAsStringSync();
      raw = jsonDecode(text) as Map<String, dynamic>;
      packs = (raw['voice_packs'] as List<dynamic>)
          .map((dynamic e) =>
              VoicePackManifestEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    });

    test('至少 3 个包且 id 唯一', () {
      expect(packs.length, greaterThanOrEqualTo(3));
      final Set<String> ids = packs.map((VoicePackManifestEntry e) => e.id).toSet();
      expect(ids.length, packs.length);
    });

    test('必备字段齐全（id/name/sample_text）', () {
      for (final VoicePackManifestEntry e in packs) {
        expect(e.id, isNotEmpty, reason: '包 id 不能为空');
        expect(e.name, isNotEmpty, reason: '${e.id} 缺 name');
        expect(e.sampleText, isNotEmpty, reason: '${e.id} 缺 sample_text');
      }
    });

    test('默认女声：内置、免费、非付费', () {
      final VoicePackManifestEntry e = packs.firstWhere(
        (VoicePackManifestEntry x) => x.id == 'builtin-female',
      );
      expect(e.builtin, isTrue);
      expect(e.price, 0);
      expect(e.isPremium, isFalse);
      expect(e.isSponsored, isFalse);
      // 内置包必须有可用下载源（Gitee 分片或直链）。
      expect(
        e.downloadUrls.isNotEmpty || e.downloadParts.isNotEmpty,
        isTrue,
      );
    });

    test('磁性男声：付费 6 元、7 天试用、直链与实测字节数一致', () {
      final VoicePackManifestEntry e = packs.firstWhere(
        (VoicePackManifestEntry x) => x.id == 'male-magnetic',
      );
      expect(e.price, 6.0);
      expect(e.isPremium, isTrue);
      expect(e.previewDays, 7);
      // GitHub 直链实测 200（真实字节 119,159,130），防止手滑改坏。
      expect(e.sizeBytes, 119159130);
      expect(
        e.downloadUrls.any((String u) =>
            u.startsWith('https://github.com/k2-fsa/sherpa-onnx/releases')),
        isTrue,
      );
    });

    test('活泼少女：品牌赞助包（免费开放）', () {
      final VoicePackManifestEntry e = packs.firstWhere(
        (VoicePackManifestEntry x) => x.id == 'lively-girl',
      );
      expect(e.sponsor, isNotEmpty);
      expect(e.isSponsored, isTrue);
      // 赞助包 = 免费开放（price 0 且无购买门槛），sponsor 仅作署名展示。
      expect(e.price, 0);
      expect(e.isPremium, isFalse);
      expect(e.sizeBytes, 119326431);
    });

    test('系统音色：type=system、零下载', () {
      final VoicePackManifestEntry e = packs.firstWhere(
        (VoicePackManifestEntry x) => x.id == 'system-default',
      );
      expect(e.type, 'system');
      expect(e.sizeBytes, 0);
      expect(e.archiveType, 'none');
    });
  });

  // -------------------- composePacks 纯函数 --------------------

  group('composePacks（纯函数）', () {
    VoicePackManifestEntry entry(Map<String, dynamic> j) =>
        VoicePackManifestEntry.fromJson(j);

    test('免费已安装包：解锁 + 可作为当前使用', () {
      final List<VoicePack> out = VoicePackService.composePacks(
        entries: <VoicePackManifestEntry>[
          entry(<String, dynamic>{'id': 'free-1', 'name': '免费包'}),
        ],
        manifestDirs: <String, String?>{'free-1': '/data/voice_packs/free-1'},
        installedInBuiltinIds: const <String>{},
        customPacks: const <CustomPackMeta>[],
        currentId: 'free-1',
      );
      expect(out, hasLength(1));
      expect(out.first.unlocked, isTrue);
      expect(out.first.installed, isTrue);
      expect(out.first.isCurrent, isTrue);
      expect(out.first.price, 0);
    });

    test('付费包：未购买锁定，购买（unlockedIds）解锁，试用天数透传', () {
      final List<VoicePack> out = VoicePackService.composePacks(
        entries: <VoicePackManifestEntry>[
          entry(<String, dynamic>{
            'id': 'prem-1',
            'name': '付费包',
            'price': 6.0,
            'is_premium': true,
            'preview_days': 7,
          }),
        ],
        manifestDirs: const <String, String?>{'prem-1': null},
        installedInBuiltinIds: const <String>{},
        customPacks: const <CustomPackMeta>[],
        currentId: '',
        unlockedIds: const <String>{},
        trialDaysLeft: const <String, int>{'prem-1': 5},
      );
      expect(out.first.unlocked, isFalse, reason: '未购买未试用应锁定');
      expect(out.first.trialDaysLeft, 5);

      final List<VoicePack> bought = VoicePackService.composePacks(
        entries: <VoicePackManifestEntry>[
          entry(<String, dynamic>{
            'id': 'prem-1',
            'name': '付费包',
            'price': 6.0,
            'is_premium': true,
            'preview_days': 7,
          }),
        ],
        manifestDirs: const <String, String?>{'prem-1': null},
        installedInBuiltinIds: const <String>{},
        customPacks: const <CustomPackMeta>[],
        currentId: '',
        unlockedIds: const <String>{'prem-1'},
      );
      expect(bought.first.unlocked, isTrue, reason: '已购买应解锁');
    });

    test('赞助包：即使 premium 也免费解锁，sponsorName 透传', () {
      final List<VoicePack> out = VoicePackService.composePacks(
        entries: <VoicePackManifestEntry>[
          entry(<String, dynamic>{
            'id': 'spon-1',
            'name': '赞助包',
            'price': 6.0,
            'is_premium': true,
            'sponsor': '衣间时尚',
          }),
        ],
        manifestDirs: const <String, String?>{'spon-1': null},
        installedInBuiltinIds: const <String>{},
        customPacks: const <CustomPackMeta>[],
        currentId: '',
      );
      expect(out.first.sponsored, isTrue);
      expect(out.first.sponsorName, '衣间时尚');
      expect(out.first.unlocked, isTrue, reason: '赞助包免费开放');
    });

    test('系统包：无需下载目录即 installed', () {
      final List<VoicePack> out = VoicePackService.composePacks(
        entries: <VoicePackManifestEntry>[
          entry(<String, dynamic>{'id': 'system-default', 'type': 'system'}),
        ],
        manifestDirs: const <String, String?>{'system-default': null},
        installedInBuiltinIds: const <String>{},
        customPacks: const <CustomPackMeta>[],
        currentId: 'system-default',
      );
      expect(out.first.installed, isTrue);
      expect(out.first.isCurrent, isTrue);
    });

    test('自定义包：追加在末尾，incomplete 标记透传', () {
      final List<VoicePack> out = VoicePackService.composePacks(
        entries: const <VoicePackManifestEntry>[],
        manifestDirs: const <String, String?>{},
        installedInBuiltinIds: const <String>{},
        customPacks: const <CustomPackMeta>[
          CustomPackMeta(
            id: 'custom_ab12cd34',
            name: '我的音色',
            sampleText: '你好',
            dir: '/data/voice_packs/custom_ab12cd34',
            installed: true,
            incomplete: true,
            sizeMb: 100,
          ),
        ],
        currentId: '',
      );
      expect(out, hasLength(1));
      expect(out.first.isCustom, isTrue);
      expect(out.first.incomplete, isTrue);
      expect(out.first.type, 'custom');
    });
  });

  // -------------------- 兑换码 --------------------

  group('RedemptionCode', () {
    test('generate → verify 互逆', () {
      final String code = RedemptionCode.generate('male-magnetic', 'abc123');
      expect(code.startsWith('SM-MALE_MAGNETIC-'), isTrue);
      expect(RedemptionCode.verify(code), 'male-magnetic');
    });

    test('verify 容忍大小写与首尾空白', () {
      final String code = RedemptionCode.generate('lively-girl', 'AbC9');
      expect(RedemptionCode.verify('  ${code.toLowerCase()}\n'), 'lively-girl');
    });

    test('篡改校验和 / 畸形输入均拒绝', () {
      final String code = RedemptionCode.generate('male-magnetic', 'xyz789');
      // 错误校验和（sha256 前 8 位恰为 00000000 的概率可忽略）。
      expect(
        RedemptionCode.verify('SM-MALE_MAGNETIC-xyz789-00000000'),
        isNull,
      );
      // 与包不匹配的校验和（用另一包的正确码冒充）。
      final String otherCode = RedemptionCode.generate('lively-girl', 'xyz789');
      expect(RedemptionCode.verify(otherCode), isNot('male-magnetic'));
      // 段数不足 / 非 SM 前缀 / 空串。
      expect(RedemptionCode.verify('not-a-code'), isNull);
      expect(RedemptionCode.verify('SM-MALE_MAGNETIC'), isNull);
      expect(RedemptionCode.verify(''), isNull);
    });

    test('packKey / packIdFromKey 互逆', () {
      expect(RedemptionCode.packKey('male-magnetic'), 'MALE_MAGNETIC');
      expect(
        RedemptionCode.packIdFromKey(RedemptionCode.packKey('builtin-female')),
        'builtin-female',
      );
    });
  });

  // -------------------- 试用计算 --------------------

  group('VoicePackTrial 纯函数', () {
    final DateTime now = DateTime(2026, 9, 20, 12);

    test('无起点 / 天数非正 → 0 天', () {
      expect(
        VoicePackTrial.trialRemainingDays(startIso: null, totalDays: 7, now: now),
        0,
      );
      expect(
        VoicePackTrial.trialRemainingDays(
            startIso: '2026-09-19T00:00:00', totalDays: 0, now: now),
        0,
      );
    });

    test('起算 4 整天 → 剩 3 天；过期 → 0 且 isTrialActive=false', () {
      final String start =
          DateTime(2026, 9, 16, 12).toIso8601String(); // 恰好 4 天前
      expect(
        VoicePackTrial.trialRemainingDays(
            startIso: start, totalDays: 7, now: now),
        3,
      );
      expect(
        VoicePackTrial.isTrialActive(startIso: start, totalDays: 7, now: now),
        isTrue,
      );

      final String expired = DateTime(2026, 9, 1).toIso8601String();
      expect(
        VoicePackTrial.trialRemainingDays(
            startIso: expired, totalDays: 7, now: now),
        0,
      );
      expect(
        VoicePackTrial.isTrialActive(
            startIso: expired, totalDays: 7, now: now),
        isFalse,
      );
    });

    test('非法时间串按未试用处理', () {
      expect(
        VoicePackTrial.trialRemainingDays(
            startIso: 'garbage', totalDays: 7, now: now),
        0,
      );
    });
  });

  // -------------------- 下载信息映射 --------------------

  group('modelInfoFor', () {
    test('映射为 TTS 模型信息，字段透传', () {
      final VoicePackManifestEntry e = VoicePackManifestEntry.fromJson(
        <String, dynamic>{
          'id': 'male-magnetic',
          'name': '磁性男声',
          'description': '低沉沉稳的中文男声',
          'size_mb': 114,
          'download_urls': <String>['https://example.com/a.tar.bz2'],
          'size_bytes': 119159130,
          'archive_type': 'tar.bz2',
          'md5': '',
        },
      );
      final ModelInfo info = VoicePackService.modelInfoFor(e);
      expect(info.type, ModelType.tts);
      expect(info.id, 'male-magnetic');
      expect(info.fileName, 'male-magnetic.tar.bz2');
      expect(info.downloadUrls, <String>['https://example.com/a.tar.bz2']);
      expect(info.sizeBytes, 119159130);
      expect(info.archiveType, 'tar.bz2');
    });
  });

  // -------------------- DB v17 购买记录表 --------------------

  group('purchased_voice_packs（DB v17）', () {
    setUpAll(() {
      sqfliteFfiInit();
      DatabaseHelper.factoryOverride =
          createDatabaseFactoryFfi(ffiInit: _ffiInit);
      DatabaseHelper.passwordProvider =
          () async => 'unit_test_password_1234567890ABCDEF';
    });

    setUp(() async {
      // 每个用例独立临时库。
      final Directory tempDir =
          await Directory.systemTemp.createTemp('styleme_voicepack_');
      DatabaseHelper.pathProvider =
          () async => p.join(tempDir.path, kDatabaseName);
      await DatabaseHelper.instance.close();
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
    });

    test('kDatabaseVersion 已升级到 17', () {
      expect(kDatabaseVersion, 17);
    });

    test('全新建库含购买记录表', () async {
      final Database db = await DatabaseHelper.instance.database;
      final List<Map<String, Object?>> tables = await db.query(
        'sqlite_master',
        where: "type = 'table' AND name = 'purchased_voice_packs'",
      );
      expect(tables, isNotEmpty);
    });

    test('购买记录 CRUD：插入 → 查询 → 撤销', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      expect(await h.isVoicePackPurchased('male-magnetic'), isFalse);

      await h.upsertVoicePackPurchase(
        packId: 'male-magnetic',
        purchaseType: 'iap',
        orderId: 'SIM-1758349000000',
        price: 6,
      );
      expect(await h.isVoicePackPurchased('male-magnetic'), isTrue);

      final List<Map<String, Object?>> rows =
          await h.listVoicePackPurchases();
      expect(rows, hasLength(1));
      expect(rows.first['pack_id'], 'male-magnetic');
      expect(rows.first['purchase_type'], 'iap');
      expect(rows.first['order_id'], 'SIM-1758349000000');
      expect((rows.first['price'] as num).toDouble(), 6.0);
      expect(rows.first['purchase_time'], isNotNull);

      expect(await h.revokeVoicePackPurchase('male-magnetic'), isTrue);
      expect(await h.isVoicePackPurchased('male-magnetic'), isFalse);
    });

    test('同包重复购买按 replace 语义更新（purchase_type 可从 iap 变 redeem）',
        () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      await h.upsertVoicePackPurchase(
        packId: 'male-magnetic',
        purchaseType: 'iap',
        orderId: 'SIM-A',
        price: 6,
      );
      await h.upsertVoicePackPurchase(
        packId: 'male-magnetic',
        purchaseType: 'redeem',
        orderId: 'SM-MALE_MAGNETIC-a1-00000000',
        price: 0,
      );
      final List<Map<String, Object?>> rows =
          await h.listVoicePackPurchases();
      expect(rows, hasLength(1), reason: 'UNIQUE(pack_id) + replace');
      expect(rows.first['purchase_type'], 'redeem');
    });

    test('多包记录独立存放，撤销互不影响', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      await h.upsertVoicePackPurchase(
          packId: 'male-magnetic', purchaseType: 'iap', price: 6);
      await h.upsertVoicePackPurchase(
          packId: 'lively-girl', purchaseType: 'redeem');
      expect(await h.isVoicePackPurchased('male-magnetic'), isTrue);
      expect(await h.isVoicePackPurchased('lively-girl'), isTrue);
      expect(await h.isVoicePackPurchased('builtin-female'), isFalse);

      await h.revokeVoicePackPurchase('male-magnetic');
      expect(await h.isVoicePackPurchased('male-magnetic'), isFalse);
      expect(await h.isVoicePackPurchased('lively-girl'), isTrue);
    });
  });
}
