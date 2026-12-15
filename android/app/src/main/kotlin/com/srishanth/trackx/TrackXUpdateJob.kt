package com.srishanth.trackx

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** Public GitHub checks only. This engine registers no app plugins or Firebase services. */
class TrackXUpdateJob : JobService() {
    private var running: JobParameters? = null
    private var engine: FlutterEngine? = null
    private val handler = Handler(Looper.getMainLooper())
    private val watchdog = Runnable { running?.let { finish(it) } }

    override fun onStartJob(params: JobParameters): Boolean {
        if (BuildConfig.TRACKX_PLAY_DISTRIBUTION) return false
        val notifications = TrackXNotifications(this)
        val account = notifications.startBackgroundUpdate() ?: return false
        running = params
        handler.postDelayed(watchdog, 45000)
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationCompleteAsync(applicationContext, null, handler) {
                if (running !== params) return@ensureInitializationCompleteAsync
                if (!notifications.eligibleBackgroundUpdate(account)) {
                    finish(params)
                    return@ensureInitializationCompleteAsync
                }
                try {
                    val flutter = FlutterEngine(applicationContext, null, false)
                    engine = flutter
                    val messenger = flutter.dartExecutor.binaryMessenger
                    MethodChannel(messenger, "trackx/package").setMethodCallHandler { call, result ->
                        if (call.method == "installedUpdateInfo") result.success(readInstalledUpdateInfo(this))
                        else result.notImplemented()
                    }
                    MethodChannel(messenger, "trackx/background-update").setMethodCallHandler { call, result ->
                        if (call.method != "finish") {
                            result.notImplemented()
                        } else {
                            try {
                                notifications.finishBackgroundUpdate(account, call.arguments as? Map<*, *>)
                                result.success(null)
                            } finally {
                                handler.post { if (running === params) finish(params) }
                            }
                        }
                    }
                    flutter.dartExecutor.executeDartEntrypoint(
                        DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "trackxNotificationUpdate")
                    )
                } catch (_: Exception) {
                    finish(params)
                }
            }
        } catch (_: Exception) {
            finish(params)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (running === params) release()
        return false
    }

    private fun finish(params: JobParameters) {
        release()
        jobFinished(params, false)
    }

    private fun release() {
        running = null
        handler.removeCallbacks(watchdog)
        engine?.destroy()
        engine = null
    }
}
