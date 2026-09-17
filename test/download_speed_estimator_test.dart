import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/download_speed_estimator.dart';
import 'package:styleme/services/model_download_service.dart';

/// 下载速度 / 剩余时间估算与文案格式化测试（**纯逻辑、时间注入**）。
///
/// 时间全部由测试注入，因此不存在「等真实秒表」的不稳定用例。
void main() {
  DateTime t0() => DateTime(2026, 9, 16, 22, 0, 0);

  group('采样与节流', () {
    test('无采样 → 速度 0、剩余 0', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      expect(e.speedBps, 0);
      expect(e.etaSeconds, 0);
      expect(e.sampleCount, 0);
    });

    test('仅 1 个采样（无法求差）→ 速度 0', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(1000, 10000, at: t0());
      expect(e.speedBps, 0);
      expect(e.etaSeconds, 0);
    });

    test('两次采样相隔 1 秒、增加 1000 字节 → 1000 B/s', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(1000, 11000, at: t0());
      e.sample(2000, 11000, at: t0().add(const Duration(seconds: 1)));
      expect(e.speedBps, closeTo(1000, 0.001));
    });

    test('节流：间隔小于 300ms 的采样被忽略', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(1000, 10000, at: t0());
      e.sample(1100, 10000, at: t0().add(const Duration(milliseconds: 100)));
      e.sample(1200, 10000, at: t0().add(const Duration(milliseconds: 200)));
      expect(e.sampleCount, 1, reason: '两次都未达 300ms 间隔');

      e.sample(1300, 10000, at: t0().add(const Duration(milliseconds: 300)));
      expect(e.sampleCount, 2, reason: '达到 300ms 应记账');
    });

    test('滑窗：只保留最近 window 内的采样（至少 2 个）', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      for (int i = 0; i <= 10; i++) {
        e.sample(1000 * i, 100000, at: t0().add(Duration(seconds: i)));
      }
      // window = 6s：t=10s 时，t>=4s 的采样保留 → 4,5,6,7,8,9,10 共 7 个。
      expect(e.sampleCount, 7);
    });

    test('reset 清空（换镜像重试时应重新计时）', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(0, 1000, at: t0());
      e.sample(500, 1000, at: t0().add(const Duration(seconds: 1)));
      expect(e.speedBps, greaterThan(0));
      e.reset();
      expect(e.sampleCount, 0);
      expect(e.speedBps, 0);
    });
  });

  group('剩余时间', () {
    test('总量 10000、已收 1000、速度 1000 B/s → 剩余 9 秒', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(0, 10000, at: t0());
      e.sample(1000, 10000, at: t0().add(const Duration(seconds: 1)));
      expect(e.etaSeconds, 9);
    });

    test('总量未知（-1）→ 剩余 0（UI 显示占位）', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(0, -1, at: t0());
      e.sample(1000, -1, at: t0().add(const Duration(seconds: 1)));
      expect(e.speedBps, greaterThan(0));
      expect(e.etaSeconds, 0);
    });

    test('已下载完（received >= total）→ 剩余 0', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(0, 1000, at: t0());
      e.sample(1000, 1000, at: t0().add(const Duration(seconds: 1)));
      expect(e.etaSeconds, 0);
    });

    test('字节数不增长（卡住）→ 速度 0', () {
      final DownloadSpeedEstimator e = DownloadSpeedEstimator();
      e.sample(500, 1000, at: t0());
      e.sample(500, 1000, at: t0().add(const Duration(seconds: 1)));
      expect(e.speedBps, 0);
      expect(e.etaSeconds, 0);
    });
  });

  group('文案格式化', () {
    test('速度：B/s → KB/s → MB/s', () {
      expect(formatSpeed(0), '');
      expect(formatSpeed(-5), '');
      expect(formatSpeed(500), '500 B/s');
      expect(formatSpeed(2048), '2.0 KB/s');
      expect(formatSpeed(1.5 * 1024 * 1024), '1.5 MB/s');
    });

    test('剩余时间：秒 → 分 → 小时（整分省略秒）', () {
      expect(formatEta(0), '');
      expect(formatEta(45), '剩余 45 秒');
      expect(formatEta(120), '剩余 2 分');
      expect(formatEta(200), '剩余 3 分 20 秒');
      expect(formatEta(3900), '剩余 1 小时 5 分');
    });

    test('字节数：B / KB / MB / GB', () {
      expect(formatBytes(0), '0B');
      expect(formatBytes(250), '250B');
      expect(formatBytes(2048), '2KB');
      expect(formatBytes(400 * 1024 * 1024), '400MB');
      expect(formatBytes((1.1 * 1024 * 1024 * 1024).round()), '1.1GB');
    });
  });

  group('ModelDownloadProgress 集成', () {
    test('保留旧字段语义（received/total/fraction/known）', () {
      const ModelDownloadProgress p =
          ModelDownloadProgress(received: 250, total: 1000);
      expect(p.fraction, closeTo(0.25, 1e-9));
      expect(p.known, isTrue);
      // 新增字段有默认值 → 不破坏既有调用点。
      expect(p.speedBps, 0);
      expect(p.etaSeconds, 0);
      expect(p.speedText, '');
      expect(p.etaText, '');
    });

    test('total 未知时不崩且 fraction 为 0', () {
      const ModelDownloadProgress p =
          ModelDownloadProgress(received: 250, total: -1);
      expect(p.fraction, 0);
      expect(p.known, isFalse);
      expect(p.progressText, '250B');
    });

    test('速度 / 剩余时间 / 已下载文案一并可用', () {
      const ModelDownloadProgress p = ModelDownloadProgress(
        received: 400 * 1024 * 1024,
        total: 1100 * 1024 * 1024,
        speedBps: 1.5 * 1024 * 1024,
        etaSeconds: 200,
      );
      expect(p.speedText, '1.5 MB/s');
      expect(p.etaText, '剩余 3 分 20 秒');
      expect(p.progressText, '400MB / 1.1GB');
    });

    test('fraction 不越界（received > total 时夹到 1）', () {
      const ModelDownloadProgress p =
          ModelDownloadProgress(received: 2000, total: 1000);
      expect(p.fraction, 1.0);
    });
  });
}
