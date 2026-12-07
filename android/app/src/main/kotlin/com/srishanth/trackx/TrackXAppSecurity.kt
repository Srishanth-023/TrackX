package com.srishanth.trackx

import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.UnrecoverableKeyException
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec

internal class TrackXAppSecurity(private val activity: FragmentActivity) {
    private companion object {
        val stateLock = Any()
        const val SEAL_KEY_ALIAS = "trackx-app-security-seal-v1"
        const val BIO_KEY_PREFIX = "trackx-app-bio-v1-"
        const val IV_SIZE = 12
        const val KDF_ITERATIONS = 210000
        const val KDF_BITS = 256
        val pinPattern = Regex("""^\d{6}$""")
        val validAutoLockSeconds = setOf(0, 30, 60, 300, 900)
    }

    private data class SecurityRecord(
        val pinSalt: String? = null,
        val pinHash: String? = null,
        val pinKdf: String? = null,
        val pinIterations: Int = KDF_ITERATIONS,
        val appLockEnabled: Boolean = false,
        val biometricsEnabled: Boolean = false,
        val setupPrompted: Boolean = false,
        val autoLockSeconds: Int = 60,
        val hideAppPreview: Boolean = true,
        val failedAttempts: Int = 0,
        val remainingCooldownMs: Long = 0L,
        val lastElapsedMs: Long = 0L,
        val lastWallMs: Long = 0L,
        val lastBootCount: Int = -1,
        val biometricInvalidated: Boolean = false,
    ) {
        val hasPin: Boolean
            get() = !pinSalt.isNullOrEmpty() && !pinHash.isNullOrEmpty() && !pinKdf.isNullOrEmpty()
    }

    private var activePrompt: BiometricPrompt? = null

    private fun scopeDigest(scope: String, uid: String): String {
        require(scope.matches(Regex("""[a-z][a-z0-9_-]{1,24}""")))
        require(uid.isNotEmpty() && uid.length <= 128)
        return MessageDigest.getInstance("SHA-256")
            .digest("$scope:$uid".toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
    }

    private fun recordFile(scope: String, uid: String): AtomicFile {
        val digest = scopeDigest(scope, uid)
        return AtomicFile(File(activity.noBackupFilesDir, "trackx-sec-v1-$digest"))
    }

    private fun bioKeyAlias(scope: String, uid: String): String =
        "$BIO_KEY_PREFIX${scopeDigest(scope, uid).take(32)}"

    private fun sealKey(create: Boolean): SecretKey {
        val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keystore.getKey(SEAL_KEY_ALIAS, null)
        if (existing is SecretKey) return existing
        check(create) { "Security seal key unavailable." }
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

    private fun readRecord(scope: String, uid: String): SecurityRecord {
        val file = recordFile(scope, uid)
        val bytes = try {
            file.readFully()
        } catch (error: FileNotFoundException) {
            if (file.baseFile.exists()) throw error
            return SecurityRecord()
        }
        if (bytes.size <= IV_SIZE + 16) return SecurityRecord()
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                sealKey(create = false),
                GCMParameterSpec(128, bytes, 0, IV_SIZE)
            )
            cipher.updateAAD("$scope:$uid".toByteArray(Charsets.UTF_8))
            val plain = cipher.doFinal(bytes, IV_SIZE, bytes.size - IV_SIZE).toString(Charsets.UTF_8)
            val json = JSONObject(plain)
            SecurityRecord(
                pinSalt = json.optString("pinSalt").takeIf { it.isNotEmpty() },
                pinHash = json.optString("pinHash").takeIf { it.isNotEmpty() },
                pinKdf = json.optString("pinKdf").takeIf { it.isNotEmpty() },
                pinIterations = json.optInt("pinIterations", KDF_ITERATIONS),
                appLockEnabled = json.optBoolean("appLockEnabled", false),
                biometricsEnabled = json.optBoolean("biometricsEnabled", false),
                setupPrompted = json.optBoolean("setupPrompted", false),
                autoLockSeconds = json.optInt("autoLockSeconds", 60)
                    .let { if (it in validAutoLockSeconds) it else 60 },
                hideAppPreview = json.optBoolean("hideAppPreview", true),
                failedAttempts = json.optInt("failedAttempts", 0).coerceAtLeast(0),
                remainingCooldownMs = json.optLong("remainingCooldownMs", 0L).coerceAtLeast(0L),
                lastElapsedMs = json.optLong("lastElapsedMs", 0L).coerceAtLeast(0L),
                lastWallMs = json.optLong("lastWallMs", 0L).coerceAtLeast(0L),
                lastBootCount = json.optInt("lastBootCount", -1),
                biometricInvalidated = json.optBoolean("biometricInvalidated", false),
            )
        } catch (_: Exception) {
            SecurityRecord()
        }
    }

    private fun writeRecord(scope: String, uid: String, record: SecurityRecord) {
        val json = JSONObject().apply {
            if (record.pinSalt != null) put("pinSalt", record.pinSalt)
            if (record.pinHash != null) put("pinHash", record.pinHash)
            if (record.pinKdf != null) put("pinKdf", record.pinKdf)
            put("pinIterations", record.pinIterations)
            put("appLockEnabled", record.appLockEnabled)
            put("biometricsEnabled", record.biometricsEnabled)
            put("setupPrompted", record.setupPrompted)
            put("autoLockSeconds", record.autoLockSeconds)
            put("hideAppPreview", record.hideAppPreview)
            put("failedAttempts", record.failedAttempts)
            put("remainingCooldownMs", record.remainingCooldownMs)
            put("lastElapsedMs", record.lastElapsedMs)
            put("lastWallMs", record.lastWallMs)
            put("lastBootCount", record.lastBootCount)
            put("biometricInvalidated", record.biometricInvalidated)
        }
        val data = json.toString().toByteArray(Charsets.UTF_8)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, sealKey(create = true))
        cipher.updateAAD("$scope:$uid".toByteArray(Charsets.UTF_8))
        val sealed = cipher.iv + cipher.doFinal(data)
        val file = recordFile(scope, uid)
        val stream = file.startWrite()
        try {
            stream.write(sealed)
            file.finishWrite(stream)
        } catch (error: Exception) {
            file.failWrite(stream)
            throw error
        }
    }

    private fun bootCount(): Int = try {
        Settings.Global.getInt(activity.contentResolver, Settings.Global.BOOT_COUNT, -1)
    } catch (_: Exception) {
        -1
    }

    private fun settleCooldown(record: SecurityRecord): SecurityRecord {
        if (record.remainingCooldownMs <= 0L) return record
        val nowElapsed = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        val nowBoot = bootCount()
        val sameBoot = nowElapsed >= record.lastElapsedMs &&
            (record.lastBootCount == -1 || nowBoot == -1 || nowBoot == record.lastBootCount)
        val deltaMs = if (sameBoot) {
            (nowElapsed - record.lastElapsedMs).coerceAtLeast(0L)
        } else {
            // Preserve remaining cooldown across device reboots and resist clock rollbacks.
            if (nowWall > record.lastWallMs) (nowWall - record.lastWallMs) else 0L
        }
        val remaining = (record.remainingCooldownMs - deltaMs).coerceAtLeast(0L)
        return record.copy(
            remainingCooldownMs = remaining,
            lastElapsedMs = nowElapsed,
            lastWallMs = nowWall,
            lastBootCount = nowBoot,
        )
    }

    private fun cooldownForAttempts(attempts: Int): Long = when {
        attempts < 5 -> 0L
        attempts == 5 -> 30_000L
        attempts == 6 -> 60_000L
        attempts == 7 -> 300_000L
        else -> 900_000L
    }

    private fun derivePinHash(
        pin: String,
        saltBytes: ByteArray,
        algorithm: String,
        iterations: Int,
    ): ByteArray {
        val chars = pin.toCharArray()
        val spec = PBEKeySpec(chars, saltBytes, iterations, KDF_BITS)
        return try {
            SecretKeyFactory.getInstance(algorithm).generateSecret(spec).encoded
        } finally {
            chars.fill('\u0000')
            spec.clearPassword()
        }
    }

    private fun hashNewPin(pin: String): Triple<String, String, String> {
        require(pinPattern.matches(pin))
        val saltBytes = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val algorithm = if (Build.VERSION.SDK_INT >= 26) {
            "PBKDF2WithHmacSHA256"
        } else {
            "PBKDF2WithHmacSHA1"
        }
        val digest = derivePinHash(pin, saltBytes, algorithm, KDF_ITERATIONS)
        return Triple(
            Base64.encodeToString(saltBytes, Base64.NO_WRAP),
            Base64.encodeToString(digest, Base64.NO_WRAP),
            algorithm,
        )
    }

    private fun matchesPin(pin: String, record: SecurityRecord): Boolean {
        if (!pinPattern.matches(pin) || !record.hasPin) return false
        val salt = Base64.decode(record.pinSalt, Base64.NO_WRAP)
        val expected = Base64.decode(record.pinHash, Base64.NO_WRAP)
        val candidate = derivePinHash(pin, salt, record.pinKdf!!, record.pinIterations)
        return MessageDigest.isEqual(expected, candidate)
    }

    private fun biometricCapability(): Pair<Boolean, Boolean> {
        val manager = BiometricManager.from(activity)
        return when (manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)) {
            BiometricManager.BIOMETRIC_SUCCESS -> true to true
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> true to false
            else -> false to false
        }
    }

    private fun deleteBiometricKey(alias: String) {
        try {
            val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            if (keystore.containsAlias(alias)) {
                keystore.deleteEntry(alias)
            }
        } catch (_: Exception) {
            // Best-effort keystore cleanup.
        }
    }

    private fun createOrGetBiometricKey(alias: String, create: Boolean): SecretKey? {
        val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = try {
            keystore.getKey(alias, null)
        } catch (_: UnrecoverableKeyException) {
            deleteBiometricKey(alias)
            null
        }
        if (existing is SecretKey) return existing
        if (!create) return null
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            val builder = KeyGenParameterSpec.Builder(
                alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true)
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setUserAuthenticationParameters(
                    0,
                    KeyProperties.AUTH_BIOMETRIC_STRONG
                )
            }
            init(builder.build())
            generateKey()
        }
    }

    private fun initBiometricCipher(scope: String, uid: String, createIfMissing: Boolean): Cipher? {
        val alias = bioKeyAlias(scope, uid)
        val key = createOrGetBiometricKey(alias, create = createIfMissing) ?: return null
        return try {
            Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.ENCRYPT_MODE, key)
            }
        } catch (_: KeyPermanentlyInvalidatedException) {
            deleteBiometricKey(alias)
            null
        } catch (_: UnrecoverableKeyException) {
            deleteBiometricKey(alias)
            null
        }
    }

    private fun checkEnrollmentAndStatus(scope: String, uid: String): Map<String, Any> =
        synchronized(stateLock) {
            val (supported, enrolled) = biometricCapability()
            var record = settleCooldown(readRecord(scope, uid))
            var changed = false
            if (record.biometricsEnabled) {
                if (!supported || !enrolled || !record.hasPin) {
                    record = record.copy(
                        biometricsEnabled = false,
                        biometricInvalidated = record.hasPin && (record.biometricInvalidated || !enrolled),
                    )
                    changed = true
                } else {
                    val cipher = initBiometricCipher(scope, uid, createIfMissing = false)
                    if (cipher == null) {
                        record = record.copy(
                            biometricsEnabled = false,
                            biometricInvalidated = true,
                        )
                        changed = true
                    }
                }
            }
            if (changed || record.remainingCooldownMs > 0L) {
                writeRecord(scope, uid, record)
            }
            val lockoutSec = ((record.remainingCooldownMs + 999L) / 1000L).toInt()
            mapOf(
                "supported" to supported,
                "enrolled" to enrolled,
                "hasPin" to record.hasPin,
                "appLockEnabled" to (record.hasPin && record.appLockEnabled),
                "biometricsEnabled" to (record.hasPin && record.biometricsEnabled && supported && enrolled),
                "setupPrompted" to record.setupPrompted,
                "autoLockSeconds" to record.autoLockSeconds,
                "hideAppPreview" to record.hideAppPreview,
                "failedAttempts" to record.failedAttempts,
                "lockoutRemainingSeconds" to lockoutSec,
                "biometricInvalidated" to record.biometricInvalidated,
            )
        }

    fun status(scope: String, uid: String): Map<String, Any> = checkEnrollmentAndStatus(scope, uid)

    fun markSetupSkipped(scope: String, uid: String): Map<String, Any> {
        synchronized(stateLock) {
            val current = settleCooldown(readRecord(scope, uid))
            writeRecord(scope, uid, current.copy(setupPrompted = true))
        }
        return checkEnrollmentAndStatus(scope, uid)
    }

    fun setupPin(scope: String, uid: String, pin: String): Map<String, Any> {
        synchronized(stateLock) {
            val current = settleCooldown(readRecord(scope, uid))
            val (salt, hash, kdf) = hashNewPin(pin)
            val updated = current.copy(
                pinSalt = salt,
                pinHash = hash,
                pinKdf = kdf,
                pinIterations = KDF_ITERATIONS,
                appLockEnabled = true,
                setupPrompted = true,
                failedAttempts = 0,
                remainingCooldownMs = 0L,
                lastElapsedMs = SystemClock.elapsedRealtime(),
                lastWallMs = System.currentTimeMillis(),
                lastBootCount = bootCount(),
            )
            writeRecord(scope, uid, updated)
        }
        return checkEnrollmentAndStatus(scope, uid)
    }

    fun verifyPin(scope: String, uid: String, pin: String): Map<String, Any> {
        synchronized(stateLock) {
            val settled = settleCooldown(readRecord(scope, uid))
            if (!settled.hasPin) {
                return mapOf(
                    "verified" to false,
                    "hasPin" to false,
                    "failedAttempts" to 0,
                    "lockoutRemainingSeconds" to 0,
                )
            }
            if (settled.remainingCooldownMs > 0L) {
                writeRecord(scope, uid, settled)
                val lockoutSec = ((settled.remainingCooldownMs + 999L) / 1000L).toInt()
                return mapOf(
                    "verified" to false,
                    "hasPin" to true,
                    "failedAttempts" to settled.failedAttempts,
                    "lockoutRemainingSeconds" to lockoutSec,
                )
            }
            val nowElapsed = SystemClock.elapsedRealtime()
            val nowWall = System.currentTimeMillis()
            val nowBoot = bootCount()
            if (matchesPin(pin, settled)) {
                val cleared = settled.copy(
                    failedAttempts = 0,
                    remainingCooldownMs = 0L,
                    lastElapsedMs = nowElapsed,
                    lastWallMs = nowWall,
                    lastBootCount = nowBoot,
                )
                writeRecord(scope, uid, cleared)
                return mapOf(
                    "verified" to true,
                    "hasPin" to true,
                    "failedAttempts" to 0,
                    "lockoutRemainingSeconds" to 0,
                )
            }
            val nextAttempts = settled.failedAttempts + 1
            val nextCooldown = cooldownForAttempts(nextAttempts)
            val failed = settled.copy(
                failedAttempts = nextAttempts,
                remainingCooldownMs = nextCooldown,
                lastElapsedMs = nowElapsed,
                lastWallMs = nowWall,
                lastBootCount = nowBoot,
            )
            writeRecord(scope, uid, failed)
            val lockoutSec = ((nextCooldown + 999L) / 1000L).toInt()
            return mapOf(
                "verified" to false,
                "hasPin" to true,
                "failedAttempts" to nextAttempts,
                "lockoutRemainingSeconds" to lockoutSec,
            )
        }
    }

    fun resetPinAfterRecovery(scope: String, uid: String, newPin: String): Map<String, Any> {
        synchronized(stateLock) {
            val current = settleCooldown(readRecord(scope, uid))
            val (salt, hash, kdf) = hashNewPin(newPin)
            val updated = current.copy(
                pinSalt = salt,
                pinHash = hash,
                pinKdf = kdf,
                pinIterations = KDF_ITERATIONS,
                appLockEnabled = true,
                setupPrompted = true,
                failedAttempts = 0,
                remainingCooldownMs = 0L,
                lastElapsedMs = SystemClock.elapsedRealtime(),
                lastWallMs = System.currentTimeMillis(),
                lastBootCount = bootCount(),
            )
            writeRecord(scope, uid, updated)
        }
        return checkEnrollmentAndStatus(scope, uid)
    }

    fun setAppLockEnabled(scope: String, uid: String, enabled: Boolean): Map<String, Any> {
        synchronized(stateLock) {
            val current = settleCooldown(readRecord(scope, uid))
            require(!enabled || current.hasPin) { "PIN is required to enable application lock." }
            val updated = if (enabled) {
                current.copy(appLockEnabled = true, setupPrompted = true)
            } else {
                deleteBiometricKey(bioKeyAlias(scope, uid))
                current.copy(
                    appLockEnabled = false,
                    biometricsEnabled = false,
                    biometricInvalidated = false,
                    failedAttempts = 0,
                    remainingCooldownMs = 0L,
                )
            }
            writeRecord(scope, uid, updated)
        }
        return checkEnrollmentAndStatus(scope, uid)
    }

    fun disableBiometrics(scope: String, uid: String): Map<String, Any> {
        synchronized(stateLock) {
            val current = settleCooldown(readRecord(scope, uid))
            deleteBiometricKey(bioKeyAlias(scope, uid))
            writeRecord(
                scope,
                uid,
                current.copy(biometricsEnabled = false, biometricInvalidated = false),
            )
        }
        return checkEnrollmentAndStatus(scope, uid)
    }

    fun setAutoLockSeconds(scope: String, uid: String, seconds: Int): Map<String, Any> {
        require(seconds in validAutoLockSeconds)
        synchronized(stateLock) {
            val current = settleCooldown(readRecord(scope, uid))
            writeRecord(scope, uid, current.copy(autoLockSeconds = seconds))
        }
        return checkEnrollmentAndStatus(scope, uid)
    }

    fun setHideAppPreview(scope: String, uid: String, hide: Boolean): Map<String, Any> {
        synchronized(stateLock) {
            val current = settleCooldown(readRecord(scope, uid))
            writeRecord(scope, uid, current.copy(hideAppPreview = hide))
        }
        return checkEnrollmentAndStatus(scope, uid)
    }

    fun clearScope(scope: String, uid: String) {
        synchronized(stateLock) {
            deleteBiometricKey(bioKeyAlias(scope, uid))
            recordFile(scope, uid).delete()
        }
    }

    fun clearAllMockForTestingReset() {
        synchronized(stateLock) {
            activity.noBackupFilesDir.listFiles()
                ?.filter { it.name.startsWith("trackx-sec-v1-") }
                ?.forEach { it.delete() }
            try {
                val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                keystore.aliases().toList()
                    .filter { it.startsWith(BIO_KEY_PREFIX) }
                    .forEach { keystore.deleteEntry(it) }
            } catch (_: Exception) {
                // Best-effort cleanup in debug testing mode.
            }
        }
    }

    fun cancelBiometricPrompt() {
        try {
            activePrompt?.cancelAuthentication()
        } catch (_: Exception) {
            // Prompt already dismissed.
        }
        activePrompt = null
    }

    fun authenticateBiometrics(
        scope: String,
        uid: String,
        enabling: Boolean,
        title: String,
        subtitle: String,
        onComplete: (Map<String, Any>) -> Unit,
    ) {
        val (supported, enrolled) = biometricCapability()
        if (!supported) {
            onComplete(mapOf("status" to "unavailable"))
            return
        }
        if (!enrolled) {
            onComplete(mapOf("status" to "none_enrolled"))
            return
        }
        val current = synchronized(stateLock) { settleCooldown(readRecord(scope, uid)) }
        if (!current.hasPin) {
            onComplete(mapOf("status" to "pin_required"))
            return
        }
        if (!enabling && !current.biometricsEnabled) {
            onComplete(mapOf("status" to "disabled"))
            return
        }
        if (enabling) {
            deleteBiometricKey(bioKeyAlias(scope, uid))
        }
        val cipher = initBiometricCipher(scope, uid, createIfMissing = enabling)
        if (cipher == null) {
            synchronized(stateLock) {
                val r = readRecord(scope, uid)
                writeRecord(
                    scope,
                    uid,
                    r.copy(biometricsEnabled = false, biometricInvalidated = true),
                )
            }
            onComplete(mapOf("status" to "enrollment_changed"))
            return
        }

        val completed = AtomicBoolean(false)
        fun finish(status: String) {
            if (!completed.compareAndSet(false, true)) return
            activePrompt = null
            onComplete(mapOf("status" to status))
        }

        val executor = ContextCompat.getMainExecutor(activity)
        val prompt = BiometricPrompt(
            activity,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    if (enabling) {
                        synchronized(stateLock) {
                            val r = settleCooldown(readRecord(scope, uid))
                            writeRecord(
                                scope,
                                uid,
                                r.copy(
                                    appLockEnabled = true,
                                    biometricsEnabled = true,
                                    setupPrompted = true,
                                    biometricInvalidated = false,
                                ),
                            )
                        }
                    } else {
                        synchronized(stateLock) {
                            val r = settleCooldown(readRecord(scope, uid))
                            writeRecord(
                                scope,
                                uid,
                                r.copy(
                                    failedAttempts = 0,
                                    remainingCooldownMs = 0L,
                                    biometricInvalidated = false,
                                    lastElapsedMs = SystemClock.elapsedRealtime(),
                                    lastWallMs = System.currentTimeMillis(),
                                    lastBootCount = bootCount(),
                                ),
                            )
                        }
                    }
                    finish("succeeded")
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    val mapped = when (errorCode) {
                        BiometricPrompt.ERROR_USER_CANCELED,
                        BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                        BiometricPrompt.ERROR_CANCELED -> "cancelled"
                        BiometricPrompt.ERROR_LOCKOUT,
                        BiometricPrompt.ERROR_LOCKOUT_PERMANENT -> "locked_out"
                        BiometricPrompt.ERROR_NO_BIOMETRICS -> "none_enrolled"
                        else -> "failed"
                    }
                    finish(mapped)
                }

                override fun onAuthenticationFailed() {
                    // Android BiometricPrompt handles retry UI until user succeeds, cancels, or locks out.
                }
            },
        )
        activePrompt = prompt
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle(subtitle)
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .setNegativeButtonText("Use PIN")
            .setConfirmationRequired(false)
            .build()
        try {
            prompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
        } catch (_: KeyPermanentlyInvalidatedException) {
            deleteBiometricKey(bioKeyAlias(scope, uid))
            synchronized(stateLock) {
                val r = readRecord(scope, uid)
                writeRecord(
                    scope,
                    uid,
                    r.copy(biometricsEnabled = false, biometricInvalidated = true),
                )
            }
            finish("enrollment_changed")
        } catch (_: Exception) {
            finish("unavailable")
        }
    }
}
