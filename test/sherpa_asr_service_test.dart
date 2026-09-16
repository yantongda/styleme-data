import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/model_download_service.dart';
import 'package:styleme/services/sherpa_asr_service.dart';

/// 离线 ASR 链路纯函数测试（sherpa-onnx + record 音频转换 + 模型文件名规范化）。
void main() {
  group('SherpaAsrService.pcm16ToFloat32 音频转换', () {
    test('空输入返回空', () {
      expect(SherpaAsrService.pcm16ToFloat32(Uint8List(0)), isEmpty);
    });

    test('奇数长度忽略最后半字节', () {
      // 3 字节 = 1 个完整 int16 + 半个，忽略半个。
      final Uint8List bytes = Uint8List.fromList(<int>[0x00, 0x00, 0xFF]);
      final Float32List out = SherpaAsrService.pcm16ToFloat32(bytes);
      expect(out.length, 1);
      expect(out[0], 0.0);
    });

    test('int16 小端正确归一化到 [-1,1]', () {
      // 32767 → ~0.99997；-32768 → -1.0；0 → 0.0
      final ByteData bd = ByteData(6);
      bd.setInt16(0, 32767, Endian.little);
      bd.setInt16(2, -32768, Endian.little);
      bd.setInt16(4, 0, Endian.little);
      final Float32List out =
          SherpaAsrService.pcm16ToFloat32(bd.buffer.asUint8List());
      expect(out.length, 3);
      expect(out[0], closeTo(32767 / 32768.0, 0.0001));
      expect(out[1], -1.0);
      expect(out[2], 0.0);
    });
  });

  group('ModelDownloadService.normalizeAsrFileName 文件名规范化', () {
    test('encoder/decoder/joiner 规范化', () {
      expect(ModelDownloadService.normalizeAsrFileName('encoder-epoch-99-avg-1.onnx'),
          'encoder.onnx');
      expect(ModelDownloadService.normalizeAsrFileName('decoder-epoch-99-avg-1.onnx'),
          'decoder.onnx');
      expect(ModelDownloadService.normalizeAsrFileName('joiner-epoch-99-avg-1.onnx'),
          'joiner.onnx');
      expect(ModelDownloadService.normalizeAsrFileName('tokens.txt'), 'tokens.txt');
    });

    test('跳过 .int8.onnx 量化版本', () {
      expect(ModelDownloadService.normalizeAsrFileName('encoder-epoch-99-avg-1.int8.onnx'),
          isNull);
    });

    test('非 ASR 文件返回 null', () {
      expect(ModelDownloadService.normalizeAsrFileName('README.md'), isNull);
      expect(ModelDownloadService.normalizeAsrFileName('export-onnx-zh-14M.sh'),
          isNull);
    });
  });
}
