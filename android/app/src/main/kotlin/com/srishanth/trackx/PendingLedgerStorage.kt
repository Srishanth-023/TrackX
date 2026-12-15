package com.srishanth.trackx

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

internal class PendingLedgerStorage(private val directory: File) {
    private companion object {
        val mutationLock = Any()
    }
    private val keyAlias = "trackx-pending-ledger-v1"
    private val ivSize = 12
    private val maxPayloadBytes = 4096

    private fun file(projectId: String, uid: String): AtomicFile {
        require(projectId.matches(Regex("[a-z][a-z0-9-]{4,29}")))
        require(uid.isNotEmpty() && uid.length <= 128)
        val scope = MessageDigest.getInstance("SHA-256")
            .digest("$projectId/$uid".toByteArray())
            .joinToString("") { "%02x".format(it) }
        return AtomicFile(File(directory, "pending-ledger-$scope"))
    }

    private fun key(create: Boolean): SecretKey {
        val keystore = KeyStore.getInstance("AndroidKeyStore")
        keystore.load(null)
        val existing = keystore.getKey(keyAlias, null)
        if (existing is SecretKey) return existing
        check(create) { "Recovery key unavailable." }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(
                    keyAlias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build()
            )
            generateKey()
        }
    }

    fun read(projectId: String, uid: String): String? {
        val file = file(projectId, uid)
        val bytes = try {
            file.readFully()
        } catch (error: FileNotFoundException) {
            if (file.baseFile.exists()) throw error
            return null
        }
        check(bytes.size in (ivSize + 16)..(maxPayloadBytes + ivSize + 16))
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(create = false), GCMParameterSpec(128, bytes, 0, ivSize))
        cipher.updateAAD(file.baseFile.name.toByteArray())
        return cipher.doFinal(bytes, ivSize, bytes.size - ivSize).toString(Charsets.UTF_8)
    }

    fun write(projectId: String, uid: String, payload: String) = synchronized(mutationLock) {
        val existing = read(projectId, uid)
        check(existing == null || existing == payload)
        if (existing == payload) return@synchronized
        val data = payload.toByteArray()
        require(data.size <= maxPayloadBytes)
        val file = file(projectId, uid)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
        check(cipher.iv.size == ivSize)
        cipher.updateAAD(file.baseFile.name.toByteArray())
        val encrypted = cipher.iv + cipher.doFinal(data)
        val stream = file.startWrite()
        try {
            stream.write(encrypted)
        } catch (error: Exception) {
            file.failWrite(stream)
            throw error
        }
        file.finishWrite(stream)
        check(read(projectId, uid) == payload)
    }

    fun clear(projectId: String, uid: String, payload: String) = synchronized(mutationLock) {
        val existing = read(projectId, uid)
        if (existing == null) return@synchronized
        check(existing == payload)
        val file = file(projectId, uid)
        file.delete()
        check(read(projectId, uid) == null)
    }

    fun clearAccount(projectId: String, uid: String) = synchronized(mutationLock) {
        val file = file(projectId, uid)
        file.delete()
        check(read(projectId, uid) == null)
    }
}
