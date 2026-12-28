package com.srishanth.trackx

import android.app.Activity
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.graphics.pdf.LoadParams
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.os.ext.SdkExtensions
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/** Parses only an explicitly selected descriptor in an isolated, non-exported process. */
class StatementPdfService : Service() {
    private val worker = Executors.newSingleThreadExecutor()

    @Suppress("DEPRECATION")
    private val incoming = Messenger(Handler(Looper.getMainLooper()) { request ->
        val descriptor = request.data.getParcelable<ParcelFileDescriptor>("descriptor")
        val password = request.data.getString("password")
        val reply = request.replyTo
        if (descriptor == null || reply == null) {
            descriptor?.close()
        } else {
            worker.execute {
                val response = Bundle()
                try {
                    response.putStringArrayList("pages", extract(descriptor, password))
                } catch (_: SecurityException) {
                    response.putString("error", "pdf-password")
                } catch (_: Exception) {
                    response.putString("error", "financial-file")
                }
                try {
                    reply.send(Message.obtain().apply { data = response })
                } catch (_: Exception) {
                    // Requesting activity was closed.
                }
            }
        }
        true
    })

    override fun onBind(intent: Intent?): IBinder = incoming.binder

    @android.annotation.TargetApi(35)
    private fun extract(descriptor: ParcelFileDescriptor, password: String?): ArrayList<String> {
        val renderer = try {
            PdfRenderer(descriptor, LoadParams.Builder().setPassword(password).build())
        } catch (failure: Exception) {
            descriptor.close()
            throw failure
        }
        renderer.use { document ->
            check(document.pageCount in 1..100)
            val pages = ArrayList<String>()
            var characters = 0
            for (index in 0 until document.pageCount) {
                document.openPage(index).use { page ->
                    val text = readPage(page)
                    characters += text.length
                    // Keep the isolated-process Binder response safely below its size limit.
                    check(characters <= 200_000)
                    pages.add(text)
                }
            }
            return pages
        }
    }

    @android.annotation.TargetApi(35)
    private fun readPage(page: PdfRenderer.Page): String {
        val contents = page.textContents
        if (contents.any { it.bounds.size != 1 || it.text.contains('\n') }) {
            return contents.joinToString("\n") { it.text }
        }
        val lines = mutableListOf<MutableList<android.graphics.pdf.content.PdfPageTextContent>>()
        for (content in contents.sortedBy { it.bounds.single().centerY() }) {
            val last = lines.lastOrNull()
            if (last == null || kotlin.math.abs(last.first().bounds.single().centerY() -
                    content.bounds.single().centerY()) > 3f) {
                lines.add(mutableListOf(content))
            } else {
                last.add(content)
            }
        }
        return lines.joinToString("\n") { line ->
            line.sortedBy { it.bounds.single().left }.joinToString(" | ") { it.text }
        }
    }

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }

    companion object {
        fun supported(): Boolean = Build.VERSION.SDK_INT >= 35 ||
            (Build.VERSION.SDK_INT >= 31 && SdkExtensions.getExtensionVersion(31) >= 13)
    }
}

/** Owns one request, including its file descriptor, connection and timeout. */
internal class StatementPdfClient(private val activity: Activity, private val worker: Executor) {
    private val main = Handler(Looper.getMainLooper())
    private var active: MethodChannel.Result? = null
    private var connection: ServiceConnection? = null
    private var descriptor: ParcelFileDescriptor? = null
    private var timeout: Runnable? = null

    fun extract(bytes: ByteArray, password: String?, result: MethodChannel.Result) {
        if (active != null) {
            result.error("busy", "Finish reading the current statement.", null)
            return
        }
        active = result
        timeout = Runnable { finish(result, error = "financial-file") }.also {
            main.postDelayed(it, 60_000)
        }
        worker.execute {
            try {
                val temporary = File.createTempFile("statement-", ".pdf", activity.cacheDir)
                val file = try {
                    temporary.writeBytes(bytes)
                    ParcelFileDescriptor.open(temporary, ParcelFileDescriptor.MODE_READ_ONLY).also {
                        if (!temporary.delete()) {
                            it.close()
                            error("Unable to remove temporary statement")
                        }
                    }
                } finally {
                    temporary.delete()
                }
                main.post {
                    if (active !== result) file.close()
                    else connect(result, file, password)
                }
            } catch (_: Exception) {
                main.post { finish(result, error = "financial-file") }
            }
        }
    }

    private fun connect(result: MethodChannel.Result, file: ParcelFileDescriptor, password: String?) {
        descriptor = file
        val service = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                if (active !== result) return
                val reply = Messenger(Handler(Looper.getMainLooper()) { message ->
                    finish(result, message.data.getStringArrayList("pages"), message.data.getString("error"))
                    true
                })
                try {
                    Messenger(binder).send(Message.obtain().apply {
                        replyTo = reply
                        data = Bundle().apply {
                            putParcelable("descriptor", file)
                            putString("password", password)
                        }
                    })
                    descriptor?.close()
                    descriptor = null
                } catch (_: Exception) {
                    finish(result, error = "financial-file")
                }
            }

            override fun onServiceDisconnected(name: ComponentName) {
                finish(result, error = "financial-file")
            }

            override fun onBindingDied(name: ComponentName) {
                finish(result, error = "financial-file")
            }

            override fun onNullBinding(name: ComponentName) {
                finish(result, error = "financial-file")
            }
        }
        connection = service
        try {
            if (!activity.bindService(Intent(activity, StatementPdfService::class.java), service, Context.BIND_AUTO_CREATE)) {
                finish(result, error = "financial-file")
            }
        } catch (_: Exception) {
            finish(result, error = "financial-file")
        }
    }

    private fun finish(result: MethodChannel.Result, pages: List<String>? = null, error: String? = null) {
        if (active !== result) return
        active = null
        timeout?.let(main::removeCallbacks)
        timeout = null
        descriptor?.close()
        descriptor = null
        connection?.let {
            try {
                activity.unbindService(it)
            } catch (_: IllegalArgumentException) {
                // Binding failed or already ended.
            }
        }
        connection = null
        if (pages != null) result.success(pages)
        else if (error == "pdf-password") result.error(error, "This PDF needs a password or uses unsupported encryption.", null)
        else result.error("financial-file", "The PDF could not be read, exceeded the page/text limit, or timed out.", null)
    }

    fun close() {
        active?.let { finish(it, error = "financial-file") }
    }
}
