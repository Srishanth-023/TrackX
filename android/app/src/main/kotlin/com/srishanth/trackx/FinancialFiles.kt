package com.srishanth.trackx

import android.app.Activity
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

internal class FinancialFiles(private val activity: Activity) {
    private companion object {
        const val REQUEST = 7413
        const val MAX_PAYLOAD = 16 * 1024 * 1024
        const val SALT_BYTES = 16
        const val NONCE_BYTES = 12
        const val TAG_BYTES = 16
        const val ITERATIONS = 600000
        val magic = byteArrayOf(0x54, 0x58, 0x42, 0x4B, 1)
        val headerLength = magic.size + SALT_BYTES + NONCE_BYTES
    }

    private data class Pending(val result: MethodChannel.Result, val writing: Boolean, val pdf: Boolean = false)
    private var destination: Uri? = null
    @Volatile private var savedReport: Uri? = null
    private var pending: Pending? = null
    private val io = Executors.newSingleThreadExecutor()
    private val random = SecureRandom()
    private val statementReader = StatementPdfClient(activity, io)

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "trackx/financial-files").setMethodCallHandler { call, result ->
            when (call.method) {
                "encryptionAvailable" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                "seal", "unseal" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.error("unsupported", "Encrypted backup requires Android 8 or newer.", null)
                    } else {
                        val bytes = call.argument<ByteArray>("bytes")
                        val password = call.argument<String>("password")
                        if (bytes == null || password == null || password.length !in 12..128 ||
                            bytes.size > MAX_PAYLOAD + headerLength + TAG_BYTES) {
                            result.error("invalid", "Check the passphrase and file size.", null)
                        } else {
                            val seal = call.method == "seal"
                            run(result, if (seal) "The backup could not be encrypted."
                                else "The passphrase or encrypted file could not be verified.") {
                                crypt(bytes, password, seal)
                            }
                        }
                    }
                }
                "chooseBackup" -> pick(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                }, Pending(result, false))
                "choosePdf" -> {
                    if (!StatementPdfService.supported()) {
                        result.error("unsupported", "PDF text import requires Android 15 or a compatible Android PDF system extension.", null)
                    } else pick(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/pdf"
                    }, Pending(result, false, pdf = true))
                }
                "extractPdf" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val password = call.argument<String>("password")
                    if (!StatementPdfService.supported()) {
                        result.error("unsupported", "PDF text import requires Android 15 or a compatible Android PDF system extension.", null)
                    } else if (bytes == null || bytes.size !in 5..MAX_PAYLOAD ||
                        !bytes.copyOfRange(0, 5).contentEquals("%PDF-".toByteArray()) ||
                        (password != null && password.length > 256)) {
                        result.error("invalid", "Choose a valid PDF of at most 16 MiB.", null)
                    } else statementReader.extract(bytes, password, result)
                }
                "shareSavedPdf" -> {
                    val uri = savedReport
                    savedReport = null
                    if (uri == null) result.success(false)
                    else try {
                        activity.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                            type = "application/pdf"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }, "Share TrackX report"))
                        result.success(true)
                    } catch (_: Exception) {
                        result.error("share", "Open the saved PDF in Files to share it.", null)
                    }
                }
                "chooseDestination" -> {
                    savedReport = null
                    destination = null
                    val format = call.argument<String>("format")
                    val mime = when (format) {
                        "pdf" -> "application/pdf"
                        "csv" -> "text/csv"
                        "json" -> "application/json"
                        "txbk" -> "application/octet-stream"
                        else -> null
                    }
                    if (mime == null) {
                        result.error("invalid", "This file could not be saved.", null)
                    } else {
                        val requestedName = call.argument<String>("basename")
                            ?.takeIf { Regex("""^[a-z0-9_-]{3,40}$""").matches(it) }
                        val basename = requestedName ?: if (format == "txbk") "backup" else "transactions"
                        pick(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(Intent.EXTRA_TITLE, "TrackX-$basename-${SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(Date())}.$format")
                        }, Pending(result, true))
                    }
                }
                "discardDestination" -> {
                    destination = null
                    result.success(null)
                }
                "writeSelected" -> {
                    val uri = destination
                    destination = null
                    val bytes = call.argument<ByteArray>("bytes")
                    if (uri == null || bytes == null || bytes.isEmpty() ||
                        bytes.size > MAX_PAYLOAD + headerLength + TAG_BYTES) {
                        result.error("invalid", "This file could not be saved.", null)
                    } else {
                        run(result, "TrackX could not verify the saved file. The destination may contain an incomplete copy.") {
                            requireNotNull(activity.contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                            check(MessageDigest.isEqual(bytes, read(uri)))
                            if (bytes.size >= 5 && bytes.copyOfRange(0, 5).contentEquals("%PDF-".toByteArray())) savedReport = uri
                            true
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun pick(intent: Intent, request: Pending) {
        if (pending != null) {
            request.result.error("busy", "Finish the current file selection.", null)
            return
        }
        pending = request
        try {
            activity.startActivityForResult(intent, REQUEST)
        } catch (_: Exception) {
            pending = null
            request.result.error("picker", "Android’s file picker is unavailable.", null)
        }
    }

    fun onResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val request = pending ?: return true
        pending = null
        if (resultCode != Activity.RESULT_OK) {
            request.result.success(null)
            return true
        }
        val uri = data?.data
        if (uri == null || uri.scheme != "content") {
            request.result.error("document", "Android did not provide a supported file.", null)
            return true
        }
        if (request.writing) {
            destination = uri
            request.result.success(true)
        } else {
            run(request.result, if (request.pdf) "The PDF could not be opened or exceeds the size limit." else "This backup could not be opened or exceeds the size limit.") { read(uri) }
        }
        return true
    }

    private fun run(result: MethodChannel.Result, message: String, task: () -> Any) {
        io.execute {
            try {
                result.success(task())
            } catch (_: Exception) {
                result.error("financial-file", message, null)
            }
        }
    }

    private fun read(uri: Uri): ByteArray {
        return requireNotNull(activity.contentResolver.openInputStream(uri)).use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count == -1) break
                check(output.size() + count <= MAX_PAYLOAD + headerLength + TAG_BYTES)
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        }
    }

    private fun crypt(bytes: ByteArray, password: String, seal: Boolean): ByteArray {
        val header = if (seal) {
            check(bytes.isNotEmpty() && bytes.size <= MAX_PAYLOAD)
            magic + ByteArray(SALT_BYTES + NONCE_BYTES).also(random::nextBytes)
        } else {
            check(bytes.size >= headerLength + TAG_BYTES && bytes.copyOfRange(0, magic.size).contentEquals(magic))
            bytes.copyOfRange(0, headerLength)
        }
        val passwordChars = password.toCharArray()
        val spec = PBEKeySpec(passwordChars, header.copyOfRange(magic.size, magic.size + SALT_BYTES), ITERATIONS, 256)
        passwordChars.fill('\u0000')
        val key = try {
            SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
        } finally {
            spec.clearPassword()
        }
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                if (seal) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE,
                SecretKeySpec(key, "AES"),
                GCMParameterSpec(TAG_BYTES * 8, header.copyOfRange(headerLength - NONCE_BYTES, headerLength))
            )
            cipher.updateAAD(header)
            return if (seal) header + cipher.doFinal(bytes)
            else cipher.doFinal(bytes, headerLength, bytes.size - headerLength)
        } finally {
            key.fill(0)
        }
    }

    fun close() {
        pending?.result?.success(null)
        pending = null
        destination = null
        savedReport = null
        statementReader.close()
        io.shutdown()
    }
}
