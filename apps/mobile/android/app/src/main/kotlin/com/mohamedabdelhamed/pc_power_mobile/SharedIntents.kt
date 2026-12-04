package com.mohamedabdelhamed.pc_power_mobile

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Parcelable
import android.os.Process
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.Executors

internal object SharedIntents : EventChannel.StreamHandler {
    private const val MAX_FILES = 64
    private const val MAX_TEXT_BYTES = 32 * 1024
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val pending = ArrayDeque<Map<String, Any?>>()
    private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        while (pending.isNotEmpty()) events.success(pending.removeFirst())
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun accept(context: Context, intent: Intent?) {
        if (intent == null ||
            (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE)) return
        val application = context.applicationContext
        worker.execute {
            val share = runCatching { parse(application, intent) }.getOrElse {
                mapOf("error" to "Android could not read this share.")
            }
            main.post {
                val listener = sink
                if (listener == null) pending.addLast(share) else listener.success(share)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun parse(context: Context, intent: Intent): Map<String, Any?> {
        val uris = buildSet {
            if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                addAll(intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM)
                    .orEmpty().filterIsInstance<Uri>())
            } else {
                (intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM) as? Uri)?.let(::add)
            }
            intent.data?.takeIf { it.scheme == ContentResolver.SCHEME_CONTENT }?.let(::add)
            val clip = intent.clipData
            if (clip != null) {
                for (index in 0 until clip.itemCount) clip.getItemAt(index).uri?.let(::add)
            }
        }
        if (uris.size > MAX_FILES) return mapOf("error" to "Share up to $MAX_FILES files at a time.")
        val files = uris.mapNotNull { uri ->
            val access = context.checkUriPermission(
                uri, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
            if (uri.scheme != ContentResolver.SCHEME_CONTENT || access != PackageManager.PERMISSION_GRANTED) {
                null
            } else {
                val name = runCatching { TransferDocuments.displayName(context, uri) }.getOrNull()
                mapOf("uri" to uri.toString(), "name" to (name ?: "Shared file"))
            }
        }
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.takeIf { it.isNotEmpty() }
        val textAllowed = text == null ||
            (text.length <= MAX_TEXT_BYTES && text.toByteArray(Charsets.UTF_8).size <= MAX_TEXT_BYTES &&
                text.none { it.isISOControl() && it != '\r' && it != '\n' && it != '\t' })
        val issues = buildList {
            if (files.size < uris.size) add("Android did not grant access to some shared files.")
            if (!textAllowed) add("Share up to 32 KiB of plain text or a link.")
            if (files.isEmpty() && text == null && isEmpty()) add("This share has no supported files or text.")
        }
        return mapOf(
            "files" to files,
            "text" to text.takeIf { textAllowed },
            "error" to issues.takeIf { it.isNotEmpty() }?.joinToString(" ")
        )
    }
}
