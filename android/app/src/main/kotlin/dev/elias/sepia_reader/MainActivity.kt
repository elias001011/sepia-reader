package dev.elias.sepia_reader

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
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
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EXPORT_CHANNEL)
            .setMethodCallHandler { call, result ->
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
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = mimeType
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                try {
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, EXPORT_REQUEST)
                } catch (error: Exception) {
                    finishWithError("export_no_picker", error.message)
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != EXPORT_REQUEST) return
        val result = pendingResult ?: return
        val bytes = pendingBytes ?: ByteArray(0)
        pendingResult = null
        pendingBytes = null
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
        ioExecutor.execute {
            try {
                val written = writeAndVerify(uri, bytes)
                mainHandler.post { result.success(written) }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error("export_failed", error.message ?: error.toString(), null)
                }
            }
        }
    }

    private fun finishWithError(code: String, message: String?) {
        val result = pendingResult
        pendingResult = null
        pendingBytes = null
        result?.error(code, message, null)
    }

    /// Writes [bytes] to [uri] and returns the verified size. Throws
    /// when the file on the other side is not exactly what was sent —
    /// a 0-byte or truncated export must surface as an error, never
    /// as success.
    private fun writeAndVerify(uri: Uri, bytes: ByteArray): Int {
        // "wt" truncates an existing file the picker handed back.
        // A provider that refuses the mode gets the plain open; the
        // size check below still catches an append-mode surprise.
        val stream = try {
            contentResolver.openOutputStream(uri, "wt")
        } catch (_: Exception) {
            contentResolver.openOutputStream(uri)
        } ?: throw IllegalStateException("could not open the chosen file for writing")
        stream.use { it.write(bytes) }
        val expected = bytes.size.toLong()
        var size = querySize(uri)
        if (size != expected) {
            // Some providers report a stale SIZE for a just-written
            // document (0 until their index catches up). The bytes
            // themselves are the ground truth: read them back before
            // declaring the export failed.
            size = readBackSize(uri) ?: size
        }
        if (size == null) {
            throw IllegalStateException("could not verify the exported file size")
        }
        if (size != expected) {
            throw IllegalStateException(
                "exported file has $size bytes, expected ${bytes.size}"
            )
        }
        return bytes.size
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

    private fun readBackSize(uri: Uri): Long? {
        return try {
            contentResolver.openInputStream(uri)?.use { input ->
                var total = 0L
                val buffer = ByteArray(64 * 1024)
                while (true) {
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
