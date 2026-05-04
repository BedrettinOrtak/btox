import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'bridge_generated.dart';
import 'screens/home_screen.dart';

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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Profil dosyalarının saklanacağı dizin (uygulamaya özel, kalıcı).
  final docs = await getApplicationDocumentsDirectory();
  // Rust çekirdeğini başlat (flutter_rust_bridge üzerinden).
  await btox.initCore(dataDir: docs.path);
  // Varsayılan profil ile Tox kimliğini yükle ya da üret.
  await btox.createOrLoadIdentity(profileName: 'default');

  // Halka açık indirme klasörünü ayarla. Android'de önce sistemin Downloads
  // klasörünü dene; izin / kapsam dışı kalırsa uygulama özel external'a düş.
  try {
    String? dlPath;
    if (Platform.isAndroid) {
      // Public Downloads (genelde tüm sürümlerde okunabilir, eski sürümlerde yazılabilir).
      const publicDownload = '/storage/emulated/0/Download/btox';
      try {
        final d = Directory(publicDownload);
        if (!d.existsSync()) d.createSync(recursive: true);
        // Test yazma
        final probe = File('${d.path}/.btox_probe');
        probe.writeAsStringSync('ok');
        probe.deleteSync();
        dlPath = d.path;
      } catch (_) {
        // Scoped storage nedeniyle yazılamadı → app-specific external dir
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          final sub = Directory('${ext.path}/Download');
          if (!sub.existsSync()) sub.createSync(recursive: true);
          dlPath = sub.path;
        }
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
      }
      // Bildirim olaylarını her tick'te çek (her durumda). Arka plandayken
      // sistem bildirimi göster, ön plandaysak (ve aktif chat değilse)
      // sessizce geç.
      try {
        final items = await btox.drainNotifications();
        for (final it in items) {
          if (_appInForeground && activeChatFriendId == it.friendId) continue;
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
    return MaterialApp(
      title: 'BTOX',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E88E5),
          brightness: Brightness.light,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E88E5),
          brightness: Brightness.dark,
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

// Android'de dosya yazma izni iste (Android 13+ için ek medya izinleri de dahil)
if (Platform.isAndroid) {
  final perms = [
    Permission.storage,
    Permission.manageExternalStorage,
    Permission.photos,
    Permission.videos,
    Permission.audio,
  ];
  for (final p in perms) {
    final status = await p.request();
    debugPrint('[BTOX] permission ${p.value} => $status');
  }
}
