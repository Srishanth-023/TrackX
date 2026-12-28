package com.srishanth.trackx

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware/OS-backed storage for the user's E2EE device keyring using Android Keystore
 * AES-256-GCM sealing inside [Context.getNoBackupFilesDir] with canonical AAD binding.
 */
internal class TrackXE2eeKeyStore(private val context: Context) {
    private companion object {
        val storeLock = Any()
        const val SEAL_KEY_ALIAS = "trackx-e2ee-device-seal-v1"
        const val IV_SIZE = 12
        const val TAG_BITS = 128
        const val MAX_PAYLOAD_BYTES = 16384
    }

    private fun scopeDigest(scope: String, uid: String): String {
        require(scope.matches(Regex("""[a-z][a-z0-9_-]{1,24}""")))
        require(uid.isNotEmpty() && uid.length <= 128)
        return MessageDigest.getInstance("SHA-256")
            .digest("$scope:$uid".toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
    }

    private fun recordFile(scope: String, uid: String): AtomicFile {
        val digest = scopeDigest(scope, uid)
        return AtomicFile(File(context.noBackupFilesDir, "trackx-e2ee-v1-$digest"))
    }

    private fun sealKey(create: Boolean): SecretKey {
        val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keystore.getKey(SEAL_KEY_ALIAS, null)
        if (existing is SecretKey) return existing
        check(create) { "Device encryption seal key unavailable." }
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

    fun read(scope: String, uid: String): String? = synchronized(storeLock) {
        val file = recordFile(scope, uid)
        val bytes = try {
            file.readFully()
        } catch (error: FileNotFoundException) {
            if (file.baseFile.exists()) throw error
            return@synchronized null
        }
        check(bytes.size in (IV_SIZE + 16)..(MAX_PAYLOAD_BYTES + IV_SIZE + 16)) {
            "Encrypted key record size is invalid."
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            sealKey(create = false),
            GCMParameterSpec(TAG_BITS, bytes, 0, IV_SIZE)
        )
        cipher.updateAAD("e2ee:$scope:$uid".toByteArray(Charsets.UTF_8))
        val plain = cipher.doFinal(bytes, IV_SIZE, bytes.size - IV_SIZE)
        return@synchronized try {
            String(plain, Charsets.UTF_8)
        } finally {
            plain.fill(0)
        }
    }

    fun write(scope: String, uid: String, payload: String) = synchronized(storeLock) {
        val data = payload.toByteArray(Charsets.UTF_8)
        try {
            require(data.isNotEmpty() && data.size <= MAX_PAYLOAD_BYTES) {
                "Key record exceeds allowed bounds."
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, sealKey(create = true))
            check(cipher.iv.size == IV_SIZE)
            cipher.updateAAD("e2ee:$scope:$uid".toByteArray(Charsets.UTF_8))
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
        } finally {
            data.fill(0)
        }
    }

    fun clearScope(scope: String, uid: String) = synchronized(storeLock) {
        recordFile(scope, uid).delete()
    }

    fun clearAllMockForTestingReset() = synchronized(storeLock) {
        context.noBackupFilesDir.listFiles()
            ?.filter { it.name.startsWith("trackx-e2ee-v1-") }
            ?.forEach { it.delete() }
        Unit
    }
}
