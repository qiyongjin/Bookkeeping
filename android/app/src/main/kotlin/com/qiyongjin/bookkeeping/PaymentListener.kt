package com.qiyongjin.bookkeeping

import android.app.Notification
import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

internal fun Context.paymentSettings() = getSharedPreferences("payment_access", Context.MODE_PRIVATE)

class PaymentListener : NotificationListenerService() {
    companion object {
        private val worker = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
        internal var notifyApp: ((String) -> Unit)? = null

        fun stopBook(context: Context, id: Long, done: (Boolean) -> Unit) {
            val prefs = context.paymentSettings()
            // Wait for any in-flight posting before the ledger is archived or deleted.
            worker.execute {
                val ok = runCatching {
                    val settings = JSONObject(prefs.getString("settings", "{}") ?: "{}")
                    settings.optLong("book", -1L) != id || prefs.edit().remove("settings").remove("error").commit()
                }.getOrDefault(false)
                main.post { done(ok) }
            }
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val pkg = sbn.packageName
        if (pkg == packageName || sbn.user != android.os.Process.myUserHandle()) return
        val settings = paymentSettings()
        val snapshot = settings.getString("settings", null) ?: return
        val config = runCatching { JSONObject(snapshot) }.getOrNull() ?: return
        if (!config.optBoolean("enabled")) return
        val custom = pkg != WECHAT && pkg != ALIPAY
        if (custom) {
            val app = config.optJSONObject("custom")?.optJSONObject(pkg) ?: return
            if (!app.optBoolean("enabled")) return
        } else if (!config.optBoolean(pkg)) return
        val n = sbn.notification
        if (n.flags and (Notification.FLAG_GROUP_SUMMARY or Notification.FLAG_ONGOING_EVENT) != 0 ||
            n.extras.containsKey(Notification.EXTRA_MESSAGES)) return
        val title = n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val body = (n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: n.extras.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
        val pay = PaymentParser.parse(pkg, title, body, custom) ?: return
        if (!config.optBoolean(if (pay.income) "income" else "expense")) return
        val time = sbn.postTime
        val key = sbn.key
        worker.execute {
            // Do not process queued work after the user has changed the settings.
            if (settings.getString("settings", null) != snapshot) return@execute
            val result = try {
                store(config, pkg, pay, time, key)
            } catch (_: Exception) {
                // Never log notification contents. Leave the ledger unchanged on failure.
                settings.edit().putBoolean("error", true).apply()
                "error"
            }
            if (result != null) main.post { notifyApp?.invoke(result) }
        }
    }

    private fun store(config: JSONObject, pkg: String, pay: Payment, time: Long, key: String): String? {
        val file = config.getString("file")
        require(file.matches(Regex("""qingji(?:_book_\d+|_[0-9a-f]{32}_\d+)?\.db""")))
        val path = getDatabasePath(file)
        check(path.isFile)
        val source = when (pkg) {
            WECHAT -> "微信"
            ALIPAY -> "支付宝"
            else -> config.getJSONObject("custom").getJSONObject(pkg).getString("name")
        }
        val id = MessageDigest.getInstance("SHA-256").digest("$pkg|$key|$time".toByteArray())
            .joinToString("") { "%02x".format(it) }
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.US)
        val at = format.format(Date(time))
        val incoming = if (pay.income) 1 else 0

        // Open only the already configured ledger. No new database if it was restored or deleted.
        SQLiteDatabase.openDatabase(path.path, null, SQLiteDatabase.OPEN_READWRITE).use { db ->
            db.setForeignKeyConstraintsEnabled(true)
            db.beginTransaction()
            try {
                if (db.rawQuery("SELECT 1 FROM payment_events WHERE id=?", arrayOf(id)).use { it.moveToFirst() }) return null
                val account = db.rawQuery(
                    """SELECT a.id FROM payment_sources s JOIN accounts a ON a.id=s.account
                       LEFT JOIN account_options o ON o.account=a.id
                       WHERE s.package=? AND coalesce(o.hidden,0)=0""", arrayOf(pkg)
                ).use { if (it.moveToFirst()) it.getLong(0) else null }
                val icon = db.rawQuery(
                    "SELECT icon FROM categories WHERE income=? AND parent=? AND child=?",
                    arrayOf(incoming.toString(), pay.parent, pay.child)
                ).use { if (it.moveToFirst()) it.getString(0) else null }
                val duplicate = db.rawQuery(
                    """SELECT 1 FROM entries WHERE amount=? AND income=? AND at BETWEEN ? AND ?
                       UNION ALL SELECT 1 FROM payment_events WHERE amount=? AND income=? AND at BETWEEN ? AND ? LIMIT 1""",
                    arrayOf(pay.amount.toString(), incoming.toString(), format.format(Date(time - 120000)),
                        format.format(Date(time + 120000))).let { it + it }
                ).use { it.moveToFirst() }
                val automatic = config.optBoolean("automatic") && !pay.needsReview &&
                    !duplicate && account != null && !icon.isNullOrEmpty()
                val values = ContentValues().apply {
                    put("amount", pay.amount)
                    put("income", incoming)
                    put("at", at)
                    put("account", account)
                    put("parent", pay.parent)
                    put("child", pay.child)
                }
                val event = ContentValues(values).apply {
                    put("id", id)
                    put("channel", source)
                    put("merchant", pay.merchant)
                    put("reason", when {
                        duplicate -> "可能重复"
                        account == null -> "请选择账户"
                        icon == null -> "请选择分类"
                        pay.needsReview -> "请核对交易"
                        else -> ""
                    })
                    put("status", if (automatic) "自动入账" else "待确认")
                }
                db.insertOrThrow("payment_events", null, event)
                if (automatic) {
                    values.put("icon", icon)
                    values.put("note", "$source · 自动记账")
                    val entry = db.insertOrThrow("entries", null, values)
                    if (pay.merchant.isNotEmpty()) {
                        db.execSQL("INSERT OR IGNORE INTO merchants(name) VALUES(?)", arrayOf(pay.merchant))
                        db.execSQL("INSERT INTO entry_info(entry,flow,merchants) VALUES(?,'收支',?)",
                            arrayOf<Any>(entry, pay.merchant))
                    }
                }
                db.setTransactionSuccessful()
                return if (automatic) "posted" else "pending"
            } finally {
                db.endTransaction()
            }
        }
    }
}
