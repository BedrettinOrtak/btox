package org.btox.btox

import android.content.ContentValues
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {

    private val channel = "org.btox.btox/storage"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Tox iterate ve dosya transferinin arka planda da çalışması için
        // foreground service başlat. Android 8+ üzerinde startForegroundService
        // kullanılır; servis 5 sn içinde startForeground çağırmazsa OS kapatır.
        try {
            BtoxForegroundService.start(applicationContext)
        } catch (_: Throwable) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "publishToDownloads" -> {
                        val src = call.argument<String>("srcPath")
                        val name = call.argument<String>("fileName")
                        val sub = call.argument<String>("subdir") ?: "btox"
                        if (src == null || name == null) {
                            result.error("ARG", "srcPath/fileName required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val out = publishToPublicDownloads(src, name, sub)
                            result.success(out)
                        } catch (t: Throwable) {
                            result.error("IO", t.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Kaynak dosyayı (uygulama özel klasöründen) public Downloads/<sub>/<name>
     * altına kopyalar. Android 10+ için MediaStore kullanır (izin gerektirmez),
     * eski sürümlerde doğrudan dosya yazımı yapılır (legacy storage).
     * Geriye kullanıcının Dosyalar uygulamasında göreceği görünür yolu döner.
     */
    private fun publishToPublicDownloads(srcPath: String, fileName: String, subdir: String): String {
        val srcFile = File(srcPath)
        if (!srcFile.exists()) throw IllegalStateException("src not found: $srcPath")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, "application/octet-stream")
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$subdir")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore.insert returned null")
            try {
                resolver.openOutputStream(uri)?.use { os ->
                    FileInputStream(srcFile).use { it.copyTo(os) }
                } ?: throw IllegalStateException("openOutputStream null")
            } finally {
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
            // Görünür yol (cihazda /storage/emulated/0/Download/<sub>/<name>).
            return "/storage/emulated/0/Download/$subdir/$fileName"
        } else {
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                subdir
            )
            if (!dir.exists()) dir.mkdirs()
            val dst = File(dir, fileName)
            FileInputStream(srcFile).use { input ->
                dst.outputStream().use { input.copyTo(it) }
            }
            return dst.absolutePath
        }
    }
}
