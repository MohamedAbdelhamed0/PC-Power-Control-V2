package com.mohamedabdelhamed.pc_power_mobile

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

internal class TransferDocuments(private val owner: Activity) {
    private var pending: MethodChannel.Result? = null

    companion object {
        var activity: TransferDocuments? = null
        private val disk = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())

        private fun folder(context: Context) = File(
            context.getExternalFilesDir(null) ?: context.filesDir, "pc-power-transfers"
        ).apply { mkdirs() }

        private fun preferences(context: Context) = context.getSharedPreferences("pc_power", Context.MODE_PRIVATE)

        private fun run(result: MethodChannel.Result, action: () -> Any?) {
            disk.execute {
                try {
                    val value = action()
                    main.post { result.success(value) }
                } catch (error: Exception) {
                    main.post { result.error("file_io", error.message, null) }
                }
            }
        }

        fun install(engine: FlutterEngine, context: Context) {
            MethodChannel(engine.dartExecutor.binaryMessenger, "pc_power/documents").setMethodCallHandler { call, result ->
                when (call.method) {
                    "paths" -> result.success(mapOf("root" to folder(context).absolutePath,
                        "destination" to (preferences(context).getString("receiveTree", null)?.let { Uri.parse(it) }
                            ?.let { DocumentsContract.getTreeDocumentId(it) } ?: "Downloads / PC Power Control"),
                        "canReceive" to (Build.VERSION.SDK_INT >= 29 || preferences(context).contains("receiveTree"))))
                    "pick", "destination" -> {
                        val screen = activity
                        if (screen == null) result.error("no_activity", "Open the app to choose files", null)
                        else screen.pick(call.method == "destination", result)
                    }
                    "resetDestination" -> { preferences(context).edit().remove("receiveTree").apply(); result.success(null) }
                    "stage" -> run(result) {
                        val id = UUID.fromString(call.argument<String>("id")).toString()
                        val uri = Uri.parse(call.argument<String>("uri"))
                        val target = File(folder(context), "$id.source")
                        val pending = File(folder(context), "$id.stage")
                        try {
                            context.contentResolver.openInputStream(uri).use { input ->
                                requireNotNull(input) { "Cannot read the selected file" }
                                pending.outputStream().use { output -> input.copyTo(output, 128 * 1024) }
                            }
                            check(pending.renameTo(target)) { "Could not keep a copy of the selected file" }
                            target.length()
                        } finally { pending.delete() }
                    }
                    "publish" -> run(result) {
                        val id = UUID.fromString(call.argument<String>("id")).toString()
                        val requested = requireNotNull(call.argument<String>("name"))
                        publish(context, File(folder(context), "$id.part"), requested)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        private fun publish(context: Context, file: File, name: String): String {
            val resolver = context.contentResolver
            val mime = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
                ?: "application/octet-stream"
            val tree = preferences(context).getString("receiveTree", null)?.let(Uri::parse)
            if (tree != null) {
                val rootId = DocumentsContract.getTreeDocumentId(tree)
                val root = DocumentsContract.buildDocumentUriUsingTree(tree, rootId)
                val temporary = DocumentsContract.createDocument(resolver, root, "application/octet-stream", "${UUID.randomUUID()}.part")
                    ?: error("Could not create a temporary file in the receive folder")
                try {
                    resolver.openOutputStream(temporary, "wt").use { output ->
                        requireNotNull(output)
                        file.inputStream().use { it.copyTo(output, 128 * 1024) }
                    }
                    val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, rootId)
                    val names = resolver.query(children, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
                        ?.use { cursor -> buildSet { while (cursor.moveToNext()) add(cursor.getString(0)) } }.orEmpty()
                    val selected = uniqueName(name, names)
                    val complete = DocumentsContract.renameDocument(resolver, temporary, selected)
                        ?: error("The selected folder cannot rename completed files")
                    return displayName(context, complete) ?: selected
                } catch (error: Exception) {
                    runCatching { DocumentsContract.deleteDocument(resolver, temporary) }
                    throw error
                }
            }
            check(Build.VERSION.SDK_INT >= 29) { "Choose a receive folder first" }
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/PC Power Control")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val target = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: error("Could not create the download")
            try {
                resolver.openOutputStream(target, "w").use { output ->
                    requireNotNull(output)
                    file.inputStream().use { it.copyTo(output, 128 * 1024) }
                }
                check(resolver.update(target, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null) == 1)
                return displayName(context, target) ?: name
            } catch (error: Exception) {
                resolver.delete(target, null, null)
                throw error
            }
        }

        fun displayName(context: Context, uri: Uri): String? = context.contentResolver
            .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }

        private fun uniqueName(name: String, existing: Set<String>): String {
            if (name !in existing) return name
            val stem = name.substringBeforeLast('.', name)
            val suffix = name.substring(stem.length)
            var counter = 1
            while ("$stem ($counter)$suffix" in existing) counter++
            return "$stem ($counter)$suffix"
        }
    }

    private fun pick(destination: Boolean, result: MethodChannel.Result) {
        if (pending != null) { result.error("picker_busy", null, null); return }
        val intent = if (destination) Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        } else Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        pending = result
        try { owner.startActivityForResult(intent, if (destination) 914 else 913) }
        catch (error: RuntimeException) { pending = null; result.error("picker_failed", error.message, null) }
    }

    fun result(request: Int, code: Int, intent: Intent?): Boolean {
        if (request != 913 && request != 914) return false
        val result = pending ?: return true
        pending = null
        if (code != Activity.RESULT_OK || intent == null) { result.success(null); return true }
        val context = owner.applicationContext
        run(result) {
            if (request == 914) {
                val tree = requireNotNull(intent.data)
                context.contentResolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                preferences(context).edit().putString("receiveTree", tree.toString()).commit()
                DocumentsContract.getTreeDocumentId(tree)
            } else {
                val clip = intent.clipData
                val uris = if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOfNotNull(intent.data)
                uris.map { uri ->
                    runCatching { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                    mapOf("uri" to uri.toString(), "name" to (displayName(context, uri) ?: "File"))
                }
            }
        }
        return true
    }
}
