import Flutter
import UIKit
import AVFoundation
import Network

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // 离线神经 TTS 生成的 WAV 文件播放器（无音频依赖，使用系统 AVAudioPlayer）。
  private var ttsPlayer: AVAudioPlayer?

  // 网络类型观察（自研通道，不引入 connectivity 类插件）：
  // 仅用于「移动网络必须提示」与「仅 WiFi 下载 → 连上 WiFi 自动开始」。
  private let networkMonitor = NWPathMonitor()
  private var networkType = "unknown"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)

    // 注册设备信息通道：向 Dart 暴露物理内存（MB），用于低端设备降级判断。
    // 若 rootViewController 尚未就绪（极少数情况），通道不注册，
    // Dart 端会自动回退到依据核心数的保守估计，不影响启动。
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "styleme.device/info",
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
        if call.method == "getRamMb" {
          // ProcessInfo.physicalMemory 返回字节数，转为 MB。
          let bytes = Int(ProcessInfo.processInfo.physicalMemory)
          result(bytes / 1024 / 1024)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }

    // TTS 音频播放通道（离线神经 TTS 生成的 WAV 文件）。
    // 仅用系统 AVAudioPlayer 播放本地文件；失败时返回 false 由 Dart 回退。
    if let controller = window?.rootViewController as? FlutterViewController {
      let ttsChannel = FlutterMethodChannel(
        name: "styleme.ttsAudio",
        binaryMessenger: controller.binaryMessenger
      )
      ttsChannel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
        switch call.method {
        case "playWav":
          guard let args = call.arguments as? [String: Any],
                let path = args["path"] as? String, !path.isEmpty else {
            result(false)
            return
          }
          do {
            // 先停止上一段，避免叠播。
            self?.ttsPlayer?.stop()
            self?.ttsPlayer = nil
            let url = URL(fileURLWithPath: path)
            let player = try AVAudioPlayer(contentsOf: url)
            self?.ttsPlayer = player
            let ok = player.play()
            result(ok)
          } catch {
            self?.ttsPlayer = nil
            result(false)
          }
        case "stopWav":
          self?.ttsPlayer?.stop()
          self?.ttsPlayer = nil
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    // 网络类型通道：NWPathMonitor 持续观察接口类型（wifi / mobile / none）。
    // 只读系统状态，不发请求、不采集数据。
    networkMonitor.pathUpdateHandler = { [weak self] path in
      if path.status != .satisfied {
        self?.networkType = "none"
      } else if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
        self?.networkType = "wifi"
      } else if path.usesInterfaceType(.cellular) {
        self?.networkType = "mobile"
      } else {
        self?.networkType = "unknown"
      }
    }
    networkMonitor.start(queue: DispatchQueue(label: "styleme.network.monitor"))

    if let controller = window?.rootViewController as? FlutterViewController {
      let networkChannel = FlutterMethodChannel(
        name: "styleme.network",
        binaryMessenger: controller.binaryMessenger
      )
      networkChannel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
        if call.method == "currentNetworkType" {
          result(self?.networkType ?? "unknown")
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }

    return result
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
