package com.styleme.app

import android.content.Intent
import android.media.MediaPlayer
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