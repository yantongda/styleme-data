import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/style_scale.dart';
import 'package:styleme/core/voice_commands.dart';
import 'package:styleme/models/style_profile.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/user_profile.dart';

/// 统一数据协议 + 缩放基准 + 统一语音指令表的纯函数测试。
void main() {
  group('StyleScale 缩放基准', () {
    test('屏宽分档：手机 <600 → 0.4x', () {
      expect(StyleScale.scaleForWidth(360), StyleScale.kPhoneScale);
      expect(StyleScale.scaleForWidth(599), StyleScale.kPhoneScale);
    });

    test('屏宽分档：平板 600~899 → 0.7x', () {
      expect(StyleScale.scaleForWidth(600), StyleScale.kTabletScale);
      expect(StyleScale.scaleForWidth(899), StyleScale.kTabletScale);
    });

    test('屏宽分档：试衣镜 ≥900 → 1.0x', () {
      expect(StyleScale.scaleForWidth(900), StyleScale.kMirrorScale);
      expect(StyleScale.scaleForWidth(1080), StyleScale.kMirrorScale);
    });

    test('基准尺寸换算：手机端语音按钮 120dp → 48dp', () {
      final double scaled =
          StyleScale.scaledForWidth(StyleScale.kMicButtonHeight, 360);
      expect(scaled, closeTo(48, 0.001));
    });

    test('布局分区比例合计 100%', () {
      final double total = StyleScale.kStatusBarRatio +
          StyleScale.kEffectImageRatio +
          StyleScale.kSummaryRatio +
          StyleScale.kVoiceAreaRatio +
          StyleScale.kItemBarRatio;
      expect(total, closeTo(1.0, 0.0001));
    });
  });

  group('parseVoiceCommand 统一指令表', () {
    test('确认指令', () {
      expect(parseVoiceCommand('就这套').intent, VoiceIntent.confirm);
      expect(parseVoiceCommand('满意').intent, VoiceIntent.confirm);
    });

    test('换一套', () {
      expect(parseVoiceCommand('换一套').intent, VoiceIntent.changeOutfit);
      expect(parseVoiceCommand('换一身').intent, VoiceIntent.changeOutfit);
    });

    test('单品指令（看看外套）', () {
      final VoiceCommand cmd = parseVoiceCommand('看看外套');
      expect(cmd.intent, VoiceIntent.itemCommand);
      expect(cmd.itemKeyword, '外套');
    });

    test('导航指令', () {
      expect(parseVoiceCommand('打开衣橱').intent, VoiceIntent.navigate);
      expect(parseVoiceCommand('打开衣橱').route, 'wardrobe');
      expect(parseVoiceCommand('设置').route, 'settings');
    });

    test('场合推荐', () {
      final VoiceCommand cmd = parseVoiceCommand('运动场合');
      expect(cmd.intent, VoiceIntent.recommend);
      expect(cmd.occasion, '运动');
    });

    test('推荐兜底', () {
      expect(parseVoiceCommand('今天穿什么').intent, VoiceIntent.recommend);
      expect(parseVoiceCommand('给我搭配').intent, VoiceIntent.recommend);
    });

    test('无关文本 → none', () {
      expect(parseVoiceCommand('今天天气怎么样').intent, VoiceIntent.none);
    });
  });

  group('StyleProfile 统一数据协议', () {
    UserProfile buildProfile() {
      final DateTime now = DateTime.now();
      return UserProfile(
        height: 165,
        weight: 50,
        shoulder: 38,
        bust: 86,
        waist: 66,
        hip: 92,
        skinTone: 'warm',
        stylePreferences: const <String>['通勤', '极简'],
        createdAt: now,
        updatedAt: now,
      );
    }

    test('build 由档案 + 衣橱计数构建', () {
      final StyleProfile sp = StyleProfile.build(
        profile: buildProfile(),
        wardrobeCounts: const <String, int>{
          'top': 15,
          'bottom': 12,
          'outer': 8,
        },
      );
      expect(sp.profile.height, 165);
      expect(sp.profile.skinTone, 'warm');
      expect(sp.profile.stylePreferences, contains('通勤'));
      // 臀围 92 - 胸围 86 = 6 > 5 → 梨型 pear。
      expect(sp.profile.bodyShape, 'pear');
      expect(sp.summary.totalItems, 35);
      expect(sp.summary.categories['top'], 15);
    });

    test('toJsonString / fromJsonString 往返一致', () {
      final StyleProfile sp = StyleProfile.build(
        profile: buildProfile(),
        wardrobeCounts: const <String, int>{'top': 10, 'shoes': 4},
        outfit: StyleOutfit.fromOutfit(
          Outfit(
            id: 'o1',
            items: const <OutfitItem>[
              OutfitItem(itemId: 'item_001'),
              OutfitItem(itemId: 'item_012'),
            ],
            reason: '适合约会',
            voiceText: '这套搭配很适合今天的约会',
          ),
        ),
      );
      final String json = sp.toJsonString();
      final StyleProfile decoded = StyleProfile.fromJsonString(json);
      expect(decoded.profile.height, 165);
      expect(decoded.profile.bodyShape, 'pear');
      expect(decoded.summary.totalItems, 14);
      expect(decoded.outfit, isNotNull);
      expect(decoded.outfit!.items, <String>['item_001', 'item_012']);
      expect(decoded.outfit!.voiceText, '这套搭配很适合今天的约会');
    });

    test('损坏 JSON 回退空协议，不抛异常', () {
      final StyleProfile sp = StyleProfile.fromJsonString('not a json{{');
      expect(sp.profile.height, isNull);
      expect(sp.summary.totalItems, 0);
    });
  });
}
