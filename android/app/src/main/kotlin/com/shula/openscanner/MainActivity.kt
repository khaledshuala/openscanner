package com.shula.openscanner

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import com.googlecode.tesseract.android.TessBaseAPI
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Native bridge for things Flutter plugins don't cover reliably:
 *  - a persistent save folder chosen by the user (Storage Access Framework tree URI)
 *  - writing exported files into that folder
 *  - installing a downloaded update APK
 */
class MainActivity : FlutterActivity() {
    private val channelName = "openscanner/native"
    private val pickFolderRequest = 4711
    private var pendingPick: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()

    // Tesseract is not thread-safe: one dedicated thread, one cached engine.
    private val ocrThread = Executors.newSingleThreadExecutor()
    private var tess: TessBaseAPI? = null
    private var tessKey: String? = null

    private fun api(dataDir: String, langs: String): TessBaseAPI {
        val key = "$dataDir|$langs"
        if (tess == null || tessKey != key) {
            tess?.recycle()
            val api = TessBaseAPI()
            if (!api.init(dataDir, langs)) {
                api.recycle()
                throw IllegalStateException("tesseract init failed for $langs")
            }
            api.setPageSegMode(TessBaseAPI.PageSegMode.PSM_AUTO)
            tess = api
            tessKey = key
        }
        return tess!!
    }

    private fun recognise(dataDir: String, langs: String, path: String): String {
        val api = api(dataDir, langs)
        api.setImage(File(path))
        return api.getUTF8Text() ?: ""
    }

    /** Words with pixel boxes: [text, left, top, right, bottom, confidence]. */
    private fun recogniseWords(dataDir: String, langs: String, path: String): Map<String, Any> {
        val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(path, bounds)
        val api = api(dataDir, langs)
        api.setImage(File(path))
        api.getUTF8Text()
        val words = ArrayList<List<Any>>()
        val it = api.resultIterator ?: return mapOf("w" to bounds.outWidth, "h" to bounds.outHeight, "words" to words)
        val level = TessBaseAPI.PageIteratorLevel.RIL_WORD
        try {
            it.begin()
            do {
                val text = it.getUTF8Text(level) ?: continue
                val r = it.getBoundingRect(level)
                words.add(listOf(text, r.left, r.top, r.right, r.bottom, it.confidence(level).toDouble()))
            } while (it.next(level))
        } finally {
            it.delete()
        }
        return mapOf("w" to bounds.outWidth, "h" to bounds.outHeight, "words" to words)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "pickFolder" -> pickFolder(result)
                    "hasFolderAccess" -> result.success(hasAccess(call.argument<String>("uri")!!))
                    "saveToFolder" -> io.execute {
                        try {
                            val name = saveToFolder(
                                call.argument<String>("uri")!!,
                                call.argument<String>("path")!!,
                                call.argument<String>("name")!!,
                                call.argument<String>("mime")!!,
                            )
                            runOnUiThread { result.success(name) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("ERR_STORAGE_IO", e.message, null) }
                        }
                    }
                    "ocr" -> ocrThread.execute {
                        try {
                            val text = recognise(
                                call.argument<String>("dataDir")!!,
                                call.argument<String>("langs")!!,
                                call.argument<String>("path")!!,
                            )
                            runOnUiThread { result.success(text) }
                        } catch (e: Throwable) {
                            runOnUiThread { result.error("ERR_OCR", e.message, null) }
                        }
                    }
                    "ocrWords" -> ocrThread.execute {
                        try {
                            val r = recogniseWords(
                                call.argument<String>("dataDir")!!,
                                call.argument<String>("langs")!!,
                                call.argument<String>("path")!!,
                            )
                            runOnUiThread { result.success(r) }
                        } catch (e: Throwable) {
                            runOnUiThread { result.error("ERR_OCR", e.message, null) }
                        }
                    }
                    "canInstallPackages" -> result.success(canInstall())
                    "openInstallPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        }
                        result.success(null)
                    }
                    "installApk" -> {
                        installApk(call.argument<String>("path")!!)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("ERR_NATIVE", e.message, null)
            }
        }
    }

    override fun onDestroy() {
        ocrThread.execute { tess?.recycle(); tess = null }
        super.onDestroy()
    }

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("ERR_BUSY", "picker already open", null); return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        startActivityForResult(intent, pickFolderRequest)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pickFolderRequest) return
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null); return
        }
        try {
            contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            val name = DocumentFile.fromTreeUri(this, uri)?.name ?: uri.lastPathSegment ?: "?"
            result.success(mapOf("uri" to uri.toString(), "name" to name))
        } catch (e: Exception) {
            result.error("ERR_STORAGE_IO", e.message, null)
        }
    }

    private fun hasAccess(uri: String): Boolean =
        contentResolver.persistedUriPermissions.any { it.uri.toString() == uri && it.isWritePermission } &&
            (DocumentFile.fromTreeUri(this, Uri.parse(uri))?.canWrite() == true)

    private fun saveToFolder(treeUri: String, path: String, name: String, mime: String): String {
        val tree = DocumentFile.fromTreeUri(this, Uri.parse(treeUri)) ?: throw IllegalStateException("folder missing")
        if (!tree.canWrite()) throw IllegalStateException("no write access")
        val target = tree.createFile(mime, name) ?: throw IllegalStateException("cannot create file")
        contentResolver.openOutputStream(target.uri, "w").use { out ->
            File(path).inputStream().use { it.copyTo(out!!) }
        }
        return target.name ?: name
    }

    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun installApk(path: String) {
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", File(path))
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
