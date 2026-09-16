import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:styleme/core/personalization_model.dart';
import 'package:styleme/core/personalization_service.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/wardrobe_item.dart';

/// 端侧个性化服务测试：样本收集 / 特征提取 / 训练 / 重排 / 自动训练条件。
void main() {
  late Directory tempRoot;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempRoot = await Directory.systemTemp.createTemp('styleme_personal_');
    PersonalizationService.baseDirOverride = () async => tempRoot;
    await PersonalizationService.instance.init();
  });

  setUp(() async {
    await PersonalizationService.instance.reset();
  });

  tearDownAll(() async {
    await PersonalizationService.instance.reset();
    PersonalizationService.baseDirOverride = null;
    if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
  });

  WardrobeItem make(String id, String category, String sub) {
    return WardrobeItem.create(
      name: '$category$sub',
      category: category,
      subcategory: sub,
      color: '白色',
    );
  }

  test('反馈收集：接受/拒绝/替换 增加样本并落盘', () async {
    final PersonalizationService s = PersonalizationService.instance;
    expect(s.sampleCount, 0);

    final WardrobeItem top = make('t1', 'top', 'tshirt');
    await s.recordAccept(<WardrobeItem>[top], '通勤');
    await s.recordReject(<WardrobeItem>[top], '运动');
    await s.recordReplace(
      make('old', 'bottom', 'jeans'),
      make('new', 'bottom', 'trousers'),
      '通勤',
    );

    expect(s.sampleCount, 4); // 1 + 1 + 2
    // 落盘校验。
    final File f = File(p.join(tempRoot.path, 'personalization', 'samples.json'));
    expect(await f.exists(), isTrue);
    expect(await f.length(), greaterThan(0));
  });

  test('特征提取：48 维且 one-hot 正确', () {
    final List<double> f = extractItemFeatures(
      WardrobeItem.create(
        name: '蓝T',
        category: 'top',
        subcategory: 'tshirt',
        color: '蓝色',
        season: 'summer',
        fit: 'slim',
        pattern: 'solid',
        material: '棉',
      ).copyWith(wearCount: 10),
      '运动',
    );
    expect(f, hasLength(PersonalizationModel.inputDim));
    expect(f[0], 1); // top one-hot
    expect(f[5 + 16], 1); // 蓝色（kColorMap 索引 16）
    expect(f[26], 1); // summer
    expect(f[30], 1); // slim
    expect(f[34], 1); // solid
    expect(f[44], 1); // 运动场合匹配
    expect(f[47], closeTo(0.2, 1e-6)); // wearCount 10/50
  });

  test('训练后模型就绪、模型文件落盘、lastTrainedAt 更新', () async {
    final PersonalizationService s = PersonalizationService.instance;
    for (int i = 0; i < 10; i++) {
      await s.recordAccept(<WardrobeItem>[make('a$i', 'top', 'tshirt')], '通勤');
      await s.recordReject(<WardrobeItem>[make('b$i', 'shoes', 'sneakers')], '通勤');
    }
    expect(s.isModelReady, isFalse);

    final bool trained = await s.trainNow();
    expect(trained, isTrue);
    expect(s.isModelReady, isTrue);
    expect(s.lastTrainedAt, isNotNull);
    expect(s.isTraining, isFalse);
    // 模型落盘。
    final File mf = File(p.join(tempRoot.path, 'personalization', 'model.json'));
    expect(await mf.exists(), isTrue);
  });

  test('重排：用户反馈后排序变化（接受组排前）', () async {
    final PersonalizationService s = PersonalizationService.instance;
    // 单品 A（上衣）反复被接受，单品 B（鞋）反复被拒绝。
    final WardrobeItem liked = make('liked', 'top', 'tshirt');
    final WardrobeItem disliked = make('disliked', 'shoes', 'sneakers');
    for (int i = 0; i < 8; i++) {
      await s.recordAccept(<WardrobeItem>[liked], '通勤');
      await s.recordReject(<WardrobeItem>[disliked], '通勤');
    }
    await s.trainNow();

    final List<Outfit> outfits = <Outfit>[
      Outfit(
        id: 'o_disliked',
        items: <OutfitItem>[
          OutfitItem(itemId: disliked.id, item: disliked),
        ],
        reason: '不被喜欢',
        voiceText: 'a',
      ),
      Outfit(
        id: 'o_liked',
        items: <OutfitItem>[
          OutfitItem(itemId: liked.id, item: liked),
        ],
        reason: '被喜欢',
        voiceText: 'b',
      ),
    ];
    final List<Outfit> ranked = s.rerank(outfits, '通勤');
    expect(ranked.first.id, 'o_liked',
        reason: '训练后被接受的单品所在组合应排前');
  });

  test('重排：模型未就绪时原样返回（顺序不变）', () async {
    final PersonalizationService s = PersonalizationService.instance;
    final List<Outfit> outfits = <Outfit>[
      Outfit(
          id: 'x',
          items: <OutfitItem>[
            OutfitItem(itemId: 'w', item: make('w', 'top', 'tshirt')),
          ],
          reason: 'r',
          voiceText: 'v'),
      Outfit(
          id: 'y',
          items: <OutfitItem>[
            OutfitItem(itemId: 'w2', item: make('w2', 'shoes', 'sneakers')),
          ],
          reason: 'r2',
          voiceText: 'v2'),
    ];
    expect(s.isModelReady, isFalse);
    expect(s.rerank(outfits, '通勤').map((Outfit o) => o.id).toList(),
        <String>['x', 'y']);
  });

  test('自动训练条件：样本不足返回 false；满足样本数后（电池未知放行）为 true', () async {
    final PersonalizationService s = PersonalizationService.instance;
    expect(await s.autoTrainConditionsMet(background: true), isFalse);

    for (int i = 0; i < 10; i++) {
      await s.recordAccept(<WardrobeItem>[make('c$i', 'top', 'tshirt')], '通勤');
      await s.recordReject(<WardrobeItem>[make('d$i', 'bottom', 'jeans')], '通勤');
    }
    expect(s.sampleCount, 20);
    // 宿主测试环境无电池信息（未知）→ 放行；已去除后台限制，idle/后台均可触发。
    expect(await s.autoTrainConditionsMet(background: false), isTrue);
    expect(await s.autoTrainConditionsMet(background: true), isTrue);
  });

  test('maybeAutoTrain：满足条件时自动训练（隔离执行，不阻塞）', () async {
    final PersonalizationService s = PersonalizationService.instance;
    for (int i = 0; i < 10; i++) {
      await s.recordAccept(<WardrobeItem>[make('e$i', 'top', 'tshirt')], '日常');
      await s.recordReject(<WardrobeItem>[make('f$i', 'shoes', 'sneakers')], '日常');
    }
    final bool trained = await s.maybeAutoTrain();
    expect(trained, isTrue);
    expect(s.isModelReady, isTrue);
    expect(s.lastAutoTrainGatePassed, isTrue);
  });

  test('重置：清空样本与模型文件', () async {
    final PersonalizationService s = PersonalizationService.instance;
    await s.recordAccept(<WardrobeItem>[make('r1', 'top', 'tshirt')], '通勤');
    await s.recordReject(<WardrobeItem>[make('r2', 'shoes', 'sneakers')], '通勤');
    final bool trained = await s.trainNow();
    expect(trained, isTrue);
    expect(s.sampleCount, 2);
    expect(s.isModelReady, isTrue);

    await s.reset();
    expect(s.sampleCount, 0);
    expect(s.isModelReady, isFalse);
    expect(s.lastTrainedAt, isNull);
    final File f = File(p.join(tempRoot.path, 'personalization', 'samples.json'));
    expect(await f.exists(), isFalse);
  });
}
