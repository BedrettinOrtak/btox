import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../bridge_generated.dart';
import '../main.dart' show toxPollTick;
import 'add_friend_screen.dart';
import 'chat_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _myToxId = '';
  List<Friend> _friends = [];
  int _connection = 0;
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    // Global poller'ın her olay tick'inde arkadaş listesini yenile.
    toxPollTick.addListener(_refresh);
    // Bağlantı durumu olay üretmiyor; ayrı düşük frekans timer'ı.
    _statusTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        final conn = await btox.getConnectionStatus();
        if (mounted && conn != _connection) {
          setState(() => _connection = conn);
        }
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    toxPollTick.removeListener(_refresh);
    _statusTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh({int? connection}) async {
    final id = await btox.getMyToxId();
    final friends = await btox.listFriends();
    final conn = connection ?? await btox.getConnectionStatus();
    if (!mounted) return;
    setState(() {
      _myToxId = id;
      _friends = friends;
      _connection = conn;
    });
  }

  Future<void> _copyToxId() async {
    await Clipboard.setData(ClipboardData(text: _myToxId));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Tox ID kopyalandı')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('BTOX'),
            const SizedBox(width: 10),
            Icon(
              _connection == 0
                  ? Icons.cloud_off
                  : (_connection == 1 ? Icons.cloud_queue : Icons.cloud_done),
              size: 18,
              color: _connection == 0 ? Colors.redAccent : Colors.greenAccent,
            ),
            const SizedBox(width: 6),
            Text(
              _connection == 0
                  ? 'Bağlanıyor'
                  : (_connection == 1 ? 'TCP' : 'UDP'),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => _refresh(),
          ),
        ],
      ),
      body: Column(
        children: [
          Card(
            margin: const EdgeInsets.all(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tox ID\'niz',
                      style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 4),
                  SelectableText(
                    _myToxId,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('Kopyala'),
                      onPressed: _copyToxId,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _friends.isEmpty
                ? const Center(child: Text('Henüz arkadaş eklenmedi'))
                : ListView.builder(
                    itemCount: _friends.length,
                    itemBuilder: (context, i) {
                      final f = _friends[i];
                      return ListTile(
                        leading: CircleAvatar(
                          child: Text(f.name.isNotEmpty ? f.name[0] : '?'),
                        ),
                        title: Text(f.name),
                        subtitle: Text(f.status),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ChatScreen(friend: f),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.person_add),
        label: const Text('Arkadaş Ekle'),
        onPressed: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AddFriendScreen()),
          );
          _refresh();
        },
      ),
    );
  }
}
