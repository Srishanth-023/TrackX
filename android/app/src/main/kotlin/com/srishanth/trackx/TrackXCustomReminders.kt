package com.srishanth.trackx

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.math.abs

internal class TrackXCustomReminders(private val ctx: Context) {
    companion object {
        const val CHANNEL_ID = "custom_reminders"
        const val ACTION_ALARM = "com.srishanth.trackx.CUSTOM_REMINDER_ALARM"
        const val ACTION_RECORD = "com.srishanth.trackx.REMINDER_RECORD"
        const val ACTION_SNOOZE = "com.srishanth.trackx.REMINDER_SNOOZE"
        const val ACTION_SKIP = "com.srishanth.trackx.REMINDER_SKIP"

        private const val STORE_NAME = "trackx_custom_reminders_v1"
        private const val SEAL_KEY_ALIAS = "trackx-custom-reminders-seal-v1"
        private const val IV_SIZE = 12
        private const val TAG_BITS = 128
        private val fileLock = Any()
        private const val REQUEST_BASE = 4200
        private const val REQUEST_SPAN = 750
        private const val ONE_HOUR_MS = 3_600_000L
    }

    private val authStore = ctx.getSharedPreferences("trackx_notifications_v1", Context.MODE_PRIVATE)
    private val owner: String? get() = authStore.getString("owner", null)
    private val noticePrefs
        get() = owner?.let { ctx.getSharedPreferences("trackx_notice_v1_$it", Context.MODE_PRIVATE) }
    private val reminderStore
        get() = ctx.getSharedPreferences(STORE_NAME, Context.MODE_PRIVATE)
    private val nm = ctx.getSystemService(NotificationManager::class.java)
    private val alarms = ctx.getSystemService(AlarmManager::class.java)

    private fun itemsKey(ownerKey: String) = "items_$ownerKey"
    private fun actionsKey(ownerKey: String) = "actions_$ownerKey"

    private fun safeFilePart(ownerKey: String): String {
        require(ownerKey.matches(Regex("[0-9a-f]{64}")))
        return ownerKey
    }

    private fun sealedFile(kind: String, ownerKey: String): AtomicFile =
        AtomicFile(File(ctx.noBackupFilesDir, "trackx-rem-$kind-${safeFilePart(ownerKey)}"))

    private fun sealKey(create: Boolean): SecretKey {
        val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keystore.getKey(SEAL_KEY_ALIAS, null)
        if (existing is SecretKey) return existing
        check(create) { "Reminder seal key unavailable." }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(
                    SEAL_KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build()
            )
            generateKey()
        }
    }

    private fun readSealedJson(kind: String, ownerKey: String): JSONArray? = synchronized(fileLock) {
        val file = sealedFile(kind, ownerKey)
        val bytes = try {
            file.readFully()
        } catch (_: FileNotFoundException) {
            return@synchronized null
        } catch (_: Exception) {
            return@synchronized null
        }
        if (bytes.size <= IV_SIZE + 16) return@synchronized null
        return@synchronized try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                sealKey(create = false),
                GCMParameterSpec(TAG_BITS, bytes, 0, IV_SIZE)
            )
            cipher.updateAAD("rem:$kind:$ownerKey".toByteArray(Charsets.UTF_8))
            val plain = cipher.doFinal(bytes, IV_SIZE, bytes.size - IV_SIZE)
            try {
                JSONArray(String(plain, Charsets.UTF_8))
            } finally {
                plain.fill(0)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun writeSealedJson(kind: String, ownerKey: String, array: JSONArray) = synchronized(fileLock) {
        val data = array.toString().toByteArray(Charsets.UTF_8)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, sealKey(create = true))
            cipher.updateAAD("rem:$kind:$ownerKey".toByteArray(Charsets.UTF_8))
            val sealed = cipher.iv + cipher.doFinal(data)
            val file = sealedFile(kind, ownerKey)
            val stream = file.startWrite()
            try {
                stream.write(sealed)
                file.finishWrite(stream)
            } catch (error: Exception) {
                file.failWrite(stream)
                throw error
            }
        } finally {
            data.fill(0)
        }
    }

    private fun deleteSealedJson(kind: String, ownerKey: String) = synchronized(fileLock) {
        sealedFile(kind, ownerKey).delete()
    }

    private fun loadItems(ownerKey: String): JSONArray {
        val sealed = readSealedJson("items", ownerKey)
        if (sealed != null) {
            if (reminderStore.contains(itemsKey(ownerKey))) {
                reminderStore.edit().remove(itemsKey(ownerKey)).apply()
            }
            return sealed
        }
        // Remove any legacy unencrypted reminder blob without falling back to long-term plaintext.
        val legacy = reminderStore.getString(itemsKey(ownerKey), null)
        if (legacy != null) {
            reminderStore.edit().remove(itemsKey(ownerKey)).apply()
            return try {
                JSONArray(legacy).also { writeSealedJson("items", ownerKey, it) }
            } catch (_: Exception) {
                JSONArray()
            }
        }
        return JSONArray()
    }

    private fun findReminderItem(
        ownerKey: String,
        reminderId: String,
        occurrenceKey: String,
    ): JSONObject? {
        val arr = loadItems(ownerKey)
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            if (obj.optString("reminderId") == reminderId &&
                obj.optString("occurrenceKey") == occurrenceKey
            ) {
                return obj
            }
        }
        return null
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "SIP & custom reminders",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Scheduled SIP, recurring investment, EMI, and bank deduction alerts."
        }
        nm.createNotificationChannel(channel)
    }

    private fun masterEnabled(): Boolean {
        val prefs = noticePrefs ?: return false
        return prefs.getBoolean("enabled", false) && nm.areNotificationsEnabled()
    }

    private fun showDetails(): Boolean = noticePrefs?.getBoolean("details", false) == true

    private fun privateLockscreen(): Boolean = noticePrefs?.getBoolean("private", true) != false

    private fun requestCodeFor(key: String): Int {
        val h = abs(key.hashCode())
        return REQUEST_BASE + (h % REQUEST_SPAN)
    }

    fun sync(args: Map<*, *>) {
        val ownerKey = owner ?: return
        ensureChannel()
        cancelStoredAlarms(ownerKey)
        val rawItems = args["items"] as? List<*> ?: emptyList<Any>()
        val encoded = JSONArray()
        for (raw in rawItems) {
            val map = raw as? Map<*, *> ?: continue
            val reminderId = map["reminderId"] as? String ?: continue
            val occurrenceKey = map["occurrenceKey"] as? String ?: continue
            val title = map["title"] as? String ?: continue
            val walletId = map["walletId"] as? String ?: continue
            val walletName = map["walletName"] as? String ?: "Digital"
            val note = map["note"] as? String ?: ""
            val amountPaise = (map["amountPaise"] as? Number)?.toLong() ?: continue
            val scheduledAtMillis = (map["scheduledAtMillis"] as? Number)?.toLong() ?: continue
            val triggerAtMillis = (map["triggerAtMillis"] as? Number)?.toLong() ?: continue
            val snoozeMinutes = (map["snoozeMinutes"] as? Number)?.toInt() ?: 60
            val isAdvance = map["isAdvance"] == true
            val obj = JSONObject().apply {
                put("reminderId", reminderId)
                put("occurrenceKey", occurrenceKey)
                put("title", title)
                put("walletId", walletId)
                put("walletName", walletName)
                put("note", note)
                put("amountPaise", amountPaise)
                put("scheduledAtMillis", scheduledAtMillis)
                put("triggerAtMillis", triggerAtMillis)
                put("snoozeMinutes", snoozeMinutes)
                put("isAdvance", isAdvance)
                put("owner", ownerKey)
            }
            encoded.put(obj)
        }
        writeSealedJson("items", ownerKey, encoded)
        reminderStore.edit().remove(itemsKey(ownerKey)).apply()
        scheduleAllForOwner(ownerKey)
    }

    fun rescheduleAll() {
        val ownerKey = owner ?: return
        ensureChannel()
        scheduleAllForOwner(ownerKey)
    }

    fun clearAccount() {
        val ownerKey = owner ?: return
        eraseAccountForKey(ownerKey)
    }

    fun eraseAccountForKey(ownerKey: String) {
        cancelStoredAlarms(ownerKey)
        for (code in REQUEST_BASE until REQUEST_BASE + REQUEST_SPAN) {
            nm.cancel(code)
        }
        reminderStore.edit()
            .remove(itemsKey(ownerKey))
            .remove(actionsKey(ownerKey))
            .apply()
        deleteSealedJson("items", ownerKey)
        deleteSealedJson("actions", ownerKey)
    }

    fun consumeActions(): List<Map<String, Any?>> {
        val ownerKey = owner ?: return emptyList()
        val parsed = readSealedJson("actions", ownerKey) ?: run {
            val legacy = reminderStore.getString(actionsKey(ownerKey), null)
            reminderStore.edit().remove(actionsKey(ownerKey)).apply()
            if (legacy == null) return emptyList()
            try {
                JSONArray(legacy)
            } catch (_: Exception) {
                return emptyList()
            }
        }
        deleteSealedJson("actions", ownerKey)
        reminderStore.edit().remove(actionsKey(ownerKey)).apply()
        val out = ArrayList<Map<String, Any?>>(parsed.length())
        for (i in 0 until parsed.length()) {
            val obj = parsed.optJSONObject(i) ?: continue
            out.add(
                mapOf(
                    "action" to obj.optString("action"),
                    "reminderId" to obj.optString("reminderId"),
                    "occurrenceKey" to obj.optString("occurrenceKey"),
                    "scheduledAtMillis" to obj.optLong("scheduledAtMillis"),
                    "walletId" to obj.optString("walletId"),
                    "snoozedUntilMillis" to if (obj.has("snoozedUntilMillis")) {
                        obj.optLong("snoozedUntilMillis")
                    } else null,
                )
            )
        }
        return out
    }

    fun consumeActivityRoute(intent: Intent?): Map<String, Any?>? {
        if (intent?.action != ACTION_RECORD) return null
        val ownerKey = owner
        val reminderId = intent.getStringExtra("reminderId") ?: return null
        val occurrenceKey = intent.getStringExtra("occurrenceKey") ?: return null
        val stored = ownerKey?.let { findReminderItem(it, reminderId, occurrenceKey) }
        val amountPaise = stored?.optLong("amountPaise", 0L) ?: intent.getLongExtra("amountPaise", 0L)
        val walletId = stored?.optString("walletId")?.takeIf { it.isNotEmpty() }
            ?: intent.getStringExtra("walletId") ?: "digital"
        val note = stored?.optString("note") ?: intent.getStringExtra("note") ?: ""
        val title = stored?.optString("title") ?: intent.getStringExtra("title") ?: ""
        val notifId = intent.getIntExtra("notifId", -1)
        if (notifId > 0) nm.cancel(notifId)
        intent.action = null
        return mapOf(
            "route" to "reminder_debit",
            "reminderId" to reminderId,
            "occurrenceKey" to occurrenceKey,
            "amountPaise" to amountPaise,
            "walletId" to walletId,
            "note" to note,
            "title" to title,
        )
    }

    fun onAlarmFired(intent: Intent) {
        val ownerKey = owner ?: return
        val itemOwner = intent.getStringExtra("owner")
        if (itemOwner != ownerKey) return
        if (!masterEnabled()) return
        ensureChannel()
        val channelDisabled = Build.VERSION.SDK_INT >= 26 &&
            nm.getNotificationChannel(CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE
        if (channelDisabled) return

        val reminderId = intent.getStringExtra("reminderId") ?: return
        val occurrenceKey = intent.getStringExtra("occurrenceKey") ?: return
        val stored = findReminderItem(ownerKey, reminderId, occurrenceKey)
        val title = stored?.optString("title")?.takeIf { it.isNotEmpty() } ?: "Financial reminder"
        val walletId = stored?.optString("walletId")?.takeIf { it.isNotEmpty() } ?: "digital"
        val walletName = stored?.optString("walletName")?.takeIf { it.isNotEmpty() } ?: "Digital"
        val note = stored?.optString("note") ?: ""
        val amountPaise = stored?.optLong("amountPaise", 0L) ?: 0L
        val scheduledAtMillis = stored?.optLong("scheduledAtMillis", 0L)
            ?: intent.getLongExtra("scheduledAtMillis", 0L)
        val snoozeMinutes = stored?.optInt("snoozeMinutes", 60)
            ?: intent.getIntExtra("snoozeMinutes", 60)
        val isAdvance = intent.getBooleanExtra("isAdvance", false)

        val uniqueKey = "$reminderId:$occurrenceKey:$isAdvance"
        val notifId = requestCodeFor(uniqueKey)

        val visibleTitle: String
        val visibleBody: String
        if (showDetails() && stored != null) {
            visibleTitle = if (isAdvance) "Upcoming · $title" else title
            val notePart = if (note.isNotEmpty()) " · $note" else ""
            visibleBody = "${money(amountPaise)} · $walletName$notePart"
        } else {
            visibleTitle = if (isAdvance) "Upcoming financial reminder" else "Scheduled financial reminder"
            visibleBody = "Open TrackX to inspect details and record if completed."
        }

        val recordIntent = Intent(ctx, MainActivity::class.java).apply {
            action = ACTION_RECORD
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("reminderId", reminderId)
            putExtra("occurrenceKey", occurrenceKey)
            putExtra("notifId", notifId)
        }
        val recordPi = PendingIntent.getActivity(
            ctx,
            notifId * 10 + 1,
            recordIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val snoozeIntent = Intent(ctx, TrackXCustomReminderReceiver::class.java).apply {
            action = ACTION_SNOOZE
            putExtra("owner", ownerKey)
            putExtra("reminderId", reminderId)
            putExtra("occurrenceKey", occurrenceKey)
            putExtra("walletId", walletId)
            putExtra("scheduledAtMillis", scheduledAtMillis)
            putExtra("snoozeMinutes", snoozeMinutes)
            putExtra("notifId", notifId)
        }
        val snoozePi = PendingIntent.getBroadcast(
            ctx,
            notifId * 10 + 2,
            snoozeIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val skipIntent = Intent(ctx, TrackXCustomReminderReceiver::class.java).apply {
            action = ACTION_SKIP
            putExtra("owner", ownerKey)
            putExtra("reminderId", reminderId)
            putExtra("occurrenceKey", occurrenceKey)
            putExtra("walletId", walletId)
            putExtra("scheduledAtMillis", scheduledAtMillis)
            putExtra("notifId", notifId)
        }
        val skipPi = PendingIntent.getBroadcast(
            ctx,
            notifId * 10 + 3,
            skipIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(ctx, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(ctx)
        }
        val publicVersion = builderForPublic()
        fun renderView(layout: Int, bodyText: String) = RemoteViews(ctx.packageName, layout).apply {
            setTextViewText(R.id.trackx_notice_title, visibleTitle)
            setTextViewText(R.id.trackx_notice_message, bodyText)
        }
        if (Build.VERSION.SDK_INT >= 24) {
            builder.setStyle(Notification.DecoratedCustomViewStyle())
        }
        builder
            .setSmallIcon(R.drawable.trackx_notification_small)
            .setLargeIcon(BitmapFactory.decodeResource(ctx.resources, R.drawable.trackx_notification_logo))
            .setColor(0xFF4338CA.toInt())
            .setContentTitle(visibleTitle)
            .setContentText(visibleBody)
            .setCustomContentView(renderView(R.layout.trackx_notification_compact, visibleBody))
            .setCustomBigContentView(renderView(R.layout.trackx_notification_expanded, visibleBody))
            .setCustomHeadsUpContentView(renderView(R.layout.trackx_notification_compact, visibleBody))
            .setContentIntent(recordPi)
            .setAutoCancel(true)
            .setVisibility(
                if (privateLockscreen()) Notification.VISIBILITY_PRIVATE else Notification.VISIBILITY_PUBLIC
            )
            .setPublicVersion(publicVersion)
            .addAction(
                Notification.Action.Builder(null, "Record debit", recordPi).build()
            )
            .addAction(
                Notification.Action.Builder(null, "Remind later", snoozePi).build()
            )
            .addAction(
                Notification.Action.Builder(null, "Skip", skipPi).build()
            )

        nm.notify(notifId, builder.build())
    }

    fun onSnoozeAction(intent: Intent) {
        val ownerKey = owner ?: return
        if (intent.getStringExtra("owner") != ownerKey) return
        val notifId = intent.getIntExtra("notifId", -1)
        if (notifId > 0) nm.cancel(notifId)
        val reminderId = intent.getStringExtra("reminderId") ?: return
        val occurrenceKey = intent.getStringExtra("occurrenceKey") ?: return
        val walletId = intent.getStringExtra("walletId") ?: return
        val scheduledAtMillis = intent.getLongExtra("scheduledAtMillis", 0L)
        val snoozeMinutes = intent.getIntExtra("snoozeMinutes", 60).coerceIn(5, 1440)
        val snoozedUntil = System.currentTimeMillis() + snoozeMinutes * 60_000L

        appendPendingAction(
            ownerKey,
            JSONObject().apply {
                put("action", "snooze")
                put("reminderId", reminderId)
                put("occurrenceKey", occurrenceKey)
                put("walletId", walletId)
                put("scheduledAtMillis", scheduledAtMillis)
                put("snoozedUntilMillis", snoozedUntil)
            },
        )

        val alarmIntent = Intent(ctx, TrackXCustomReminderReceiver::class.java).apply {
            action = ACTION_ALARM
            putExtra("owner", ownerKey)
            putExtra("reminderId", reminderId)
            putExtra("occurrenceKey", occurrenceKey)
            putExtra("scheduledAtMillis", scheduledAtMillis)
            putExtra("snoozeMinutes", snoozeMinutes)
            putExtra("isAdvance", false)
        }
        val code = requestCodeFor("$reminderId:$occurrenceKey:snooze")
        val pi = PendingIntent.getBroadcast(
            ctx,
            code,
            alarmIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        scheduleIdleSafe(snoozedUntil, pi)
    }

    fun onSkipAction(intent: Intent) {
        val ownerKey = owner ?: return
        if (intent.getStringExtra("owner") != ownerKey) return
        val notifId = intent.getIntExtra("notifId", -1)
        if (notifId > 0) nm.cancel(notifId)
        val reminderId = intent.getStringExtra("reminderId") ?: return
        val occurrenceKey = intent.getStringExtra("occurrenceKey") ?: return
        val walletId = intent.getStringExtra("walletId") ?: return
        val scheduledAtMillis = intent.getLongExtra("scheduledAtMillis", 0L)

        appendPendingAction(
            ownerKey,
            JSONObject().apply {
                put("action", "skip")
                put("reminderId", reminderId)
                put("occurrenceKey", occurrenceKey)
                put("walletId", walletId)
                put("scheduledAtMillis", scheduledAtMillis)
            },
        )
    }

    private fun appendPendingAction(ownerKey: String, obj: JSONObject) {
        val arr = readSealedJson("actions", ownerKey) ?: JSONArray()
        arr.put(obj)
        writeSealedJson("actions", ownerKey, arr)
        reminderStore.edit().remove(actionsKey(ownerKey)).apply()
    }

    private fun scheduleAllForOwner(ownerKey: String) {
        if (!masterEnabled()) return
        val arr = loadItems(ownerKey)
        val now = System.currentTimeMillis()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val triggerAt = obj.optLong("triggerAtMillis", 0L)
            if (triggerAt <= now - 30_000L) continue
            val reminderId = obj.optString("reminderId")
            val occurrenceKey = obj.optString("occurrenceKey")
            val isAdvance = obj.optBoolean("isAdvance", false)
            val code = requestCodeFor("$reminderId:$occurrenceKey:$isAdvance")
            val intent = Intent(ctx, TrackXCustomReminderReceiver::class.java).apply {
                action = ACTION_ALARM
                putExtra("owner", ownerKey)
                putExtra("reminderId", reminderId)
                putExtra("occurrenceKey", occurrenceKey)
                putExtra("scheduledAtMillis", obj.optLong("scheduledAtMillis"))
                putExtra("snoozeMinutes", obj.optInt("snoozeMinutes", 60))
                putExtra("isAdvance", isAdvance)
            }
            val pi = PendingIntent.getBroadcast(
                ctx,
                code,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            scheduleIdleSafe(maxOf(now + 1000L, triggerAt), pi)
        }
    }

    private fun cancelStoredAlarms(ownerKey: String) {
        val arr = loadItems(ownerKey)
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val reminderId = obj.optString("reminderId")
            val occurrenceKey = obj.optString("occurrenceKey")
            val isAdvance = obj.optBoolean("isAdvance", false)
            val code = requestCodeFor("$reminderId:$occurrenceKey:$isAdvance")
            val intent = Intent(ctx, TrackXCustomReminderReceiver::class.java).setAction(ACTION_ALARM)
            val pi = PendingIntent.getBroadcast(
                ctx,
                code,
                intent,
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
            )
            if (pi != null) {
                alarms.cancel(pi)
                pi.cancel()
            }
        }
    }

    private fun scheduleIdleSafe(triggerAtMillis: Long, pi: PendingIntent) {
        if (Build.VERSION.SDK_INT >= 23) {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
        } else {
            alarms.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
        }
    }

    private fun builderForPublic(): Notification {
        val publicBuilder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(ctx, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(ctx)
        }
        return publicBuilder
            .setSmallIcon(R.drawable.trackx_notification_small)
            .setColor(0xFF4338CA.toInt())
            .setContentTitle("TrackX")
            .setContentText("Scheduled reminder")
            .build()
    }

    private fun money(paise: Long): String =
        "₹${paise / 100}.${(paise % 100).toString().padStart(2, '0')}"
}

class TrackXCustomReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val reminders = TrackXCustomReminders(context.applicationContext)
        when (intent.action) {
            TrackXCustomReminders.ACTION_ALARM -> reminders.onAlarmFired(intent)
            TrackXCustomReminders.ACTION_SNOOZE -> reminders.onSnoozeAction(intent)
            TrackXCustomReminders.ACTION_SKIP -> reminders.onSkipAction(intent)
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            -> reminders.rescheduleAll()
        }
    }
}
