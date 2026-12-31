package org.zonan.zonan

import android.app.PictureInPictureParams
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.util.Rational
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private external fun initTls(application: Context)

    private var platformChannel: MethodChannel? = null
    private var receiverRegistered = false

    private val stopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == PlaybackService.BROADCAST_STOP) {
                platformChannel?.invokeMethod("onStopRequested", null)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        platformChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startService" -> {
                    val title = call.argument<String>("title") ?: "Zonan"
                    val subtitle = call.argument<String>("subtitle") ?: "Активен локальный поток"
                    PlaybackService.start(this, title, subtitle)
                    result.success(null)
                }
                "stopService" -> {
                    PlaybackService.stop(this)
                    result.success(null)
                }
                "openExternalPlayer" -> {
                    val url = call.argument<String>("url").orEmpty()
                    val mime = call.argument<String>("mime").orEmpty().ifEmpty { "video/*" }
                    val title = call.argument<String>("title").orEmpty()
                    val opened = launchExternalPlayer(url, mime, title)
                    result.success(opened)
                }
                "enterPip" -> {
                    result.success(enterPipMode())
                }
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                }
                "getDataDir" -> {
                    try {
                        System.loadLibrary("core_api")
                        initTls(applicationContext)
                        result.success("${filesDir.absolutePath}/zonan_data")
                    } catch (e: LinkageError) {
                        result.error("core_load", e.message, null)
                    } catch (e: RuntimeException) {
                        result.error("tls_init", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        if (!receiverRegistered) {
            val filter = IntentFilter(PlaybackService.BROADCAST_STOP)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(stopReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                registerReceiver(stopReceiver, filter)
            }
            receiverRegistered = true
        }
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            runCatching { unregisterReceiver(stopReceiver) }
            receiverRegistered = false
        }
        PlaybackService.stop(this)
        platformChannel?.setMethodCallHandler(null)
        platformChannel = null
        super.onDestroy()
    }

    private fun launchExternalPlayer(url: String, mime: String, title: String): Boolean {
        if (url.isBlank()) return false
        return runCatching {
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(Uri.parse(url), mime)
                if (title.isNotBlank()) {
                    putExtra("title", title)
                }
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(intent, "Открыть в плеере")
            startActivity(chooser)
            true
        }.getOrDefault(false)
    }

    private fun enterPipMode(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return runCatching {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        }.getOrDefault(false)
    }

    companion object {
        private const val CHANNEL_NAME = "org.zonan.zonan/platform"
    }
}
