package com.styleme.app

import android.content.Context
import android.content.Intent
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.styleme.app/shared_file"
        private const val REQ_PICK_VOICE_PACK = 4201
    }

    private var methodChannel: MethodChannel? = null
    private var pendingSharedPath: String? = null
    private var ttsPlayer: MediaPlayer? = null
    private var pickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPendingSharedFile" -> {
                    val path = pendingSharedPath
                    pendingSharedPath = null
                    result.success(path)
                }
                // 语音包自定义导入：系统文件选择器（SAF，多选，零新依赖）。
                // 选中文件复制到应用沙盒暂存目录（保留原始文件名），Dart 侧
                // VoicePackService.importFromStaging 完成校验与落库。
                "pickVoicePackFiles" -> {
                    pickResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    }
                    try {
                        startActivityForResult(intent, REQ_PICK_VOICE_PACK)
                    } catch (e: Exception) {
                        pickResult = null
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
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

        // 应用内购买通道桩（语音包商业化）：**当前未接商店账单**，available 恒为
        // false，Dart 侧自动回退「兑换码 / 试用」。正式接入点：在此实现
        // in_app_purchase（Google Play）或 HMS IAP（华为机型无 GMS，优先）的
        // 商品查询 / 收银台 / 恢复购买，Dart 侧 PurchaseGateway 接口零改动。
        val iapChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "styleme.iap")
        iapChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(false)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 当前网络类型：`wifi` / `mobile` / `none` / `unknown`。
     *
     * 以太网与 WiFi 同视为非计费（`wifi`）；缺少 ACCESS_NETWORK_STATE 等异常
     * 一律返回 `unknown`，由 Dart 侧按「可能计费」保守提示。
     *
     * ⚠️ 2026-09-29 真机「连着 WiFi 却提示等 WiFi」：华为 HarmonyOS 上
     * `cm.activeNetwork` 在部分 ROM 返回 null（即便已连 WiFi），导致误报
     * `none`/`unknown`。这里在 activeNetwork 为 null 时回退遍历 [allNetworks]，
     * 取首个「已联网且已通过验证」的网络，避免把真实 WiFi 判成无网络。
     */
    private fun currentNetworkType(): String {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return "unknown"
            val network = cm.activeNetwork ?: run {
                cm.allNetworks.firstOrNull { n ->
                    val caps = cm.getNetworkCapabilities(n) ?: return@firstOrNull false
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                }
            } ?: return "none"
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

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PICK_VOICE_PACK) return
        val result = pickResult
        pickResult = null
        if (result == null) return
        if (resultCode != RESULT_OK || data == null) {
            result.success(null) // 用户取消。
            return
        }
        val dir = copyUrisToStaging(data)
        result.success(dir)
    }

    /** 把选择器返回的全部文件复制到沙盒暂存目录，保留原始文件名；失败返回 null。 */
    private fun copyUrisToStaging(data: Intent): String? {
        val uris = mutableListOf<Uri>()
        data.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
        }
        if (uris.isEmpty()) data.data?.let { uris.add(it) }
        if (uris.isEmpty()) return null
        return try {
            val dir = File(getExternalFilesDir(null), "voicepack_pick_" + System.currentTimeMillis())
            dir.mkdirs()
            uris.forEachIndexed { index, uri ->
                val name = queryDisplayName(uri) ?: "file_$index.bin"
                val out = File(dir, name)
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(out).use { output -> input.copyTo(output) }
                }
            }
            dir.absolutePath
        } catch (e: Exception) {
            null
        }
    }

    /** 查询 SAF 文件的原始显示名（供导入命名与扩展名识别）。 */
    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) cursor.getString(idx) else null
                    } else null
                }
        } catch (e: Exception) {
            null
        }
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