import 'package:shared_preferences/shared_preferences.dart';

/// Dart-tarafı mesaj görünürlük filtresi.
///
/// Rust mesaj geçmişini NDJSON olarak kalıcı tutuyor; UI'da silme veya
/// "geçmişi temizle" işlemi için Rust'a yeni FFI eklemek yerine UI'da
/// görünürlük filtresi tutuyoruz. Kullanıcının sildiği mesaj timestamp'leri
/// SharedPreferences'a yazılıyor; geçmişi temizleme `clearedBefore` eşiği
/// olarak ekleniyor.
class MessageFilter {
  static const _kDeletedPrefix = 'btox_deleted_'; // + friendId
  static const _kClearedPrefix = 'btox_cleared_before_'; // + friendId

  static Future<Set<int>> deletedTimestamps(int friendId) async {
    final p = await SharedPreferences.getInstance();
    final list = p.getStringList('$_kDeletedPrefix$friendId') ?? const [];
    return list.map(int.tryParse).whereType<int>().toSet();
  }

  static Future<int> clearedBefore(int friendId) async {
    final p = await SharedPreferences.getInstance();
    return p.getInt('$_kClearedPrefix$friendId') ?? 0;
  }

  static Future<void> markDeleted(int friendId, int timestamp) async {
    final p = await SharedPreferences.getInstance();
    final key = '$_kDeletedPrefix$friendId';
    final list = p.getStringList(key) ?? <String>[];
    final ts = timestamp.toString();
    if (!list.contains(ts)) {
      list.add(ts);
      await p.setStringList(key, list);
    }
  }

  /// Şu anki saate kadar olan tüm mesajları "temizlenmiş" işaretler.
  static Future<void> clearAll(int friendId) async {
    final p = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    await p.setInt('$_kClearedPrefix$friendId', now);
    // Bireysel silme listesi artık gereksiz; küçültmek için sil.
    await p.remove('$_kDeletedPrefix$friendId');
  }
}

