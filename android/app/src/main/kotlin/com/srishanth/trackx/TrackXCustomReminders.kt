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
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs

internal class TrackXCustomReminders(private val ctx: Context) {
    companion object {
        const val CHANNEL_ID = "custom_reminders"
        const val ACTION_ALARM = "com.srishanth.trackx.CUSTOM_REMINDER_ALARM"
        const val ACTION_RECORD = "com.srishanth.trackx.REMINDER_RECORD"
        const val ACTION_SNOOZE = "com.srishanth.trackx.REMINDER_SNOOZE"
        const val ACTION_SKIP = "com.srishanth.trackx.REMINDER_SKIP"

        private const val STORE_NAME = "trackx_custom_reminders_v1"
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
        reminderStore.edit().putString(itemsKey(ownerKey), encoded.toString()).apply()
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
    }

    fun consumeActions(): List<Map<String, Any?>> {
        val ownerKey = owner ?: return emptyList()
        val raw = reminderStore.getString(actionsKey(ownerKey), null) ?: return emptyList()
        reminderStore.edit().remove(actionsKey(ownerKey)).apply()
        val parsed = try {
            JSONArray(raw)
        } catch (_: Exception) {
            return emptyList()
        }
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
        val reminderId = intent.getStringExtra("reminderId") ?: return null
        val occurrenceKey = intent.getStringExtra("occurrenceKey") ?: return null
        val amountPaise = intent.getLongExtra("amountPaise", 0L)
        val walletId = intent.getStringExtra("walletId") ?: "digital"
        val note = intent.getStringExtra("note") ?: ""
        val title = intent.getStringExtra("title") ?: ""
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
        val title = intent.getStringExtra("title") ?: "Financial reminder"
        val walletId = intent.getStringExtra("walletId") ?: "digital"
        val walletName = intent.getStringExtra("walletName") ?: "Digital"
        val note = intent.getStringExtra("note") ?: ""
        val amountPaise = intent.getLongExtra("amountPaise", 0L)
        val scheduledAtMillis = intent.getLongExtra("scheduledAtMillis", 0L)
        val snoozeMinutes = intent.getIntExtra("snoozeMinutes", 60)
        val isAdvance = intent.getBooleanExtra("isAdvance", false)

        val uniqueKey = "$reminderId:$occurrenceKey:$isAdvance"
        val notifId = requestCodeFor(uniqueKey)

        val visibleTitle: String
        val visibleBody: String
        if (showDetails()) {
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
            putExtra("amountPaise", amountPaise)
            putExtra("walletId", walletId)
            putExtra("note", note.ifEmpty { title })
            putExtra("title", title)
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
            putExtra("title", title)
            putExtra("walletId", walletId)
            putExtra("walletName", walletName)
            putExtra("note", note)
            putExtra("amountPaise", amountPaise)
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
            putExtra("title", intent.getStringExtra("title") ?: "Financial reminder")
            putExtra("walletId", walletId)
            putExtra("walletName", intent.getStringExtra("walletName") ?: "Digital")
            putExtra("note", intent.getStringExtra("note") ?: "")
            putExtra("amountPaise", intent.getLongExtra("amountPaise", 0L))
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
        val existingRaw = reminderStore.getString(actionsKey(ownerKey), null)
        val arr = try {
            if (existingRaw == null) JSONArray() else JSONArray(existingRaw)
        } catch (_: Exception) {
            JSONArray()
        }
        arr.put(obj)
        reminderStore.edit().putString(actionsKey(ownerKey), arr.toString()).apply()
    }

    private fun scheduleAllForOwner(ownerKey: String) {
        if (!masterEnabled()) return
        val raw = reminderStore.getString(itemsKey(ownerKey), null) ?: return
        val arr = try {
            JSONArray(raw)
        } catch (_: Exception) {
            return
        }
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
                putExtra("title", obj.optString("title"))
                putExtra("walletId", obj.optString("walletId"))
                putExtra("walletName", obj.optString("walletName"))
                putExtra("note", obj.optString("note"))
                putExtra("amountPaise", obj.optLong("amountPaise"))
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
        val raw = reminderStore.getString(itemsKey(ownerKey), null) ?: return
        val arr = try {
            JSONArray(raw)
        } catch (_: Exception) {
            return
        }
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
