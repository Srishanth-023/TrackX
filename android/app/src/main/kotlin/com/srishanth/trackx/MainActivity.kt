package com.srishanth.trackx

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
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
