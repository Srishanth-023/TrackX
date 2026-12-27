package com.srishanth.trackx

import android.Manifest
import android.app.*
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.*
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.os.Build
import android.provider.Settings
import android.widget.RemoteViews
import java.security.MessageDigest
import java.util.Calendar
import java.util.TimeZone
import java.util.UUID

private enum class Notice(val id: Int, val category: String, val route: String, val action: String,
                          val title: String, val text: String) {
    daily(101,"reminders","debit","Record expense","Time to track your expenses","Keep today’s records up to date."),
    weekly(102,"summaries","weekly","View analytics","Your week in numbers","Review the previous completed financial week."),
    monthly(103,"summaries","monthly","View monthly report","Review your monthly report","See the previous completed month in Analytics."),
    cash(104,"balances","wallet","View wallet","Your Cash balance is low","Review your Cash wallet."),
    digital(105,"balances","wallet","View wallet","Your Digital balance is low","Review your Digital wallet."),
    update(106,"updates","update","View update","TrackX update available","Review the latest stable release."),
    recovery(107,"recovery","recovery","Review transaction","Transaction verification required","An interrupted financial operation needs your attention."),
    later(108,"reminders","debit","Record expense","Time to track your expenses","Here’s your snoozed TrackX reminder.");

    val toggle get() = if (this == later) "daily" else name
}

internal class TrackXNotifications(private val ctx: Context) {
    companion object {
        private const val updateJobId = 2417
        var foreground = false
    }
    private val jobs = ctx.getSystemService(JobScheduler::class.java)
    private fun canCheckUpdates() = !BuildConfig.TRACKX_PLAY_DISTRIBUTION &&
        ctx.packageName == "com.srishanth.trackx" && owner != null &&
        on("enabled") && on("update") && available(Notice.update)

    private fun syncUpdateJob() {
        if (!canCheckUpdates()) { jobs.cancel(updateJobId); return }
        if (jobs.getPendingJob(updateJobId) == null) {
            val job = JobInfo.Builder(updateJobId, ComponentName(ctx, TrackXUpdateJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(43200000L, 7200000L)
                .setPersisted(true)
            if (Build.VERSION.SDK_INT >= 26) job.setRequiresBatteryNotLow(true)
            jobs.schedule(job.build())
        }
    }

    fun eligibleBackgroundUpdate(expected: String) = token == expected && !foreground && canCheckUpdates()

    fun startBackgroundUpdate(): String? {
        val expected = token ?: return null
        val now = System.currentTimeMillis()
        if (!eligibleBackgroundUpdate(expected) || now < store.getLong("githubRetry", 0) ||
            now - store.getLong("githubAttempt", 0) < 14400000L) return null
        store.edit().putLong("githubAttempt", now).commit()
        return expected
    }

    fun finishBackgroundUpdate(expected: String, payload: Map<*, *>?) {
        val retry = (payload?.get("retryAt") as? Number)?.toLong()
        if (retry != null) store.edit().putLong("githubRetry", retry).commit()
        if (eligibleBackgroundUpdate(expected) && payload != null) reportUpdate(payload)
    }

    private fun reportUpdate(args: Map<*, *>) {
        val version = args["version"] as? String ?: return
        val build = args["build"] as? Int ?: return
        val bytes = args["bytes"] as? Int ?: return
        if (canCheckUpdates() && version.matches(Regex("""\d+\.\d+\.\d+""")) && build > 0 && bytes > 0) {
            once(Notice.update, "release", "$version+$build", "TrackX v$version is available",
                "Build $build · " + (bytes / 1048576) + " MB")
        }
    }

    private val store = ctx.getSharedPreferences("trackx_notifications_v1", Context.MODE_PRIVATE)
    private val owner get() = store.getString("owner", null)
    private val token get() = store.getString("token", null)
    private val prefs get() = ctx.getSharedPreferences("trackx_notice_v1_$owner", Context.MODE_PRIVATE)
    private val nm = ctx.getSystemService(NotificationManager::class.java)
    private val alarms = ctx.getSystemService(AlarmManager::class.java)
    private val recurring = listOf(Notice.daily, Notice.weekly, Notice.monthly)
    private val timed = recurring + Notice.later
    private val toggles = listOf("enabled","daily","weekly","monthly","cash","digital","update","recovery","details","private")
    private val defaults = mapOf("dailyTime" to 1260,"weeklyTime" to 540,"monthlyTime" to 540,
        "weeklyDay" to 1,"snooze" to 30,"cashThreshold" to 20000,"digitalThreshold" to 50000)
    private val names = mapOf("reminders" to "Daily reminders","summaries" to "Financial summaries",
        "balances" to "Balance alerts","updates" to "Application updates","recovery" to "Transaction recovery")

    private fun on(key: String) = prefs.getBoolean(key, key == "private")
    private fun number(key: String) = prefs.getInt(key, defaults.getValue(key))
    private fun digest(value: String) = MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
        .joinToString("") { "%02x".format(it.toInt() and 255) }
    private fun channels() {
        if (Build.VERSION.SDK_INT >= 26) names.forEach { (id, name) ->
            nm.createNotificationChannel(NotificationChannel(id, name, NotificationManager.IMPORTANCE_LOW).apply {
                description = "Manage TrackX " + name.lowercase()
            })
        }
    }
    private fun available(n: Notice) = nm.areNotificationsEnabled() && (Build.VERSION.SDK_INT < 26 ||
        nm.getNotificationChannel(n.category)?.importance != NotificationManager.IMPORTANCE_NONE)

    private fun status(): Map<String, Any> {
        channels()
        return buildMap {
            toggles.forEach { put(it, on(it)) }
            defaults.keys.forEach { put(it, number(it)) }
            put("allowed", nm.areNotificationsEnabled())
            put("asked", store.getBoolean("asked", false))
            put("blocked", if (Build.VERSION.SDK_INT >= 26) names.filterKeys {
                nm.getNotificationChannel(it)?.importance == NotificationManager.IMPORTANCE_NONE
            }.values.toList() else emptyList<String>())
        }
    }

    fun call(method: String, args: Map<*, *>, activity: MainActivity): Any? {
        val uid = args["owner"] as? String
        val scope = args["scope"] as? String
        val key = if (uid != null && scope != null) digest("$scope:$uid") else null
        if (method == "bind") {
            if (owner != key) {
                clear()
                store.edit().putString("owner", key).putString("token", key?.let { UUID.randomUUID().toString() }).commit()
            }
            refresh()
            return null
        }
        if (method == "eraseAccount") {
            if (key == null) return null
            TrackXCustomReminders(ctx).eraseAccountForKey(key)
            val targetPrefs = ctx.getSharedPreferences("trackx_notice_v1_$key", Context.MODE_PRIVATE)
            clear()
            if (owner == key) {
                store.edit().remove("owner").remove("token").commit()
                syncUpdateJob()
            }
            targetPrefs.edit().clear().commit()
            if (Build.VERSION.SDK_INT >= 24) {
                ctx.deleteSharedPreferences("trackx_notice_v1_$key")
            }
            return null
        }
        if (key == null || owner != key) return null
        when (method) {
            "status" -> return status()
            "refresh" -> { refresh(); return status() }
            "system" -> {
                val path = if (Build.VERSION.SDK_INT >= 26)
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName)
                else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + ctx.packageName))
                activity.startActivity(path)
            }
            "request" -> {
                if (Build.VERSION.SDK_INT >= 33 && on("enabled") && !store.getBoolean("asked", false) &&
                    ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                    store.edit().putBoolean("asked", true).commit()
                    activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 971)
                }
            }
            "save" -> {
                val name = args["key"] as? String ?: return status()
                val value = args["value"]
                val range = when (name) {
                    "weeklyDay" -> 1..7
                    "snooze" -> 5..120
                    "cashThreshold","digitalThreshold" -> 1..100000000
                    else -> 0..1439
                }
                val edit = prefs.edit()
                if (name in toggles && value is Boolean) edit.putBoolean(name, value)
                if (name in defaults && value is Int && value in range) {
                    if (name.endsWith("Threshold") && value != number(name)) edit.remove("below_" + name.removeSuffix("Threshold"))
                    edit.putInt(name, value)
                }
                edit.commit()
                if (name in listOf("private","details")) Notice.entries.forEach { nm.cancel(it.id) }
                if (name in listOf("dailyTime","snooze")) cancel(Notice.later)
                recurring.filter { name == it.name + "Time" || name == "weeklyDay" && it == Notice.weekly }.forEach(::cancel)
                refresh()
                return status()
            }
            "route" -> return consume(activity.intent)
            "wallets" -> {
                wallet(Notice.cash, args["cash"] as? Int)
                wallet(Notice.digital, args["digital"] as? Int)
            }
            "recovery" -> {
                val id = args["operation"] as? String
                if (id == null) { nm.cancel(Notice.recovery.id); prefs.edit().remove("operation").commit() }
                else once(Notice.recovery, "operation", digest(id))
            }
            "update" -> reportUpdate(args)
            "preview" -> {
                val n = Notice.entries.firstOrNull { it.name == args["kind"] } ?: Notice.daily
                val debug = ctx.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0
                return (n == Notice.daily || debug && ctx.packageName.endsWith(".testing")) && post(n, preview = true)
            }
        }
        return null
    }

    fun refresh() {
        if (owner == null || !on("enabled")) { clear(); return }
        channels()
        syncUpdateJob()
        recurring.forEach { n ->
            if (!on(n.toggle) || !available(n)) cancel(n)
            else if (pending(n, 0, PendingIntent.FLAG_NO_CREATE) == null) schedule(n, next(n))
        }
        if (!on("daily") || !available(Notice.later)) cancel(Notice.later)
        Notice.entries.filter { !on(it.toggle) || !available(it) }.forEach { nm.cancel(it.id) }
    }

    private fun zone(n: Notice) = if (n in listOf(Notice.weekly, Notice.monthly)) TimeZone.getTimeZone("Asia/Kolkata")
        else TimeZone.getDefault()
    private fun next(n: Notice): Long {
        val now = System.currentTimeMillis()
        val minute = number(n.name + "Time")
        return Calendar.getInstance(zone(n)).apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, minute / 60)
            set(Calendar.MINUTE, minute % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            when (n) {
                Notice.weekly -> {
                    val day = (get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
                    add(Calendar.DATE, (number("weeklyDay") - day + 7) % 7)
                    if (timeInMillis <= now) add(Calendar.DATE, 7)
                }
                Notice.monthly -> {
                    set(Calendar.DAY_OF_MONTH, 1)
                    if (timeInMillis <= now) add(Calendar.MONTH, 1)
                }
                else -> if (timeInMillis <= now) add(Calendar.DATE, 1)
            }
        }.timeInMillis
    }
    private fun pending(n: Notice, at: Long, mode: Int) = PendingIntent.getBroadcast(ctx, n.id,
        Intent(ctx, TrackXNotificationReceiver::class.java).setAction("trackx.ALARM")
            .putExtra("kind", n.name).putExtra("at", at).putExtra("token", token),
        PendingIntent.FLAG_IMMUTABLE or mode)
    private fun schedule(n: Notice, at: Long) {
        val intent = pending(n, at, PendingIntent.FLAG_UPDATE_CURRENT) ?: return
        store.edit().putLong("alarm_" + n.name, at).commit()
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
    }
    private fun cancel(n: Notice) {
        pending(n, 0, PendingIntent.FLAG_NO_CREATE)?.let { alarms.cancel(it); it.cancel() }
        store.edit().remove("alarm_" + n.name).commit()
    }
    private fun clear() {
        jobs.cancel(updateJobId)
        timed.forEach(::cancel)
        Notice.entries.forEach { nm.cancel(it.id) }
        nm.cancel(150)
    }
    fun receive(intent: Intent) {
        if (owner == null || !on("enabled")) return
        if (intent.action in setOf(Intent.ACTION_BOOT_COMPLETED,Intent.ACTION_MY_PACKAGE_REPLACED,
                Intent.ACTION_TIME_CHANGED,Intent.ACTION_TIMEZONE_CHANGED)) {
            val later = store.getLong("alarm_later",0)
            timed.forEach(::cancel)
            refresh()
            if (on("daily") && available(Notice.later) && later > System.currentTimeMillis()) schedule(Notice.later,later)
            return
        }
        if (token == null || intent.getStringExtra("token") != token) return
        val at = intent.getLongExtra("at",0)
        val age = System.currentTimeMillis() - at
        if (intent.action == "trackx.SNOOZE") {
            if (on("daily") && available(Notice.daily) && age in 0..14400000 &&
                at == prefs.getLong("posted",-1) && at != prefs.getLong("snoozed",0)) {
                prefs.edit().putLong("snoozed",at).commit()
                nm.cancel(Notice.daily.id)
                schedule(Notice.later,System.currentTimeMillis() + number("snooze") * 60000L)
            }
            return
        }
        if (intent.action != "trackx.ALARM") return
        val n = timed.firstOrNull { it.name == intent.getStringExtra("kind") } ?: return
        if (at <= 0 || store.getLong("alarm_" + n.name,0) != at) return
        cancel(n)
        if (!on(n.toggle) || !available(n)) return
        val date = Calendar.getInstance(zone(n)).apply { timeInMillis = at }
        if (n == Notice.weekly) date.add(Calendar.DATE, -((date.get(Calendar.DAY_OF_WEEK) + 5) % 7))
        val cycle = date.get(Calendar.YEAR).toString() + "-" + date.get(Calendar.DAY_OF_YEAR)
        if (age in 0..14400000 && once(n,"last_" + n.name,cycle,at = at) && n == Notice.daily)
            prefs.edit().putLong("posted",at).commit()
        if (n != Notice.later) schedule(n,next(n))
    }
    private fun once(n: Notice, slot: String, key: String, title: String? = null, body: String? = null, at: Long = 0): Boolean {
        if (prefs.getString(slot,null) == key || !post(n,title,body,at)) return false
        prefs.edit().putString(slot,key).commit()
        return true
    }
    private fun wallet(n: Notice, paise: Int?) {
        if (!on("enabled") || !on(n.toggle) || paise == null || paise !in 0..100000000) return
        val threshold = number(n.name + "Threshold")
        val slot = "below_" + n.name
        if (paise >= threshold) {
            if (prefs.getBoolean(slot,false)) prefs.edit().remove(slot).commit()
            nm.cancel(n.id)
        } else if (!prefs.getBoolean(slot,false)) {
            val body = if (on("details")) "Balance " + money(paise) + " · Alert threshold " + money(threshold) else null
            if (post(n,body = body)) prefs.edit().putBoolean(slot,true).commit()
        }
    }
    private fun money(paise: Int) = "₹" + (paise / 100) + "." + (paise % 100).toString().padStart(2,'0')

    private fun open(n: Notice, route: String = n.route, at: Long = 0): PendingIntent =
        PendingIntent.getActivity(ctx, n.id * 10 + if (route == "notes") 1 else 0,
            Intent(ctx,MainActivity::class.java).setAction("trackx.OPEN")
                .setData(android.net.Uri.parse("trackx-notice://open/$token/$route"))
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("kind",n.name).putExtra("route",route).putExtra("token",token).putExtra("at",at),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private fun consume(intent: Intent?): Map<String, Any?>? {
        if (intent?.action != "trackx.OPEN") return null
        val route = intent.getStringExtra("route")
        val n = Notice.entries.firstOrNull { it.name == intent.getStringExtra("kind") }
        val valid = n != null && token != null && token == intent.getStringExtra("token") &&
            (route == n.route || n == Notice.update && route == "notes") && on("enabled") && on(n.toggle)
        intent.removeExtra("route")
        return if (valid) mapOf("route" to route, "at" to intent.getLongExtra("at", 0)) else null
    }

    @Suppress("DEPRECATION","MissingPermission")
    private fun post(n: Notice,title: String? = null,body: String? = null,at: Long = 0,preview: Boolean = false): Boolean {
        if (owner == null || !on("enabled") || !preview && !on(n.toggle)) return false
        channels()
        if (!available(n)) return false
        val heading = (if (preview) "Preview · " else if (ctx.packageName.endsWith(".testing")) "Testing · " else "") + (title ?: n.title)
        val message = if (preview) "Illustrative notification. " + n.text else body ?: n.text
        fun builder() = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx,n.category) else Notification.Builder(ctx)
        val public = builder().setSmallIcon(R.drawable.trackx_notification_small)
            .setContentTitle("TrackX notification").setContentText("Unlock to view the alert.").build()
        val base = builder().setSmallIcon(R.drawable.trackx_notification_small)
            .setColor(ctx.getColor(R.color.trackx_notification_accent)).setContentTitle(heading).setContentText(message)
            .setShowWhen(false).setOnlyAlertOnce(true).setAutoCancel(true)
            .setVisibility(if (on("private")) Notification.VISIBILITY_PRIVATE else Notification.VISIBILITY_PUBLIC).setPublicVersion(public)
        if (!preview) {
            val target = open(n, at = at)
            base.setContentIntent(target).addAction(Notification.Action.Builder(null,n.action,target).build())
            if (n == Notice.daily && at > 0) {
                val later = PendingIntent.getBroadcast(ctx,199,
                    Intent(ctx,TrackXNotificationReceiver::class.java).setAction("trackx.SNOOZE")
                        .setData(android.net.Uri.parse("trackx-notice://snooze/$token/$at"))
                        .putExtra("at",at).putExtra("token",token),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                base.addAction(Notification.Action.Builder(null,"Remind me later",later).build())
            }
            if (n == Notice.update) base.addAction(Notification.Action.Builder(null,"What's new",open(n,"notes")).build())
        }
        if (ctx.resources.configuration.fontScale <= 1.25f) {
            fun view(layout: Int, text: String) = RemoteViews(ctx.packageName,layout).apply {
                setTextViewText(R.id.trackx_notice_title,heading)
                setTextViewText(R.id.trackx_notice_message,text)
            }
            val compact = if (n in listOf(Notice.cash,Notice.digital)) n.text else message
            base.setStyle(Notification.DecoratedCustomViewStyle())
                .setCustomContentView(view(R.layout.trackx_notification_compact,compact))
                .setCustomBigContentView(view(R.layout.trackx_notification_expanded,message))
                .setCustomHeadsUpContentView(view(R.layout.trackx_notification_compact,compact))
        } else {
            base.setLargeIcon(BitmapFactory.decodeResource(ctx.resources,R.drawable.trackx_notification_logo))
                .setStyle(Notification.BigTextStyle().bigText(message))
        }
        return try { nm.notify(if (preview) 150 else n.id,base.build()); true } catch (_: SecurityException) { false }
    }
}

class TrackXNotificationReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context,intent: Intent) {
        TrackXNotifications(context).receive(intent)
    }
}
