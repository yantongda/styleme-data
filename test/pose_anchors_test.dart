import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/pose_template.dart';
import 'package:styleme/services/garment_keypoints.dart';
import 'package:styleme/services/pose_anchors.dart';

void main() {
  test('六个 POSE 均定义锚点：无袖 7 点 / 有袖 9 点，坐标在 0~1', () {
    expect(kPoseAnchorIds.length, kPoseTemplates.length);
    for (final PoseTemplate pose in kPoseTemplates) {
      expect(
        kPoseAnchorIds.contains(pose.id),
        isTrue,
        reason: '缺少 POSE「${pose.id}」的锚点定义',
      );

      final List<Keypoint> base = poseAnchorList(pose.id);
      final List<Keypoint> full = poseAnchorList(pose.id, withSleeves: true);
      expect(base.length, 7, reason: '${pose.id} 无袖锚点应为 7 个');
      expect(full.length, 9, reason: '${pose.id} 有袖锚点应为 9 个');

      for (final Keypoint k in full) {
        expect(k.x, greaterThanOrEqualTo(0.0), reason: '${pose.id} 锚点 x 越界');
        expect(k.x, lessThanOrEqualTo(1.0), reason: '${pose.id} 锚点 x 越界');
        expect(k.y, greaterThanOrEqualTo(0.0), reason: '${pose.id} 锚点 y 越界');
        expect(k.y, lessThanOrEqualTo(1.0), reason: '${pose.id} 锚点 y 越界');
      }

      // 前 7 点必须与无袖版完全一致（截断语义，而非重新布点）。
      for (int i = 0; i < 7; i++) {
        expect(full[i], base[i], reason: '${pose.id} 第 $i 点与无袖版不一致');
      }
    }
  });

  test('锚点顺序与 GarmentSkeleton.torsoAnchorNames 对齐（领→肩→腰→摆→袖）', () {
    for (final String id in kPoseAnchorIds) {
      final List<Keypoint> full = poseAnchorList(id, withSleeves: true);
      expect(full.length, GarmentSkeleton.torsoAnchorNames.length);

      // 领口最高（贴顶）、摆最低（贴底）——铺满画布的设计约定。
      expect(full[0].y, lessThan(0.10), reason: '$id 领口应贴顶');
      expect(full[6].y, greaterThan(0.90), reason: '$id 衣摆应贴底');
      // 肩点在领口下方、腰点在肩点下方。
      expect(full[1].y, greaterThan(full[0].y), reason: '$id 肩应低于领');
      expect(full[3].y, greaterThan(full[1].y), reason: '$id 腰应低于肩');
      // 肩点关于中轴大致对称。
      expect((full[1].x + full[2].x) / 2, closeTo(0.5, 0.02),
          reason: '$id 肩点应大致对称');
    }
  });

  test('未知 POSE 回退为正面锚点（不抛异常、长度一致）', () {
    final List<Keypoint> unknown = poseAnchorList('no_such_pose');
    final List<Keypoint> front = poseAnchorList('front');
    expect(unknown.length, front.length);
    for (int i = 0; i < unknown.length; i++) {
      expect(unknown[i], front[i]);
    }
  });
}
