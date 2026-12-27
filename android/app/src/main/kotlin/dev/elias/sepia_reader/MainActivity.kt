package dev.elias.sepia_reader

import android.app.Activity
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    // Export goes through our own channel instead of file_picker: the
    // plugin ignores the mime type it is handed and derives one from
    // the extension, `.md` is unknown to MimeTypeMap, so the picker
    // created a 0-byte file, the write never landed, and success was
    // still reported. Here the intent carries the real mime type, we
    // write the bytes ourselves, and the size is verified before
    // success is reported back to Dart.
    private var pendingResult: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private var pendingMimeType: String? = null
    private var exportChannel: MethodChannel? = null
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EXPORT_CHANNEL)
        exportChannel = channel
        channel.setMethodCallHandler { call, result ->
            if (call.method != "saveFile") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (pendingResult != null) {
                result.error("export_in_progress", "an export is already open", null)
                return@setMethodCallHandler
            }
            val fileName = call.argument<String>("fileName")
            val mimeType = call.argument<String>("mimeType")
            val bytes = call.argument<ByteArray>("bytes")
            if (fileName.isNullOrEmpty() || mimeType.isNullOrEmpty() || bytes == null) {
                result.error("export_bad_args", "fileName, mimeType and bytes are required", null)
                return@setMethodCallHandler
            }
            pendingResult = result
            pendingBytes = bytes
            pendingMimeType = mimeType
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mimeType
                putExtra(Intent.EXTRA_TITLE, fileName)
            }
            try {
                @Suppress("DEPRECATION")
                startActivityForResult(intent, EXPORT_REQUEST)
            } catch (error: Throwable) {
                finishWithError("export_no_picker", error.message)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The engine is going away (activity destroyed with the
        // picker still open, say): drop the handler so it cannot
        // keep this activity alive through the channel, and answer
        // the pending export with an error instead of leaving the
        // Dart future — and the export UI awaiting it — hanging.
        exportChannel?.setMethodCallHandler(null)
        exportChannel = null
        try {
            finishWithError("export_interrupted", "the export was interrupted")
        } catch (_: Throwable) {
            // The messenger may already be gone; nothing else to do.
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        // A write already running still finishes; the idle thread
        // does not outlive the activity.
        ioExecutor.shutdown()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != EXPORT_REQUEST) return
        val result = pendingResult ?: return
        val bytes = pendingBytes ?: ByteArray(0)
        val mimeType = pendingMimeType
        pendingResult = null
        pendingBytes = null
        pendingMimeType = null
        if (resultCode != Activity.RESULT_OK) {
            // Cancelled in the picker: Dart maps null to
            // ExportOutcome.cancelled, same as before.
            result.success(null)
            return
        }
        val uri = data?.data
        if (uri == null) {
            result.error("export_no_uri", "the picker returned no file", null)
            return
        }
        try {
            ioExecutor.execute {
                try {
                    val written = writeAndVerify(uri, bytes, mimeType)
                    answer { result.success(written) }
                } catch (error: Throwable) {
                    // Throwable, not just Exception: an Error (OOM on
                    // a huge document) must still answer the Dart
                    // future instead of killing the executor thread
                    // and leaving the export hanging.
                    answer {
                        result.error(
                            "export_failed",
                            error.message ?: error.toString(),
                            null
                        )
                    }
                }
            }
        } catch (error: Throwable) {
            // Executor already shut down (activity destroyed): the
            // result still gets its one answer.
            result.error("export_failed", error.message ?: error.toString(), null)
        }
    }

    /// Posts a result answer to the main thread, swallowing a dead
    /// messenger: the activity can be destroyed (and the engine
    /// detached) while a write is still running, and answering into
    /// the void must not crash the main thread for a file that was
    /// already written.
    private fun answer(block: () -> Unit) {
        mainHandler.post {
            try {
                block()
            } catch (_: Throwable) {
                // Engine gone; the Dart side is gone with it.
            }
        }
    }

    private fun finishWithError(code: String, message: String?) {
        val result = pendingResult
        pendingResult = null
        pendingBytes = null
        pendingMimeType = null
        result?.error(code, message, null)
    }

    /// Writes [bytes] to [uri] and returns the verified size. Throws
    /// when the file on the other side is not exactly what was sent —
    /// a 0-byte or truncated export must surface as an error, never
    /// as success.
    private fun writeAndVerify(uri: Uri, bytes: ByteArray, mimeType: String?): Int {
        // "wt" truncates an existing file the picker handed back.
        // A provider that refuses the mode gets the plain open; the
        // size check below still catches an append-mode surprise.
        // The descriptor is opened directly (openOutputStream is a
        // wrapper around exactly this) so the write can be flushed
        // and synced before close: providers that refresh their
        // size column from a close listener — DownloadProvider
        // updates total_bytes from file.length() there — must
        // measure the final file, not a still-flushing one.
        val descriptor = try {
            contentResolver.openFileDescriptor(uri, "wt")
        } catch (_: Exception) {
            contentResolver.openFileDescriptor(uri, "w")
        } ?: throw IllegalStateException("could not open the chosen file for writing")
        descriptor.use { parcel ->
            // Unbuffered, and deliberately not closed on its own:
            // closing the parcel descriptor is the one close the
            // provider sees.
            val stream = FileOutputStream(parcel.fileDescriptor)
            stream.write(bytes)
            stream.flush()
            try {
                parcel.fileDescriptor.sync()
            } catch (_: Exception) {
                // Pipe-backed providers (cloud drives) cannot sync;
                // the close below is still their commit signal.
            }
        }
        val expected = bytes.size.toLong()
        var reported = querySize(uri)
        // DownloadProvider refreshes total_bytes from an async
        // close listener; querying immediately after close races
        // it and almost always reads the stale 0. Give it a short
        // window to land before deciding metadata is stale.
        var waitedMs = 0
        while (reported != expected && waitedMs < 2000) {
            Thread.sleep(200)
            waitedMs += 200
            reported = querySize(uri) ?: break
        }
        var size = reported
        if (size != expected) {
            // Some providers report a stale SIZE for a just-written
            // document. The Downloads root is the known case: it
            // registers the new file with size 0 at creation time
            // (addCompletedDownload(..., 0L)) and its listing reads
            // that column, so DocumentsUI can show "0 B" for a file
            // whose bytes are all there — third-party managers,
            // reading the filesystem, show the real size. The bytes
            // themselves are the ground truth: read them back before
            // declaring the export failed.
            size = readBackSize(uri, expected) ?: size
        }
        if (size == null) {
            throw IllegalStateException("could not verify the exported file size")
        }
        if (size != expected) {
            throw IllegalStateException(
                "exported file has $size bytes, expected ${bytes.size}"
            )
        }
        if (reported != expected) {
            // Verified bytes, stale metadata. There is no client
            // API to set a document's size — the column belongs to
            // the provider — so nudge the two refresh paths that
            // exist and let the provider correct itself.
            refreshProviderMetadata(uri, mimeType)
        }
        return bytes.size
    }

    /// Best-effort metadata refresh after a verified write whose
    /// provider still reports the wrong size: notify observers of
    /// the document, and ask the media scanner to re-index the file
    /// when its local path can be derived, which rewrites the
    /// MediaStore size the Downloads listing is built from. Never
    /// fails the export — the bytes are already verified.
    private fun refreshProviderMetadata(uri: Uri, mimeType: String?) {
        try {
            contentResolver.notifyChange(uri, null)
        } catch (_: Exception) {
            // Observer notification is a nudge, not a requirement.
        }
        val path = localPathFor(uri) ?: return
        // Only scan a file that is really there: scanning a wrong
        // or missing path can drop a MediaStore entry instead of
        // refreshing one.
        if (!File(path).isFile) return
        try {
            MediaScannerConnection.scanFile(
                this,
                arrayOf(path),
                mimeType?.let { arrayOf(it) },
                null
            )
        } catch (_: Exception) {
            // Same: a failed scan leaves the old listing, not a
            // failed export.
        }
    }

    /// The on-disk path of a document from the two local providers
    /// whose document ids encode it, or null for anything else
    /// (cloud drives, media documents): those keep their own
    /// metadata and there is no path to scan.
    @Suppress("DEPRECATION")
    private fun localPathFor(uri: Uri): String? {
        return try {
            when (uri.authority) {
                // ExternalStorageProvider: "primary:Download/x.md"
                // or "<volume-id>:<relative path>".
                "com.android.externalstorage.documents" -> {
                    val parts = DocumentsContract.getDocumentId(uri)
                        .split(":", limit = 2)
                    if (parts.size != 2) return null
                    val (volume, relative) = parts
                    if (volume.contains('/') || volume == ".." ||
                        relative.startsWith("/") ||
                        relative.split('/').contains("..")
                    ) {
                        return null
                    }
                    val root = if (volume == "primary") {
                        Environment.getExternalStorageDirectory()
                    } else {
                        File("/storage", volume)
                    }
                    File(root, relative).absolutePath
                }
                // DownloadStorageProvider: the id is a download row,
                // and files created in its root live in the public
                // Downloads directory under their display name. A
                // file picked in a Downloads subfolder can instead
                // carry a "raw:" id with its real path — that is
                // the one to scan, not a same-named file in the root.
                "com.android.providers.downloads.documents" -> {
                    val documentId = DocumentsContract.getDocumentId(uri)
                    if (documentId.startsWith("raw:")) {
                        val path = documentId.removePrefix("raw:")
                        if (!path.startsWith("/storage/") ||
                            path.split('/').contains("..")
                        ) {
                            return null
                        }
                        return path
                    }
                    val name = queryDisplayName(uri) ?: return null
                    if (name.contains('/') || name.contains('\\') ||
                        name == "." || name == ".."
                    ) {
                        return null
                    }
                    File(
                        Environment.getExternalStoragePublicDirectory(
                            Environment.DIRECTORY_DOWNLOADS
                        ),
                        name
                    ).absolutePath
                }
                else -> null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null
            )?.use { cursor ->
                if (!cursor.moveToFirst()) return@use null
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index < 0 || cursor.isNull(index)) null
                else cursor.getString(index)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun querySize(uri: Uri): Long? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
                ?.use { cursor ->
                    if (!cursor.moveToFirst()) return@use null
                    val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (index < 0 || cursor.isNull(index)) null else cursor.getLong(index)
                }
        } catch (_: Exception) {
            null
        }
    }

    /// Counts the bytes actually readable, stopping as soon as the
    /// count passes [expected]: a provider streaming something
    /// endless (a pipe, a generated document) must not hold the
    /// export thread reading forever to verify a size that is
    /// already known to be wrong.
    private fun readBackSize(uri: Uri, expected: Long): Long? {
        return try {
            contentResolver.openInputStream(uri)?.use { input ->
                var total = 0L
                val buffer = ByteArray(64 * 1024)
                while (total <= expected) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    total += read
                }
                total
            }
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        private const val EXPORT_CHANNEL = "dev.elias.sepia_reader/export"
        private const val EXPORT_REQUEST = 0x5E50
    }
}
