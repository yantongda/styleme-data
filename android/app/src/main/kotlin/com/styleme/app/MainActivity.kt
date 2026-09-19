package com.styleme.app

import android.content.Context
import android.content.Intent
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.styleme.app/shared_file"
    }

    private var methodChannel: MethodChannel? = null
    private var pendingSharedPath: String? = null
    private var ttsPlayer: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel!!.setMethodCallHandler { call, result ->
            if (call.method == "getPendingSharedFile") {
                val path = pendingSharedPath
                pendingSharedPath = null
                result.success(path)
            } else {
                result.notImplemented()
            }
        }
        // 冷启动：onCreate 已暂存分享路径，引擎就绪后主动推送一次。
        pendingSharedPath?.let { path ->
            methodChannel!!.invokeMethod("onSharedFile", path)
            pendingSharedPath = null
        }

        // TTS 音频播放通道（离线神经 TTS 生成的 WAV 文件）。
        // 无音频依赖，仅用系统 MediaPlayer 播放本地文件；失败时返回 false 由 Dart 回退。
        val ttsChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "styleme.ttsAudio")
        ttsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "playWav" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        // 先释放上一段，避免叠播。
                        ttsPlayer?.release()
                        ttsPlayer = MediaPlayer().apply {
                            setDataSource(path)
                            setOnCompletionListener { mp ->
                                mp.release()
                                if (ttsPlayer == mp) ttsPlayer = null
                            }
                            prepare()
                            start()
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        ttsPlayer?.release()
                        ttsPlayer = null
                        result.success(false)
                    }
                }
                "stopWav" -> {
                    try {
                        ttsPlayer?.release()
                    } catch (_: Exception) {
                    }
                    ttsPlayer = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // 网络类型通道（**自研，不引入 connectivity 类插件**）：
        // Dart 侧据此执行「移动网络必须提示」与「仅 WiFi 下载 → 连上 WiFi 自动开始」。
        // 仅读取系统当前网络类型，不发起任何请求、不采集任何用户数据。
        val networkChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "styleme.network")
        networkChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "currentNetworkType" -> result.success(currentNetworkType())
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 当前网络类型：`wifi` / `mobile` / `none` / `unknown`。
     *
     * 以太网与 WiFi 同视为非计费（`wifi`）；缺少 ACCESS_NETWORK_STATE 等异常
     * 一律返回 `unknown`，由 Dart 侧按「可能计费」保守提示。
     */
    private fun currentNetworkType(): String {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return "unknown"
            val network = cm.activeNetwork ?: return "none"
            val caps = cm.getNetworkCapabilities(network) ?: return "none"
            when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                else -> "unknown"
            }
        } catch (e: Exception) {
            "unknown"
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onDestroy() {
        // 释放 TTS 播放器，避免 Activity 销毁后 MediaPlayer 泄漏。
        try {
            ttsPlayer?.release()
        } catch (_: Exception) {
        }
        ttsPlayer = null
        super.onDestroy()
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        if (action == Intent.ACTION_VIEW || action == Intent.ACTION_SEND) {
            val uri: Uri? = when (action) {
                Intent.ACTION_SEND -> {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<android.os.Parcelable>(Intent.EXTRA_STREAM) as? Uri
                }
                else -> intent.data
            }
            if (uri != null) {
                val path = resolvePath(uri)
                if (path != null) {
                    pendingSharedPath = path
                    // Flutter 已就绪则直接推送，否则等 configureFlutterEngine 补推。
                    methodChannel?.invokeMethod("onSharedFile", path)
                }
            }
        }
    }

    private fun copyContentToCache(uri: Uri): String? {
        return try {
            val name = "shared_model_" + System.currentTimeMillis() + ".bin"
            val outFile = File(getExternalFilesDir(null), name)
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
            outFile.absolutePath
        } catch (e: Exception) {
            null
        }
    }

    private fun resolvePath(uri: Uri): String? {
        return when (uri.scheme) {
            "file" -> uri.path
            "content" -> copyContentToCache(uri)
            else -> uri.path
        }
    }
}