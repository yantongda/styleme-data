import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:styleme/core/platform/platform_profile.dart';
import 'package:styleme/services/tts_dispatcher.dart'
    show TtsOutputChannel, TtsSpeakResult;
import 'package:styleme/services/providers/asr_provider.dart';
import 'package:styleme/services/providers/capability.dart';
import 'package:styleme/services/providers/file_provider.dart';
import 'package:styleme/services/providers/permission_provider.dart';
import 'package:styleme/services/providers/provider_factory.dart';
import 'package:styleme/services/providers/tts_provider.dart';

// ---------------------------------------------------------------------------
// 测试替身
// ---------------------------------------------------------------------------

/// 可控的 ASR 实现（用于验证降级顺序）。
class FakeAsr implements AsrProvider {
  FakeAsr(this.id, {this.available = true, this.canStart = true});

  @override
  final String id;

  /// 是否可用。
  final bool available;

  /// startListening 是否成功。
  final bool canStart;

  final List<String> calls = <String>[];

  @override
  CapabilityKind get kind => CapabilityKind.offline;

  @override
  bool get isListening => false;

  @override
  Future<CapabilityAvailability> checkAvailability() async => available
      ? const CapabilityAvailability.yes()
      : const CapabilityAvailability.no('fake 不可用');

  @override
  Future<bool> initialize() async => available;

  @override
  Future<void> warmUp() async => calls.add('warmUp');

  @override
  Future<bool> startListening({required AsrResultHandler onResult}) async {
    calls.add('start');
    return canStart;
  }

  @override
  Future<bool> startContinuousListening({required AsrResultHandler onResult}) {
    calls.add('startContinuous');
    return Future<bool>.value(canStart);
  }

  @override
  Future<String> stopListening() async => '';

  @override
  Future<void> cancelListening() async => calls.add('cancel');
}

/// 可控的 TTS 实现。
class FakeTts implements TtsProvider {
  FakeTts(this.id, {this.available = true, this.spoken = true});

  @override
  final String id;

  final bool available;
  final bool spoken;

  @override
  CapabilityKind get kind => CapabilityKind.offline;

  @override
  Future<CapabilityAvailability> checkAvailability() async => available
      ? const CapabilityAvailability.yes()
      : const CapabilityAvailability.no('fake 不可用');

  @override
  Future<bool> initialize() async => available;

  @override
  Future<TtsSpeakResult> speak(String text) async => TtsSpeakResult(
        spoken: spoken,
        channel: spoken ? TtsOutputChannel.neural : TtsOutputChannel.textOnly,
        text: text,
      );

  @override
  Future<void> stop() async {}
}

PlatformProfile _profile(AppPlatform os, {bool gms = false}) =>
    PlatformProfile(os: os, hasGms: gms);

const String _harmonyProp = '''
ro.product.manufacturer=HUAWEI
ro.build.version.emui=HarmonyOS 4.0.0
ro.build.display.id=Pura70 4.0.0.126
''';

const String _emuiProp = '''
ro.product.manufacturer=HUAWEI
ro.build.version.emui=EmotionUI_12.0.0
ro.com.google.gmsversion=22.30.14
''';

const String _xiaomiProp = '''
ro.product.manufacturer=Xiaomi
ro.com.google.gmsversion=23.12.18
''';

void main() {
  // 真实后端（VoiceService → FlutterTts）构造时会注册 MethodChannel，
  // 必须先初始化测试绑定，否则断言失败。
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PlatformCapabilities.instance.overrideProfile = null;
    PlatformCapabilities.instance.reset();
    ProviderFactory.instance.reset();
    ProviderFactory.instance.profileOverride = null;
    ProviderFactory.instance.asrPolicyOverride = null;
  });

  // -------------------- 平台检测 --------------------

  group('平台检测', () {
    test('iOS 直接判定（不读 build.prop）', () {
      final PlatformProfile p = PlatformProfileDetector(
        probe: const FakePlatformProbe(),
      ).detect(target: TargetPlatform.iOS);
      expect(p.os, AppPlatform.ios);
      expect(p.isIOS, isTrue);
      expect(p.hasSystemAsr, isTrue);
      expect(p.supportsSaf, isFalse);
      expect(p.backgroundPolicy, BackgroundPolicy.strict);
    });

    test('鸿蒙：命中 HarmonyOS 特征串 → 无 GMS、无系统识别、无 SAF', () {
      final PlatformProfile p = PlatformProfileDetector(
        probe: FakePlatformProbe(files: <String, String>{
          '/system/build.prop': _harmonyProp,
        }),
      ).detect(target: TargetPlatform.android);
      expect(p.os, AppPlatform.harmony);
      expect(p.isHarmonyOS, isTrue);
      expect(p.confidence, 'high');
      expect(p.hasGms, isFalse);
      expect(p.hasSystemAsr, isFalse);
      expect(p.hasSystemTts, isFalse);
      expect(p.supportsSaf, isFalse);
      expect(p.supportsShareImport, isTrue);
      expect(p.supportsPublicDirScan, isFalse);
      expect(p.backgroundPolicy, BackgroundPolicy.veryStrict);
      expect(p.needsBatteryOptimizationGuide, isTrue);
    });

    test('华为系 EMUI（无鸿蒙串）→ 判定 Android，中置信度', () {
      final PlatformProfile p = PlatformProfileDetector(
        probe: FakePlatformProbe(files: <String, String>{
          '/system/build.prop': _emuiProp,
        }),
      ).detect(target: TargetPlatform.android);
      expect(p.os, AppPlatform.android);
      expect(p.isHarmonyOS, isFalse);
      expect(p.huaweiFamily, isTrue);
      expect(p.confidence, 'medium');
      expect(p.hasGms, isTrue);
      // 华为系系统 TTS 不稳定 → 即使被识别为 Android 也不可用
      // （2026-09-28 华为 Pura 70 Pro+「测试播报显示已发声但没听到」根因：
      // 华为系设备 build.prop 只命中 huawei/honor、未命中 harmony 时，
      // 若只看 os 会把系统 TTS 误判为可用，走 flutter_tts 静默无声）。
      expect(p.hasSystemTts, isFalse);
      // 对称：华为系系统 ASR 同样不可用（无 GMS），否则「按住说话」走
      // speech_to_text 静默失败却提示「需要麦克风权限」。
      expect(p.hasSystemAsr, isFalse);
    });

    test('标准 Android（小米 + GMS）→ SAF 与公共目录扫描可用', () {
      final PlatformProfile p = PlatformProfileDetector(
        probe: FakePlatformProbe(files: <String, String>{
          '/system/build.prop': _xiaomiProp,
        }),
      ).detect(target: TargetPlatform.android);
      expect(p.os, AppPlatform.android);
      expect(p.huaweiFamily, isFalse);
      expect(p.hasGms, isTrue);
      expect(p.supportsSaf, isTrue);
      expect(p.supportsPublicDirScan, isTrue);
      expect(p.backgroundPolicy, BackgroundPolicy.relaxed);
    });

    test('GMS 目录命中也判定为有 GMS', () {
      final PlatformProfile p = PlatformProfileDetector(
        probe: FakePlatformProbe(
          files: <String, String>{'/system/build.prop': _xiaomiProp},
          dirs: <String>{'/system/priv-app/GmsCore'},
        ),
      ).detect(target: TargetPlatform.android);
      expect(p.hasGms, isTrue);
    });

    test('兜底画像：按保守能力集处理', () {
      final PlatformProfile p = PlatformProfile.fallback(AppPlatform.harmony);
      expect(p.isHarmonyOS, isTrue);
      expect(p.hasGms, isFalse);
      expect(p.confidence, 'low');
    });
  });

  // -------------------- ASR 降级链 --------------------

  group('ASR 降级链', () {
    test('鸿蒙 → offlineOnly（系统实现被剔除）', () {
      final AsrChain chain = AsrChain.forProfile(_profile(AppPlatform.harmony));
      expect(chain.policy, AsrPolicy.offlineOnly);
      expect(chain.providers.map((AsrProvider p) => p.id),
          <String>['asr.offline', 'asr.text']);
    });

    test('标准 Android → 离线优先（离线 → 系统 → 文本）', () {
      final AsrChain chain = AsrChain.forProfile(_profile(AppPlatform.android));
      expect(chain.policy, AsrPolicy.offlineFirst);
      expect(chain.providers.map((AsrProvider p) => p.id),
          <String>['asr.offline', 'asr.system', 'asr.text']);
    });

    test('鸿蒙上系统实现直接判为不可用', () async {
      final SystemAsrProvider s =
          SystemAsrProvider(profile: _profile(AppPlatform.harmony));
      final CapabilityAvailability a = await s.checkAvailability();
      expect(a.available, isFalse);
      expect(a.reason, contains('无系统识别能力'));
    });

    test('全链路不可用 → 返回失败与完整轨迹', () async {
      final AsrChain chain = AsrChain(
        providers: <AsrProvider>[
          FakeAsr('asr.offline', available: false),
          FakeAsr('asr.system', available: false),
          const TextFallbackAsrProvider(),
        ],
        policy: AsrPolicy.offlineFirst,
      );
      final CapabilityResult<bool> r =
          await chain.startListeningChain(onResult: (String t, bool f) {});
      expect(r.ok, isFalse);
      expect(r.trail.join(' '), contains('asr.offline'));
      expect(r.trail.join(' '), contains('asr.system'));
      expect(r.error, contains('文字输入'));
    });

    test('首个可用实现胜出，后续不再尝试', () async {
      final FakeAsr first = FakeAsr('asr.offline');
      final FakeAsr second = FakeAsr('asr.system');
      final AsrChain chain = AsrChain(
        providers: <AsrProvider>[first, second, const TextFallbackAsrProvider()],
        policy: AsrPolicy.offlineFirst,
      );
      final CapabilityResult<bool> r =
          await chain.startListeningChain(onResult: (String t, bool f) {});
      expect(r.ok, isTrue);
      expect(r.usedProviderId, 'asr.offline');
      expect(first.calls, contains('start'));
      expect(second.calls, isEmpty);
    });

    test('文本兜底恒可用（永远不吞点击）', () async {
      const TextFallbackAsrProvider t = TextFallbackAsrProvider();
      expect((await t.checkAvailability()).available, isTrue);
      String got = '';
      await t.startListening(onResult: (String text, bool isFinal) {
        got = text;
      });
      expect(got, isEmpty);
    });
  });

  // -------------------- TTS 降级链 --------------------

  group('TTS 降级链', () {
    test('神经音色优先', () async {
      final TtsChain chain = TtsChain(providers: <TtsProvider>[
        FakeTts('tts.neural'),
        FakeTts('tts.system'),
        const TextOnlyTtsProvider(),
      ]);
      final CapabilityResult<TtsSpeakResult> r = await chain.speakChain('你好');
      expect(r.ok, isTrue);
      expect(r.usedProviderId, 'tts.neural');
      expect(r.value!.spoken, isTrue);
    });

    test('神经不可用 → 退到系统 TTS', () async {
      final TtsChain chain = TtsChain(providers: <TtsProvider>[
        FakeTts('tts.neural', available: false),
        FakeTts('tts.system'),
        const TextOnlyTtsProvider(),
      ]);
      final CapabilityResult<TtsSpeakResult> r = await chain.speakChain('你好');
      expect(r.usedProviderId, 'tts.system');
    });

    test('全失败 → 文字兜底（spoken=false）', () async {
      final TtsChain chain = TtsChain(providers: <TtsProvider>[
        FakeTts('tts.neural', available: false),
        FakeTts('tts.system', available: false),
        const TextOnlyTtsProvider(),
      ]);
      final CapabilityResult<TtsSpeakResult> r = await chain.speakChain('你好');
      expect(r.ok, isFalse);
      final TtsSpeakResult fallback = await chain.speak('你好');
      expect(fallback.spoken, isFalse);
      expect(fallback.channel, TtsOutputChannel.textOnly);
      expect(fallback.text, '你好');
    });

    test('空文本直接跳过播报', () async {
      final TtsChain chain = TtsChain(providers: <TtsProvider>[
        FakeTts('tts.neural'),
        const TextOnlyTtsProvider(),
      ]);
      final CapabilityResult<TtsSpeakResult> r = await chain.speakChain('   ');
      expect(r.usedProviderId, 'tts.skip');
      expect(r.value!.spoken, isFalse);
    });
  });

  // -------------------- 文件导入链 --------------------

  group('文件导入链', () {
    test('鸿蒙 → 分享导入优先，扫描/SAF 靠后', () {
      final FileProviderChain c =
          FileProviderChain.forProfile(_profile(AppPlatform.harmony));
      expect(c.providers.first.id, 'file.share');
      expect(c.providers.map((FileProvider p) => p.id).contains('file.adb'),
          isTrue);
    });

    test('标准 Android → 扫描优先，其次 SAF', () {
      final FileProviderChain c =
          FileProviderChain.forProfile(_profile(AppPlatform.android));
      expect(c.providers.first.id, 'file.scan');
      expect(c.providers[1].id, 'file.saf');
    });

    test('鸿蒙上扫描与 SAF 均判不可用', () {
      final PlatformProfile h = _profile(AppPlatform.harmony);
      expect(ScanFileProvider(profile: h).checkAvailability().available, isFalse);
      expect(SafFileProvider(profile: h).checkAvailability().available, isFalse);
      expect(ShareImportFileProvider(profile: h).checkAvailability().available,
          isTrue);
    });

    test('adb 兜底恒可用且给出指引', () async {
      const AdbPushFileProvider a = AdbPushFileProvider();
      expect(a.checkAvailability().available, isTrue);
      expect(AdbPushFileProvider.guide, contains('adb push'));
      expect(await a.pickModelFile(), isNull);
    });
  });

  // -------------------- 权限抽象 --------------------

  group('权限抽象', () {
    test('Stub 授权态：ensure 通过', () async {
      const StubPermissionProvider p = StubPermissionProvider();
      expect(await p.isGranted(PermissionKind.microphone), isTrue);
      expect(await p.check(PermissionKind.microphone),
          PermissionState.granted);
    });

    test('Stub 拒绝态：ensure 失败（验证降级分支）', () async {
      const StubPermissionProvider p =
          StubPermissionProvider(state: PermissionState.denied);
      expect(await p.isGranted(PermissionKind.microphone), isFalse);
      expect(await p.request(PermissionKind.microphone),
          PermissionState.denied);
    });

    test('平台实现委托真实后端（构造不抛异常）', () {
      final PlatformPermissionProvider p =
          PlatformPermissionProvider(profile: _profile(AppPlatform.harmony));
      expect(p.id, 'permission.platform');
    });
  });

  // -------------------- 工厂 --------------------

  group('ProviderFactory', () {
    test('鸿蒙画像 → 摘要与矩阵体现降级', () {
      ProviderFactory.instance.profileOverride =
          _profile(AppPlatform.harmony);
      final ProviderFactory f = ProviderFactory.instance;
      expect(f.asr.policy, AsrPolicy.offlineOnly);
      expect(f.file.providers.first.id, 'file.share');
      expect(f.summary(), contains('华为鸿蒙'));
      expect(f.summary(), contains('分享导入优先'));
      expect(f.availabilityMatrix()['系统语音识别'], 'degraded');
      expect(f.availabilityMatrix()['导入主通道'], 'share');
    });

    test('标准 Android 画像 → 系统能力可用', () {
      ProviderFactory.instance.profileOverride =
          _profile(AppPlatform.android, gms: true);
      final ProviderFactory f = ProviderFactory.instance;
      expect(f.asr.policy, AsrPolicy.offlineFirst);
      expect(f.summary(), contains('Android'));
      expect(f.availabilityMatrix()['系统语音识别'], 'yes');
    });

    test('策略覆盖：systemFirst 改变候选顺序', () {
      ProviderFactory.instance.profileOverride =
          _profile(AppPlatform.android, gms: true);
      ProviderFactory.instance.asrPolicyOverride = AsrPolicy.systemFirst;
      final AsrChain c = ProviderFactory.instance.asr;
      expect(c.policy, AsrPolicy.systemFirst);
      expect(c.providers.first.id, 'asr.system');
    });
  });
}
