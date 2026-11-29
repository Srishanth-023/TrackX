package com.srishanth.trackx

import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    private var splashExited = Build.VERSION.SDK_INT < Build.VERSION_CODES.S
    private var launchHandoff: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splash ->
                splash.remove()
                splashExited = true
                launchHandoff?.success(null)
                launchHandoff = null
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        registerDevelopmentWorkspace(messenger)
        MethodChannel(messenger, "trackx/launch").setMethodCallHandler { call, result ->
            when {
                call.method != "awaitSplashExit" -> result.notImplemented()
                splashExited -> result.success(null)
                else -> launchHandoff = result
            }
        }
        MethodChannel(messenger, "trackx/package").setMethodCallHandler { call, result ->
            if (call.method == "version") {
                @Suppress("DEPRECATION")
                val info = packageManager.getPackageInfo(packageName, 0)
                @Suppress("DEPRECATION")
                val build = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                result.success(mapOf("version" to info.versionName, "build" to build.toString()))
            } else {
                result.notImplemented()
            }
        }
        val appearance = getSharedPreferences("trackx_appearance", MODE_PRIVATE)
        MethodChannel(messenger, "trackx/appearance").setMethodCallHandler { call, result ->
            when (call.method) {
                "read" -> result.success(appearance.getString("mode", null))
                "write" -> {
                    val mode = call.arguments as? String
                    if (mode in setOf("light", "dark", "system")) {
                        appearance.edit().putString("mode", mode).apply()
                        result.success(null)
                    } else {
                        result.error("appearance-mode", "Unsupported appearance mode.", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        val store = PendingLedgerStorage(applicationContext.noBackupFilesDir)
        MethodChannel(
            messenger, "trackx/pending-ledger", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                val projectId = requireNotNull(call.argument<String>("projectId"))
                val uid = requireNotNull(call.argument<String>("uid"))
                when (call.method) {
                    "read" -> result.success(store.read(projectId, uid))
                    "write" -> {
                        store.write(projectId, uid, requireNotNull(call.argument<String>("payload")))
                        result.success(null)
                    }
                    "clear" -> {
                        store.clear(projectId, uid, requireNotNull(call.argument<String>("payload")))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("recovery-storage", "TrackX could not access the retry record.", null)
            }
        }
    }
}
