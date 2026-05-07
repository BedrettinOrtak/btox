/// UI tarafında kullanılan eski API yüzeyini koruyan ince uyumluluk katmanı.
///
/// Gerçek implementasyon `lib/src/rust/api.dart` içinde flutter_rust_bridge
/// tarafından üretilmiştir ve `libbtox_core.so` (Android JNI) çağırır.
library;

import 'src/rust/api.dart' as rust;
import 'src/rust/frb_generated.dart';

export 'src/rust/api.dart' show ToxIdInfo;

/// Eski UI bu sınıfları doğrudan import ediyor — yeniden dışa aktarıyoruz
/// ama BigInt → int / PlatformInt64 → int dönüşümü için kendi sarmalayıcı
/// sınıflarımızı sunuyoruz.
class Friend {
  final int id;
  final String toxId;
  final String name;
  final String status;
  /// 0 = NONE/Online, 1 = Away, 2 = Busy
  final int userStatus;
  final String statusMessage;
  /// Diskteki avatar PNG yolu. Boş ise avatar yok.
  final String avatarPath;
  const Friend({
    required this.id,
    required this.toxId,
    required this.name,
    required this.status,
    this.userStatus = 0,
    this.statusMessage = '',
    this.avatarPath = '',
  });

  factory Friend._from(rust.Friend r) => Friend(
        id: r.id,
        toxId: r.toxId,
        name: r.name,
        status: r.status,
        userStatus: r.userStatus,
        statusMessage: r.statusMessage,
        avatarPath: r.avatarPath,
      );
}

class ChatMessage {
  final int friendId;
  final String text;
  final int timestamp;
  final bool outgoing;
  const ChatMessage({
    required this.friendId,
    required this.text,
    required this.timestamp,
    required this.outgoing,
  });

  factory ChatMessage._from(rust.ChatMessage m) => ChatMessage(
        friendId: m.friendId,
        text: m.text,
        timestamp: m.timestamp.toInt(),
        outgoing: m.outgoing,
      );
}

class FileTransferInfo {
  final int transferId;
  final int friendId;
  final String fileName;
  final int totalSize;
  final int bytesTransferred;
  final int chunkSize;
  final String state;
  const FileTransferInfo({
    required this.transferId,
    required this.friendId,
    required this.fileName,
    required this.totalSize,
    required this.bytesTransferred,
    required this.chunkSize,
    required this.state,
  });

  factory FileTransferInfo._from(rust.FileTransferInfo t) => FileTransferInfo(
        transferId: t.transferId.toInt(),
        friendId: t.friendId,
        fileName: t.fileName,
        totalSize: t.totalSize.toInt(),
        bytesTransferred: t.bytesTransferred.toInt(),
        chunkSize: t.chunkSize,
        state: t.state,
      );
}

class _BtoxApi {
  bool _initialized = false;

  Future<void> _ensure() async {
    if (_initialized) return;
    await RustLib.init();
    _initialized = true;
  }

  Future<String> initCore({String dataDir = ''}) async {
    await _ensure();
    return rust.initCore(dataDir: dataDir);
  }

  Future<void> setDownloadsDir({required String path}) async {
    await _ensure();
    return rust.setDownloadsDir(path: path);
  }

  Future<int> getConnectionStatus() async {
    await _ensure();
    return rust.getConnectionStatus();
  }

  Future<rust.ToxIdInfo> createOrLoadIdentity({required String profileName}) async {
    await _ensure();
    return rust.createOrLoadIdentity(profileName: profileName);
  }

  Future<String> getMyToxId() async {
    await _ensure();
    return rust.getMyToxId();
  }

  Future<int> sendFriendRequest({required String toxId, required String message}) async {
    await _ensure();
    return rust.sendFriendRequest(toxId: toxId, message: message);
  }

  Future<List<Friend>> listFriends() async {
    await _ensure();
    final list = await rust.listFriends();
    return list.map(Friend._from).toList(growable: false);
  }

  Future<int> acceptFriendRequest({required int requestId}) async {
    await _ensure();
    return rust.acceptFriendRequest(requestId: requestId);
  }

  Future<void> sendTextMessage({required int friendId, required String text}) async {
    await _ensure();
    return rust.sendTextMessage(friendId: friendId, text: text);
  }

  Future<List<ChatMessage>> getChatHistory({required int friendId}) async {
    await _ensure();
    final list = await rust.getChatHistory(friendId: friendId);
    return list.map(ChatMessage._from).toList(growable: false);
  }

  /// UI tarafından periyodik (~1 sn) çağrılır. Tox olaylarını cache'e göçürür,
  /// dönüş değeri tetiklenen olay sayısıdır (sıfırsa UI yenilemeye gerek yok).
  Future<int> pollToxEvents() async {
    await _ensure();
    return rust.pollToxEvents();
  }

  /// Ağ değişimi (WiFi <-> Ethernet <-> Mobil) sonrası DHT bootstrap'i
  /// zorla yenile.
  Future<void> forceRebootstrap() async {
    await _ensure();
    return rust.forceRebootstrap();
  }

  /// Toxcore'da kayıtlı kendi görünen adımız. Boş ise ilk-giriş diyaloğu açılır.
  Future<String> getSelfName() async {
    await _ensure();
    return rust.getSelfName();
  }

  /// Görünen adı kaydet (kullanıcı ilk girişte ya da ayarlardan değiştirir).
  Future<void> setSelfName({required String name}) async {
    await _ensure();
    return rust.setSelfName(name: name);
  }

  /// Kendi user-status'umuz: 0 = Online (NONE), 1 = Away, 2 = Busy.
  Future<int> getSelfUserStatus() async {
    await _ensure();
    return rust.getSelfUserStatus();
  }

  Future<void> setSelfUserStatus({required int status}) async {
    await _ensure();
    return rust.setSelfUserStatus(status: status);
  }

  Future<String> getSelfStatusMessage() async {
    await _ensure();
    return rust.getSelfStatusMessage();
  }

  Future<void> setSelfStatusMessage({required String message}) async {
    await _ensure();
    return rust.setSelfStatusMessage(message: message);
  }

  /// Diskteki avatar PNG yolu. Boş ise avatar yok.
  Future<String> getSelfAvatarPath() async {
    await _ensure();
    return rust.getSelfAvatarPath();
  }

  /// Kullanıcının seçtiği bir görseli (PNG) avatar olarak ayarla. Boş string
  /// gönderilirse mevcut avatar kaldırılır.
  Future<void> setSelfAvatar({required String sourcePath}) async {
    await _ensure();
    return rust.setSelfAvatar(sourcePath: sourcePath);
  }

  Future<int> startPttSession({required int friendId}) async {
    await _ensure();
    return rust.startPttSession(friendId: friendId);
  }

  Future<void> sendVoiceChunk({required int friendId, required List<int> pcmData}) async {
    await _ensure();
    return rust.sendVoiceChunk(friendId: friendId, pcmData: pcmData);
  }

  Future<void> endPttSession({required int sessionId}) async {
    await _ensure();
    return rust.endPttSession(sessionId: sessionId);
  }

  Future<FileTransferInfo> startFileSend({
    required int friendId,
    required String filePath,
    int? chunkSize,
  }) async {
    await _ensure();
    final t = await rust.startFileSend(
      friendId: friendId,
      filePath: filePath,
      chunkSize: chunkSize,
    );
    return FileTransferInfo._from(t);
  }

  Future<void> pauseTransfer({required int transferId}) async {
    await _ensure();
    return rust.pauseTransfer(transferId: BigInt.from(transferId));
  }

  Future<void> resumeTransfer({required int transferId}) async {
    await _ensure();
    return rust.resumeTransfer(transferId: BigInt.from(transferId));
  }

  Future<void> cancelTransfer({required int transferId}) async {
    await _ensure();
    return rust.cancelTransfer(transferId: BigInt.from(transferId));
  }

  Future<List<FileTransferInfo>> listTransfers() async {
    await _ensure();
    final list = await rust.listTransfers();
    return list.map(FileTransferInfo._from).toList(growable: false);
  }

  /// Arka planda biriken bildirim olaylarını çeker (mesaj, dosya teklifi).
  Future<List<NotifyItem>> drainNotifications() async {
    await _ensure();
    final list = await rust.drainNotifications();
    return list
        .map((n) => NotifyItem(
              kind: n.kind,
              friendId: n.friendId,
              title: n.title,
              body: n.body,
            ))
        .toList(growable: false);
  }
}

class NotifyItem {
  final int kind; // 0 = mesaj, 1 = dosya, 2 = arkadaşlık isteği
  final int friendId;
  final String title;
  final String body;
  const NotifyItem({
    required this.kind,
    required this.friendId,
    required this.title,
    required this.body,
  });
}

final _BtoxApi btox = _BtoxApi();
