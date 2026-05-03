import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'bridge_generated.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Profil dosyalarının saklanacağı dizin (uygulamaya özel, kalıcı).
  final docs = await getApplicationDocumentsDirectory();
  // Rust çekirdeğini başlat (flutter_rust_bridge üzerinden).
  await btox.initCore(dataDir: docs.path);
  // Varsayılan profil ile Tox kimliğini yükle ya da üret.
  await btox.createOrLoadIdentity(profileName: 'default');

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

  runApp(const BtoxApp());
}

class BtoxApp extends StatelessWidget {
  const BtoxApp({super.key});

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
      home: const HomeScreen(),
    );
  }
}
