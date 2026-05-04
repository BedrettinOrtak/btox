package org.btox.btox

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Tox iterate ve dosya transferinin arka planda da çalışması için
        // foreground service başlat. Android 8+ üzerinde startForegroundService
        // kullanılır; servis 5 sn içinde startForeground çağırmazsa OS kapatır.
        try {
            BtoxForegroundService.start(applicationContext)
        } catch (_: Throwable) {}
    }
}

