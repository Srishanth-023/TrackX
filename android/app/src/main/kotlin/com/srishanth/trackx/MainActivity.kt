package com.srishanth.trackx

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterFragmentActivity() {
    private companion object {
        val crashHandlerRegistered = AtomicBoolean(false)
    }

    private var splashExited = Build.VERSION.SDK_INT < Build.VERSION_CODES.S
    private var launchHandoff: MethodChannel.Result? = null
    private val financialFiles by lazy { FinancialFiles(this) }
    private val appSecurity by lazy { TrackXAppSecurity(this) }
    private val e2eeKeyStore by lazy { TrackXE2eeKeyStore(applicationContext) }
    private val blockStoreBackup by lazy { TrackXBlockStoreBackup(applicationContext) }
    private val securityExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var lastScope: String? = null
    private var lastUid: String? = null

    @Deprecated("Receives the Android system document picker result.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!financialFiles.onResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onDestroy() {
        appSecurity.cancelBiometricPrompt()
        securityExecutor.shutdown()
        financialFiles.close()
        super.onDestroy()
    }

    private fun applyWindowPrivacy(secured: Boolean) {
        if (secured) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (crashHandlerRegistered.compareAndSet(false, true)) {
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            val prefs = applicationContext.getSharedPreferences("trackx_recovery_guard", MODE_PRIVATE)
            Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
                try {
                    val failures = prefs.getInt("consecutive_failures", 0)
                    prefs.edit()
                        .putInt("consecutive_failures", failures + 1)
                        .putString(
                            "last_native_crash",
                            "${throwable.javaClass.simpleName} @ ${System.currentTimeMillis()}"
                        )
                        .commit()
                } catch (_: Exception) {
                    // Never interfere with default crash propagation.
                }
                previous?.uncaughtException(thread, throwable)
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splash ->
                splash.remove()
                splashExited = true
                launchHandoff?.success(null)
                launchHandoff = null
            }
        }
    }

    override fun onResume() {
        super.onResume()
        TrackXNotifications.foreground = true
    }

    override fun onPause() {
        TrackXNotifications.foreground = false
        super.onPause()
    }

    private var notificationChannel: MethodChannel? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        notificationChannel?.invokeMethod("opened", null)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 971) {
            TrackXNotifications(this).refresh()
            notificationChannel?.invokeMethod("permission", null)
        }
    }

    private fun openExternalBrowser(
        url: String?,
        approved: Regex,
        invalidCode: String,
        invalidMessage: String,
        result: MethodChannel.Result,
    ) {
        if (url == null || !approved.matches(url)) {
            result.error(invalidCode, invalidMessage, null)
            return
        }
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            result.error("no_browser", "No browser is available.", null)
        } catch (_: SecurityException) {
            result.error("browser_blocked", "Android prevented opening the browser.", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        notificationChannel = MethodChannel(messenger, "trackx/notifications").also { channel ->
            channel.setMethodCallHandler { call, result ->
                try {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                    val custom = TrackXCustomReminders(this)
                    when (call.method) {
                        "syncCustomReminders" -> {
                            custom.sync(args)
                            result.success(null)
                        }
                        "consumeReminderActions" -> result.success(custom.consumeActions())
                        "clearCustomReminders" -> {
                            custom.clearAccount()
                            result.success(null)
                        }
                        "route" -> {
                            val customRoute = custom.consumeActivityRoute(this@MainActivity.intent)
                            result.success(
                                customRoute ?: TrackXNotifications(this).call(call.method, args, this)
                            )
                        }
                        "refresh" -> {
                            val res = TrackXNotifications(this).call(call.method, args, this)
                            custom.rescheduleAll()
                            result.success(res)
                        }
                        "clear" -> {
                            custom.clearAccount()
                            result.success(TrackXNotifications(this).call(call.method, args, this))
                        }
                        else -> result.success(TrackXNotifications(this).call(call.method, args, this))
                    }
                } catch (_: Exception) {
                    result.error("notifications", "Android notification settings could not be applied.", null)
                }
            }
        }
        financialFiles.register(messenger)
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
            } else if (call.method == "installedUpdateInfo" && packageName == "com.srishanth.trackx" && !BuildConfig.TRACKX_PLAY_DISTRIBUTION) {
                try {
                    result.success(readInstalledUpdateInfo(this))
                } catch (_: Exception) {
                    result.error("package_info", "Installed package metadata is unavailable.", null)
                }
            } else if (call.method == "openReleaseDownload" && packageName == "com.srishanth.trackx" && !BuildConfig.TRACKX_PLAY_DISTRIBUTION) {
                openExternalBrowser(
                    call.arguments as? String,
                    Regex("""https://github\.com/Srishanth-023/TrackX/releases/download/[vV]?\d+\.\d+\.\d+(?:%2B[\w.-]+|\+[\w.-]+)?/TrackX-v\d+\.\d+\.\d+\.apk"""),
                    "update_url",
                    "Unknown release download.",
                    result,
                )
            } else if (call.method == "openUpiPayment") {
                val raw = call.arguments as? String
                val uri = raw?.let { Uri.parse(it) }
                val pa = uri?.getQueryParameter("pa")?.trim()
                val pn = uri?.getQueryParameter("pn")?.trim()
                val cu = uri?.getQueryParameter("cu")?.trim()
                val am = uri?.getQueryParameter("am")?.trim()
                val validUpi = uri != null &&
                    uri.scheme == "upi" &&
                    uri.host == "pay" &&
                    pa != null &&
                    Regex("""^[A-Za-z0-9._-]+@[A-Za-z0-9.-]{2,}$""").matches(pa) &&
                    !pn.isNullOrEmpty() &&
                    cu == "INR" &&
                    (am == null || Regex("""^\d+(?:\.\d{1,2})?$""").matches(am))
                if (!validUpi) {
                    result.error("invalid_upi_uri", "UPI support configuration is invalid.", null)
                    return@setMethodCallHandler
                }
                val viewIntent = Intent(Intent.ACTION_VIEW, uri)
                if (viewIntent.resolveActivity(packageManager) == null) {
                    result.error("no_upi_app", "No compatible UPI app is installed on this device.", null)
                    return@setMethodCallHandler
                }
                try {
                    startActivity(Intent.createChooser(viewIntent, "Support TrackX via UPI"))
                    result.success(null)
                } catch (_: ActivityNotFoundException) {
                    result.error("no_upi_app", "No compatible UPI app is installed on this device.", null)
                } catch (_: SecurityException) {
                    result.error("upi_blocked", "Android prevented opening the UPI payment app.", null)
                }
            } else {
                result.notImplemented()
            }
        }
        val appearance = getSharedPreferences("trackx_appearance", MODE_PRIVATE)
        MethodChannel(messenger, "trackx/appearance").setMethodCallHandler { call, result ->
            when (call.method) {
                "read" -> {
                    val mode = try {
                        appearance.getString("mode", null)
                    } catch (_: ClassCastException) {
                        null
                    }
                    result.success(mode)
                }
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

        val recoveryPrefs = getSharedPreferences("trackx_recovery_guard", MODE_PRIVATE)
        val uiStatePrefs = getSharedPreferences("trackx_ui_state", MODE_PRIVATE)
        MethodChannel(messenger, "trackx/recovery").setMethodCallHandler { call, result ->
            when (call.method) {
                "beginStartup" -> {
                    val failures = recoveryPrefs.getInt("consecutive_failures", 0)
                    val lastCrash = recoveryPrefs.getString("last_native_crash", null)
                    recoveryPrefs.edit().putInt("consecutive_failures", failures + 1).apply()
                    result.success(
                        mapOf(
                            "consecutiveFailures" to failures,
                            "lastNativeCrash" to lastCrash
                        )
                    )
                }
                "markHealthy" -> {
                    recoveryPrefs.edit()
                        .putInt("consecutive_failures", 0)
                        .remove("last_native_crash")
                        .apply()
                    result.success(null)
                }
                "resetPreferences" -> {
                    appearance.edit().clear().apply()
                    uiStatePrefs.edit().clear().apply()
                    result.success(null)
                }
                "readUiState" -> {
                    val raw = try {
                        uiStatePrefs.getString("shell_state", null)
                    } catch (_: ClassCastException) {
                        null
                    }
                    result.success(raw)
                }
                "writeUiState" -> {
                    val payload = call.arguments as? String
                    if (payload != null && payload.length <= 2048) {
                        uiStatePrefs.edit().putString("shell_state", payload).apply()
                        result.success(null)
                    } else {
                        result.error("ui-state", "Invalid UI state payload.", null)
                    }
                }
                "clearUiState" -> {
                    uiStatePrefs.edit().clear().apply()
                    result.success(null)
                }
                "isDeletionPending" -> {
                    val scope = call.argument<String>("scope") ?: ""
                    val uid = call.argument<String>("uid") ?: ""
                    val key = if (scope.isEmpty() || uid.isEmpty()) null else "deletion_pending_${scope}_$uid"
                    result.success(if (key == null) false else recoveryPrefs.getBoolean(key, false))
                }
                "setDeletionPending" -> {
                    val scope = call.argument<String>("scope") ?: ""
                    val uid = call.argument<String>("uid") ?: ""
                    val pending = call.argument<Boolean>("pending") == true
                    if (scope.isNotEmpty() && uid.isNotEmpty()) {
                        val key = "deletion_pending_${scope}_$uid"
                        recoveryPrefs.edit().apply {
                            if (pending) putBoolean(key, true) else remove(key)
                        }.commit()
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val tutorialPrefs = getSharedPreferences("trackx_tutorial", MODE_PRIVATE)
        MethodChannel(messenger, "trackx/tutorial").setMethodCallHandler { call, result ->
            if (call.method == "clearAllMockForTestingReset") {
                if (packageName != "com.srishanth.trackx.testing") {
                    result.error("tutorial", "Not permitted outside testing.", null)
                    return@setMethodCallHandler
                }
                tutorialPrefs.edit().clear().apply()
                result.success(null)
                return@setMethodCallHandler
            }
            val scope = call.argument<String>("scope")
            val uid = call.argument<String>("uid")
            if (scope.isNullOrEmpty() || uid.isNullOrEmpty()) {
                result.error("tutorial", "Missing account scope.", null)
                return@setMethodCallHandler
            }
            val key = MessageDigest.getInstance("SHA-256")
                .digest("$scope/$uid".toByteArray())
                .joinToString("") { "%02x".format(it) }
            when (call.method) {
                "read" -> {
                    val raw = try {
                        tutorialPrefs.getString(key, null)
                    } catch (_: ClassCastException) {
                        null
                    }
                    result.success(raw)
                }
                "write" -> {
                    val payload = call.argument<String>("payload")
                    if (payload != null && payload.length <= 4096) {
                        tutorialPrefs.edit().putString(key, payload).apply()
                        result.success(null)
                    } else {
                        result.error("tutorial", "Invalid tutorial payload.", null)
                    }
                }
                "clear" -> {
                    tutorialPrefs.edit().remove(key).apply()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val transactionPrefs = getSharedPreferences("trackx_transaction_prefs", MODE_PRIVATE)
        val validWalletPattern = Regex("""^(cash|digital|dw_[0-9a-f]{12})$""")
        MethodChannel(messenger, "trackx/transaction-preferences").setMethodCallHandler { call, result ->
            if (call.method == "clearAllMockForTestingReset") {
                if (packageName != "com.srishanth.trackx.testing") {
                    result.error("preferences", "Not permitted outside testing.", null)
                    return@setMethodCallHandler
                }
                transactionPrefs.edit().clear().apply()
                result.success(null)
                return@setMethodCallHandler
            }
            val scope = call.argument<String>("scope")
            val uid = call.argument<String>("uid")
            if (scope.isNullOrEmpty() || uid.isNullOrEmpty()) {
                result.error("preferences", "Missing account scope.", null)
                return@setMethodCallHandler
            }
            val key = MessageDigest.getInstance("SHA-256")
                .digest("$scope/$uid".toByteArray())
                .joinToString("") { "%02x".format(it) }
            when (call.method) {
                "read" -> {
                    val value = try {
                        transactionPrefs.getString(key, null)
                    } catch (_: ClassCastException) {
                        null
                    }
                    result.success(value)
                }
                "write" -> {
                    val walletId = call.argument<String>("walletId")
                    when {
                        walletId.isNullOrEmpty() -> {
                            transactionPrefs.edit().remove(key).apply()
                            result.success(null)
                        }
                        validWalletPattern.matches(walletId) -> {
                            transactionPrefs.edit().putString(key, walletId).apply()
                            result.success(null)
                        }
                        else -> result.error("preferences", "Invalid default wallet ID.", null)
                    }
                }
                "readBalanceVisibility" -> result.success(transactionPrefs.getBoolean("balance_visible_$key", false))
                "writeBalanceVisibility" -> {
                    val visible = call.argument<Boolean>("visible")
                    if (visible == null) result.error("preferences", "Missing visibility preference.", null)
                    else {
                        transactionPrefs.edit().putBoolean("balance_visible_$key", visible).apply()
                        result.success(null)
                    }
                }
                "clear" -> {
                    transactionPrefs.edit().remove(key).remove("balance_visible_$key").apply()
                    result.success(null)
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
                    "clearAccount" -> {
                        store.clearAccount(projectId, uid)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("recovery-storage", "TrackX could not access the retry record.", null)
            }
        }

        MethodChannel(messenger, "trackx/app-security").setMethodCallHandler { call, result ->
            val scope = call.argument<String>("scope")
            val uid = call.argument<String>("uid")
            when (call.method) {
                "applyWindowPrivacy" -> {
                    val secured = call.argument<Boolean>("secured") == true
                    applyWindowPrivacy(secured)
                    result.success(null)
                    return@setMethodCallHandler
                }
                "cancelBiometrics" -> {
                    appSecurity.cancelBiometricPrompt()
                    result.success(null)
                    return@setMethodCallHandler
                }
                "clearAllMockForTestingReset" -> {
                    if (packageName != "com.srishanth.trackx.testing") {
                        result.error("app-security", "Not permitted outside testing.", null)
                        return@setMethodCallHandler
                    }
                    securityExecutor.execute {
                        try {
                            appSecurity.clearAllMockForTestingReset()
                            mainHandler.post {
                                applyWindowPrivacy(false)
                                result.success(null)
                            }
                        } catch (_: Exception) {
                            mainHandler.post {
                                result.error("app-security", "Could not reset testing security.", null)
                            }
                        }
                    }
                    return@setMethodCallHandler
                }
                "authenticateBiometrics" -> {
                    if (scope == null || uid == null) {
                        result.error("app-security", "Missing account scope.", null)
                        return@setMethodCallHandler
                    }
                    val enabling = call.argument<Boolean>("enabling") == true
                    val title = call.argument<String>("title") ?: "Unlock TrackX"
                    val subtitle = call.argument<String>("subtitle") ?: "Confirm your identity to continue"
                    appSecurity.authenticateBiometrics(scope, uid, enabling, title, subtitle) { payload ->
                        result.success(payload)
                    }
                    return@setMethodCallHandler
                }
            }

            if (scope == null || uid == null) {
                result.error("app-security", "Missing account scope.", null)
                return@setMethodCallHandler
            }
            lastScope = scope
            lastUid = uid
            securityExecutor.execute {
                try {
                    val response: Any? = when (call.method) {
                        "status" -> appSecurity.status(scope, uid)
                        "markSetupSkipped" -> appSecurity.markSetupSkipped(scope, uid)
                        "setupPin" -> appSecurity.setupPin(
                            scope,
                            uid,
                            requireNotNull(call.argument<String>("pin")),
                        )
                        "verifyPin" -> appSecurity.verifyPin(
                            scope,
                            uid,
                            requireNotNull(call.argument<String>("pin")),
                        )
                        "resetPinAfterRecovery" -> appSecurity.resetPinAfterRecovery(
                            scope,
                            uid,
                            requireNotNull(call.argument<String>("pin")),
                        )
                        "setAppLockEnabled" -> appSecurity.setAppLockEnabled(
                            scope,
                            uid,
                            call.argument<Boolean>("enabled") == true,
                        )
                        "disableBiometrics" -> appSecurity.disableBiometrics(scope, uid)
                        "setAutoLockSeconds" -> appSecurity.setAutoLockSeconds(
                            scope,
                            uid,
                            call.argument<Int>("seconds") ?: 60,
                        )
                        "setHideAppPreview" -> appSecurity.setHideAppPreview(
                            scope,
                            uid,
                            call.argument<Boolean>("hide") == true,
                        )
                        "clearScope" -> {
                            appSecurity.clearScope(scope, uid)
                            null
                        }
                        else -> null
                    }
                    if (call.method in setOf(
                            "status",
                            "markSetupSkipped",
                            "setupPin",
                            "verifyPin",
                            "resetPinAfterRecovery",
                            "setAppLockEnabled",
                            "disableBiometrics",
                            "setAutoLockSeconds",
                            "setHideAppPreview",
                            "clearScope",
                        )
                    ) {
                        mainHandler.post { result.success(response) }
                    } else {
                        mainHandler.post { result.notImplemented() }
                    }
                } catch (_: Exception) {
                    mainHandler.post {
                        result.error("app-security", "TrackX could not update security settings.", null)
                    }
                }
            }
        }

        MethodChannel(
            messenger, "trackx/e2ee-keys", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method == "clearAllMockForTestingReset") {
                if (packageName != "com.srishanth.trackx.testing") {
                    result.error("e2ee-keys", "Not permitted outside testing.", null)
                    return@setMethodCallHandler
                }
                try {
                    e2eeKeyStore.clearAllMockForTestingReset()
                    result.success(null)
                } catch (_: Exception) {
                    result.error("e2ee-keys", "Could not reset testing keys.", null)
                }
                return@setMethodCallHandler
            }
            val scope = call.argument<String>("scope")
            val uid = call.argument<String>("uid")
            if (scope.isNullOrEmpty() || uid.isNullOrEmpty()) {
                result.error("e2ee-keys", "Missing account scope.", null)
                return@setMethodCallHandler
            }
            try {
                when (call.method) {
                    "read" -> result.success(e2eeKeyStore.read(scope, uid))
                    "write" -> {
                        val payload = requireNotNull(call.argument<String>("payload"))
                        e2eeKeyStore.write(scope, uid, payload)
                        result.success(null)
                    }
                    "clearScope" -> {
                        e2eeKeyStore.clearScope(scope, uid)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("e2ee-keys", "TrackX could not access device encryption keys.", null)
            }
        }

        MethodChannel(messenger, "trackx/e2ee-blockstore").setMethodCallHandler { call, result ->
            if (call.method == "clearAllMockForTestingReset") {
                if (packageName != "com.srishanth.trackx.testing") {
                    result.error("e2ee-blockstore", "Not permitted outside testing.", null)
                    return@setMethodCallHandler
                }
                blockStoreBackup.clearAllForTestingReset { deleted ->
                    result.success(deleted)
                }
                return@setMethodCallHandler
            }
            if (call.method == "checkAvailability") {
                blockStoreBackup.checkAvailability { status ->
                    result.success(status)
                }
                return@setMethodCallHandler
            }
            val scope = call.argument<String>("scope")
            val uid = call.argument<String>("uid")
            if (scope.isNullOrEmpty() || uid.isNullOrEmpty()) {
                result.error("e2ee-blockstore", "Missing account scope.", null)
                return@setMethodCallHandler
            }
            try {
                when (call.method) {
                    "storeRecovery" -> {
                        val payload = requireNotNull(call.argument<String>("payload"))
                        blockStoreBackup.storeRecovery(
                            scope = scope,
                            uid = uid,
                            payload = payload,
                            onComplete = { response -> result.success(response) },
                            onError = { code, message -> result.error(code, message, null) },
                        )
                    }
                    "retrieveRecovery" -> {
                        blockStoreBackup.retrieveRecovery(scope, uid) { response ->
                            result.success(response)
                        }
                    }
                    "deleteRecovery" -> {
                        blockStoreBackup.deleteRecovery(scope, uid) { deleted ->
                            result.success(deleted)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("e2ee-blockstore", "TrackX could not access automatic recovery backup.", null)
            }
        }
    }
}

@Suppress("DEPRECATION")
internal fun readInstalledUpdateInfo(context: android.content.Context): Map<String, Any?> {
    val modern = Build.VERSION.SDK_INT >= 28
    val flags = if (modern) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
    val info = context.packageManager.getPackageInfo(context.packageName, flags)
    val signatures = if (modern) info.signingInfo?.apkContentsSigners else info.signatures
    val certificate = signatures?.singleOrNull()?.let { signature ->
        MessageDigest.getInstance("SHA-256").digest(signature.toByteArray())
            .joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
    }
    return mapOf(
        "applicationId" to context.packageName,
        "version" to info.versionName,
        "build" to if (modern) info.longVersionCode else info.versionCode.toLong(),
        "sdk" to Build.VERSION.SDK_INT,
        "abis" to Build.SUPPORTED_ABIS.toList(),
        "certificate" to certificate
    )
}
