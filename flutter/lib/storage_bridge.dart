import 'dart:io';

import 'package:flutter/services.dart';

/// Native (Kotlin) köprü → MediaStore üzerinden public Downloads/btox altına
/// dosyayı kopyalar. Android 10+'da hiçbir izin gerektirmez. Diğer platformlarda
/// no-op olarak kaynak yolu döner.
class StorageBridge {
  static const _ch = MethodChannel('org.btox.btox/storage');

  /// Geriye Dosyalar uygulamasında görünür mutlak yolu döner
  /// (örn. `/storage/emulated/0/Download/btox/foo.bin`). Hata olursa null.
  static Future<String?> publishToDownloads({
    required String srcPath,
    required String fileName,
    String subdir = 'btox',
  }) async {
    if (!Platform.isAndroid) return srcPath;
    try {
      final res = await _ch.invokeMethod<String>('publishToDownloads', {
        'srcPath': srcPath,
        'fileName': fileName,
        'subdir': subdir,
      });
      return res;
    } catch (_) {
      return null;
    }
  }
}

