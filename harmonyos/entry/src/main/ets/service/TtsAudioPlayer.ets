// [API 12+] 本地 WAV 播放器（对应 Flutter 侧 TtsAudioPlayer / styleme.ttsAudio 通道）
//
// 离线神经 TTS（sherpa-onnx 等）在端侧合成后落盘 WAV，由本类用系统 AVPlayer
// 本地播放，全程零网络、无 GMS 依赖。原生播放不可用时（文件缺失 / 解码失败）返回
// false，由调用方回退到系统 CoreSpeechKit 播报（见 VoiceService）。
//
// 与 Android（MediaPlayer）/ iOS（AVAudioPlayer）行为保持一致：先停上一段再播，
// 播放完成自动释放资源，stop() 主动中断。
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo } from '@kit.CoreFileKit';

const TAG: string = 'StyleMeTtsAudio';

export class TtsAudioPlayer {
  private static player: media.AVPlayer | null = null;
  private static file: fileIo.File | null = null;

  // 播放本地 WAV 文件（神经 TTS 合成产物），返回是否成功发起播放。
  static async playWav(path: string): Promise<boolean> {
    // 先停上一段，避免叠播。
    TtsAudioPlayer.releaseAll();
    if (path.length === 0) {
      return false;
    }
    try {
      TtsAudioPlayer.file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const avPlayer = await media.createAVPlayer();
      TtsAudioPlayer.player = avPlayer;

      avPlayer.on('stateChange', (state: media.AVPlayerState, _reason: media.StateChangeReason) => {
        if (state === 'initialized') {
          avPlayer.prepare();
        } else if (state === 'prepared') {
          avPlayer.play();
        } else if (state === 'completed' || state === 'stopped' || state === 'released') {
          TtsAudioPlayer.releaseAll();
        }
      });
      avPlayer.on('error', (err: BusinessError) => {
        hilog.error(0x0000, TAG, 'playWav error %{public}d %{public}s', err.code, err.message);
        TtsAudioPlayer.releaseAll();
      });

      // 设置 fd 源后引擎进入 initialized 状态，随后 prepare -> prepared -> play。
      avPlayer.fdSrc = TtsAudioPlayer.file.fd;
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'playWav failed %{public}d %{public}s', e.code, e.message);
      TtsAudioPlayer.releaseAll();
      return false;
    }
  }

  // 停止并释放当前播放（用户打断 / 切换播报）。
  static async stop(): Promise<void> {
    TtsAudioPlayer.releaseAll();
  }

  // 释放播放器与文件描述符（幂等，可重复调用）。
  private static releaseAll(): void {
    if (TtsAudioPlayer.player !== null) {
      try {
        TtsAudioPlayer.player.stop();
      } catch (e) {
        hilog.error(0x0000, TAG, 'stop ignored %{public}s', JSON.stringify(e));
      }
      try {
        TtsAudioPlayer.player.release();
      } catch (e) {
        hilog.error(0x0000, TAG, 'release ignored %{public}s', JSON.stringify(e));
      }
      TtsAudioPlayer.player = null;
    }
    if (TtsAudioPlayer.file !== null) {
      try {
        TtsAudioPlayer.file.close();
      } catch (e) {
        hilog.error(0x0000, TAG, 'close ignored %{public}s', JSON.stringify(e));
      }
      TtsAudioPlayer.file = null;
    }
  }
}
