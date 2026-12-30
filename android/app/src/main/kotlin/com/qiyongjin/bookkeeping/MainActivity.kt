package com.qiyongjin.bookkeeping

import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.text.Collator

class MainActivity : FlutterActivity() {
    @Suppress("DEPRECATION")
    private fun launcherApps(): Map<String, String> {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val order = Collator.getInstance()
        return packageManager.queryIntentActivities(intent, 0)
            .map { it.activityInfo.applicationInfo }
            .filter { it.enabled && it.packageName != packageName }
            .distinctBy { it.packageName }
            .map { app ->
                val name = runCatching { app.loadLabel(packageManager).toString() }.getOrDefault("")
                    .lineSequence().first().trim().take(60).ifEmpty { app.packageName }
                app.packageName to name
            }
            .sortedWith { a, b -> order.compare(a.second, b.second) }
            .toMap()
    }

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
                    "apps" -> Thread {
                        try {
                            result.success(launcherApps())
                        } catch (_: Exception) {
                            result.error("apps", "无法读取应用列表", null)
                        }
                    }.start()
                    "access" -> result.success(granted())
                    "stopBook" -> PaymentListener.stopBook(this, (call.arguments as Number).toLong()) { ok ->
                        if (ok) result.success(null) else result.error("payments", "无法关闭监听", null)
                    }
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
