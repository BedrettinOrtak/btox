import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'bridge_generated.dart';
import 'screens/home_screen.dart';
import 'storage_bridge.dart';

/// Global Tox event drainer. Hangi ekranda olursak olalık toxcore olayları
/// (mesaj, dosya chunk istekleri, bağlantı güncellemeleri) düzenli olarak
/// drain edilmeli; aksi halde dosya transferleri ortada kalır veya yeni mesaj
/// bildirimleri gecikir.
Timer? _toxPoller;
final ValueNotifier<int> toxPollTick = ValueNotifier<int>(0);

/// Yerel bildirim eklentisi. main()'de init edilir.
final FlutterLocalNotificationsPlugin _notif = FlutterLocalNotificationsPlugin();

/// Uygulama ön planda mı? Bildirim sadece arka plandayken gösterilir.
bool _appInForeground = true;

/// Aktif olarak açık olan sohbetin friend_id'si — bu ekran açıkken o kişinin
/// mesajları için bildirim göstermeyiz. Chat ekranı set/clear yapar.
int? activeChatFriendId;

/// Arkadaş başına okunmamış mesaj sayacı (UI'da rozet/altyazı için).
/// Global poller yeni mesaj bildirimini drain edince artar; Chat ekranı
/// açıldığında veya kullanıcı listede o arkadaşa dokununca sıfırlanır.
final ValueNotifier<Map<int, int>> unreadCounts =
    ValueNotifier<Map<int, int>>(<int, int>{});

void _bumpUnread(int friendId) {
  final m = Map<int, int>.from(unreadCounts.value);
  m[friendId] = (m[friendId] ?? 0) + 1;
  unreadCounts.value = m;
}

void clearUnread(int friendId) {
  if (!unreadCounts.value.containsKey(friendId)) return;
  final m = Map<int, int>.from(unreadCounts.value);
  m.remove(friendId);
  unreadCounts.value = m;
}

/// Çözülen indirme klasörü (UI'de göstermek için). main() doldurur.
final ValueNotifier<String?> currentDownloadsDir = ValueNotifier<String?>(null);

/// Tamamlanmış ve public Downloads/btox'a publish edilmiş transfer_id'ler.
/// Tek seferlik publish için.
final Set<int> _publishedTransferIds = <int>{};
/// UI'a "son alınan dosyanın görünür yolunu" duyurmak için.
final ValueNotifier<String?> lastPublishedFilePath = ValueNotifier<String?>(null);

/// Tamamlanan alıcı transferlerini app-private dizinden public Downloads/btox'a
/// MediaStore köprüsü ile kopyalar. Hangi ekranda olursak olalım poll tick'inde
/// çağrıldığı için kullanıcı transfer ekranında olmasa bile çalışır.
Future<void> _publishCompletedTransfers() async {
  if (!Platform.isAndroid) return;
  final dlDir = currentDownloadsDir.value;
  if (dlDir == null) return;
  List<FileTransferInfo> list;
  try {
    list = await btox.listTransfers();
  } catch (_) {
    return;
  }
  for (final t in list) {
    if (t.state != 'done') continue;
    final id = t.transferId.toInt();
    if (_publishedTransferIds.contains(id)) continue;
    final src = '$dlDir/${t.fileName}';
    if (!File(src).existsSync()) {
      // Gönderim olabilir veya dosya yok; bir daha denemeyelim.
      _publishedTransferIds.add(id);
      continue;
    }
    _publishedTransferIds.add(id);
    final published = await StorageBridge.publishToDownloads(
      srcPath: src,
      fileName: t.fileName,
    );
    if (published == null) {
      debugPrint('[BTOX] publishToDownloads FAILED for $src');
      // Bir sonraki tick'te tekrar denemek için listeden çıkar.
      _publishedTransferIds.remove(id);
      continue;
    }
    debugPrint('[BTOX] published → $published');
    lastPublishedFilePath.value = published;
    // Kullanıcıya sistem bildirimi göster (transfer ekranında değilse de görsün).
    try {
      await _notif.show(
        0x40000000 | id,
        'Dosya kaydedildi',
        published,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'btox_files',
            'BTOX dosya transferleri',
            channelDescription: 'Tamamlanan dosyaların kaydedildiği yer',
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
      );
    } catch (_) {}
  }
}

/// Storage / bildirim izinlerini iste.
///
/// NOT: Public `Download/btox` klasörüne yazmak için artık `MANAGE_EXTERNAL_STORAGE`
/// İSTEMİYORUZ. Onun yerine indirme MediaStore üzerinden (Kotlin native köprü)
/// yapılır — Android 10+ üzerinde hiçbir izin gerekmez. Bu yüzden burada
/// sadece bildirim ve eski cihaz storage izinlerini istiyoruz.
Future<void> _requestStoragePermissions() async {
  if (!Platform.isAndroid) return;
  try {
    await Permission.notification.request();
    // Android 12 ve altı için klasik storage izni (Android 13+'da otomatik denied;
    // bizim için zaten gerekli değil çünkü MediaStore kullanıyoruz).
    final storage = await Permission.storage.request();
    debugPrint('[BTOX] perm storage => $storage');
    // Batarya optimizasyonu muafiyeti: Doze modu network ve CPU'yu durdurmasın.
    // Kullanıcı izin verirse arka planda sürekli online kalır.
    try {
      final batt = await Permission.ignoreBatteryOptimizations.request();
      debugPrint('[BTOX] perm ignoreBatteryOptimizations => $batt');
    } catch (_) {}
  } catch (e) {
    debugPrint('[BTOX] permission request error: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Status bar şeffaf — header gradient'i altına geçer, ikonlar beyaz olur.
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark, // iOS
    systemNavigationBarColor: Color(0xFFEFF4F1),
    systemNavigationBarIconBrightness: Brightness.dark,
  ));
  // Profil dosyalarının saklanacağı dizin (uygulamaya özel, kalıcı).
  final docs = await getApplicationDocumentsDirectory();
  // Rust çekirdeğini başlat (flutter_rust_bridge üzerinden).
  await btox.initCore(dataDir: docs.path);
  // Varsayılan profil ile Tox kimliğini yükle ya da üret.
  await btox.createOrLoadIdentity(profileName: 'default');

  // Storage / medya / bildirim izinleri (Android 11+ için MANAGE_EXTERNAL_STORAGE).
  // Bunu Downloads klasörünü çözmeden ÖNCE yap, ki public yola yazabilelim.
  await _requestStoragePermissions();

  // İndirme dizini: Rust tarafının dosyaları YAZARKEN kullandığı yer
  // app-private external dir (`Android/data/org.btox.btox/files/Download`).
  // Burası izin gerektirmez. Transfer tamamlandığında dosya MediaStore köprüsüyle
  // public `/storage/emulated/0/Download/btox`'a kopyalanır (kullanıcının
  // Dosyalar uygulamasında göreceği gerçek yer).
  try {
    String? dlPath;
    if (Platform.isAndroid) {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final sub = Directory('${ext.path}/Download');
        if (!sub.existsSync()) sub.createSync(recursive: true);
        dlPath = sub.path;
      }
    } else {
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        final sub = Directory('${dl.path}/btox');
        if (!sub.existsSync()) sub.createSync(recursive: true);
        dlPath = sub.path;
      }
    }
    debugPrint('[BTOX] downloads dir resolved => $dlPath');
    if (dlPath != null) {
      await btox.setDownloadsDir(path: dlPath);
      currentDownloadsDir.value = dlPath;
      debugPrint('[BTOX] setDownloadsDir OK');
    }
  } catch (e, st) {
    debugPrint('[BTOX] downloads dir setup FAILED: $e\n$st');
  }

  // Ağ değişimini dinle: WiFi <-> Ethernet <-> Mobil veri geçişlerinde
  // DHT bootstrap'i hemen yenile, ki bağlantı hiç düşmesin.
  Connectivity().onConnectivityChanged.listen((results) async {
    final hasNet = results.any((r) =>
        r == ConnectivityResult.wifi ||
        r == ConnectivityResult.ethernet ||
        r == ConnectivityResult.mobile ||
        r == ConnectivityResult.vpn);
    if (hasNet) {
      try {
        await btox.forceRebootstrap();
      } catch (_) {}
    }
  });

  // Tek bir global timer; tüm uygulama ömrü boyunca çalışır.
  _toxPoller = Timer.periodic(const Duration(milliseconds: 250), (_) async {
    try {
      final n = await btox.pollToxEvents();
      if (n > 0) {
        toxPollTick.value = toxPollTick.value + 1;
        // Yeni event geldiyse tamamlanmış transfer olabilir → public Downloads'a kopyala.
        await _publishCompletedTransfers();
      }
      // Bildirim olaylarını her tick'te çek (her durumda). Arka plandayken
      // sistem bildirimi göster, ön plandaysak (ve aktif chat değilse)
      // sessizce geç.
      try {
        final items = await btox.drainNotifications();
        for (final it in items) {
          // kind: 0 = mesaj, 1 = dosya. Aktif sohbet açık değilse okunmadı say.
          final fid = it.friendId;
          final isActiveChat = _appInForeground && activeChatFriendId == fid;
          if (it.kind == 0 && !isActiveChat) {
            _bumpUnread(fid);
          }
          if (isActiveChat) continue;
          await _showNotif(it);
        }
      } catch (_) {}
    } catch (_) {}
  });

  // Bildirim alt yapısını başlat ve POST_NOTIFICATIONS izni iste.
  await _initNotifications();

  runApp(const BtoxApp());
}

Future<void> _initNotifications() async {
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  const init = InitializationSettings(android: androidInit);
  try {
    await _notif.initialize(init);
    if (Platform.isAndroid) {
      final android = _notif.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();
    }
  } catch (e) {
    debugPrint('[BTOX] notif init fail: $e');
  }
}

Future<void> _showNotif(NotifyItem it) async {
  const android = AndroidNotificationDetails(
    'btox_messages',
    'BTOX mesajları',
    channelDescription: 'Gelen mesaj ve dosya bildirimleri',
    importance: Importance.high,
    priority: Priority.high,
    ticker: 'BTOX',
  );
  const details = NotificationDetails(android: android);
  // friend_id'yi notification id olarak kullan: aynı kişiden yeni bildirim
  // öncekiyle birleşir.
  final id = it.friendId.toInt() & 0x7fffffff;
  try {
    await _notif.show(id, it.title, it.body, details);
  } catch (_) {}
}

class BtoxApp extends StatefulWidget {
  const BtoxApp({super.key});

  @override
  State<BtoxApp> createState() => _BtoxAppState();
}

class _BtoxAppState extends State<BtoxApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInForeground = state == AppLifecycleState.resumed;
  }

  @override
  Widget build(BuildContext context) {
    // Modern qTox-esinli palet
    const brandGreen = Color(0xFF2AA763);     // ana marka rengi
    const brandDeep  = Color(0xFF14532D);     // koyu vurgu
    const bgLight    = Color(0xFFEFF4F1);     // hafif yeşilimsi gri
    const surfaceLight = Color(0xFFFFFFFF);
    return MaterialApp(
      title: 'BTOX',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: bgLight,
        colorScheme: ColorScheme.fromSeed(
          seedColor: brandGreen,
          brightness: Brightness.light,
        ).copyWith(
          primary: brandGreen,
          secondary: brandDeep,
          surface: surfaceLight,
          surfaceContainerLowest: surfaceLight,
          surfaceContainerLow: const Color(0xFFF1F3F5),
          surfaceContainer: const Color(0xFFEDEFF2),
          surfaceContainerHigh: const Color(0xFFE6EAEE),
          surfaceContainerHighest: const Color(0xFFDFE4E9),
          outlineVariant: const Color(0xFFE3E6EA),
        ),
        textTheme: const TextTheme(
          titleLarge:  TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3),
          titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.2),
          titleSmall:  TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          bodyLarge:   TextStyle(fontSize: 15, height: 1.35),
          bodyMedium:  TextStyle(fontSize: 14, height: 1.35),
          bodySmall:   TextStyle(fontSize: 12, height: 1.3),
          labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.4),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(
            color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
          iconTheme: IconThemeData(color: Colors.white),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: surfaceLight,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF1F3F5),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: const BorderSide(color: brandGreen, width: 1.5),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          hintStyle: TextStyle(color: Colors.black.withOpacity(0.42), fontSize: 14),
        ),
        dividerTheme: const DividerThemeData(
          space: 0, thickness: 0.6, color: Color(0xFFE3E6EA),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: brandGreen,
          foregroundColor: Colors.white,
          elevation: 4,
          highlightElevation: 6,
          shape: CircleBorder(),
        ),
        listTileTheme: const ListTileThemeData(
          horizontalTitleGap: 12,
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          backgroundColor: brandDeep,
          contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0F1115),
        colorScheme: ColorScheme.fromSeed(
          seedColor: brandGreen,
          brightness: Brightness.dark,
        ).copyWith(
          primary: const Color(0xFF3DBE7A),
          secondary: brandGreen,
          surface: const Color(0xFF15181D),
          surfaceContainerLowest: const Color(0xFF0F1115),
          surfaceContainerLow: const Color(0xFF15181D),
          surfaceContainer: const Color(0xFF1B1F25),
          surfaceContainerHigh: const Color(0xFF22272E),
          surfaceContainerHighest: const Color(0xFF2A2F37),
          outlineVariant: const Color(0xFF2A2F37),
        ),
        textTheme: const TextTheme(
          titleLarge:  TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: Colors.white),
          titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.2, color: Colors.white),
          titleSmall:  TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(
            color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600,
          ),
          iconTheme: IconThemeData(color: Colors.white),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: const Color(0xFF1B1F25),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF1B1F25),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: const BorderSide(color: Color(0xFF3DBE7A), width: 1.5),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          hintStyle: TextStyle(color: Colors.white.withOpacity(0.42), fontSize: 14),
        ),
        dividerTheme: const DividerThemeData(
          space: 0, thickness: 0.6, color: Color(0xFF22272E),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: Color(0xFF3DBE7A),
          foregroundColor: Colors.white,
          elevation: 4,
          shape: CircleBorder(),
        ),
      ),
      home: const _BootGate(),
    );
  }
}

/// İlk girişte profil adı boşsa kullanıcıdan ister; sonra ana ekrana geçer.
class _BootGate extends StatefulWidget {
  const _BootGate();

  @override
  State<_BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<_BootGate> {
  bool _checked = false;
  bool _needsName = false;
  final _nameCtl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final n = await btox.getSelfName();
    if (!mounted) return;
    setState(() {
      _needsName = n.trim().isEmpty;
      _checked = true;
    });
  }

  Future<void> _save() async {
    final name = _nameCtl.text.trim();
    if (name.isEmpty) return;
    setState(() => _saving = true);
    await btox.setSelfName(name: name);
    if (!mounted) return;
    setState(() {
      _needsName = false;
      _saving = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_needsName) {
      return const HomeScreen();
    }
    return Scaffold(
      appBar: AppBar(title: const Text('BTOX\'a Hoş Geldin')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            const Text(
              'Görünen adın ne olsun?',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              'Bu ad, mesaj gönderdiğin kişilerde (qTox / uTox / Toxic vb.) '
              'senin yerine görünecek. Sonradan ayarlardan değiştirebilirsin.',
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _nameCtl,
              autofocus: true,
              maxLength: 128,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Adın',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.check),
              label: Text(_saving ? 'Kaydediliyor...' : 'Devam et'),
            ),
          ],
        ),
      ),
    );
  }
}

// Android'de dosya yazma izni `main()` içinde `_requestStoragePermissions()`
// tarafından isteniyor (aşağıda). Daha önce burada top-level bir blok vardı,
// Dart'ta top-level statement olmadığı için derlenmiyordu — kaldırıldı.

