package com.srishanth.trackx

import android.app.Activity
import android.util.AtomicFile
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileNotFoundException
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec

internal fun Activity.registerDevelopmentWorkspace(messenger: BinaryMessenger) {
    if (packageName == "com.srishanth.trackx.testing") {
        MockWorkspaceStorage(noBackupFilesDir).register(messenger)
    }
}

private class MockWorkspaceStorage(directory: File) {
    private val state = AtomicFile(File(directory, "trackx-local-mock-v1.json"))

    fun register(messenger: BinaryMessenger) {
        MethodChannel(
            messenger, "trackx/mock-workspace", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "read" -> result.success(read())
                    "write" -> {
                        write(requireNotNull(call.arguments as? String))
                        result.success(null)
                    }
                    "digest" -> result.success(digest(
                        requireNotNull(call.argument<String>("password")),
                        requireNotNull(call.argument<String>("salt"))
                    ))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("mock-workspace", "TrackX couldn't access local mock data.", null)
            }
        }
    }

    private fun read(): String? = try {
        state.readFully().toString(Charsets.UTF_8)
    } catch (failure: FileNotFoundException) {
        if (state.baseFile.exists()) throw failure
        null
    }

    private fun write(payload: String) {
        val stream = state.startWrite()
        try {
            stream.write(payload.toByteArray(Charsets.UTF_8))
            state.finishWrite(stream)
        } catch (failure: Exception) {
            state.failWrite(stream)
            throw failure
        }
        check(read() == payload)
    }

    private fun digest(password: String, salt: String): String {
        // This platform KDF is available across TrackX's Android API range.
        val spec = PBEKeySpec(password.toCharArray(), salt.toByteArray(Charsets.UTF_8), 210000, 256)
        return try {
            val bytes = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA1").generateSecret(spec).encoded
            Base64.encodeToString(bytes, Base64.NO_WRAP)
        } finally {
            spec.clearPassword()
        }
    }
}
