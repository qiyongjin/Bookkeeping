package com.qiyongjin.bookkeeping

import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private fun granted(): Boolean {
        val component = ComponentName(this, PaymentListener::class.java)
        if (Build.VERSION.SDK_INT >= 27) {
            return getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component)
        }
        return Settings.Secure.getString(contentResolver, "enabled_notification_listeners")
            .orEmpty().split(':').any { ComponentName.unflattenFromString(it) == component }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xiaoqiji/payments")
        PaymentListener.notifyApp = { channel.invokeMethod("changed", it) }
        channel.setMethodCallHandler { call, result ->
            val prefs = paymentSettings()
            try {
                when (call.method) {
                    "access" -> result.success(granted())
                    "open" -> {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        result.success(null)
                    }
                    "read" -> result.success(prefs.getString("settings", "{}"))
                    "error" -> result.success(prefs.getBoolean("error", false))
                    "write" -> {
                        prefs.edit().putString("settings", call.arguments as String).remove("error").apply()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("payments", "无法访问通知设置", null)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        PaymentListener.notifyApp = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
