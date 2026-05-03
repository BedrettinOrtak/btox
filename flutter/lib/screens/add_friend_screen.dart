import 'package:flutter/material.dart';

import '../bridge_generated.dart';

class AddFriendScreen extends StatefulWidget {
  const AddFriendScreen({super.key});

  @override
  State<AddFriendScreen> createState() => _AddFriendScreenState();
}

class _AddFriendScreenState extends State<AddFriendScreen> {
  final _toxIdController = TextEditingController();
  final _messageController = TextEditingController(
    text: 'BTOX üzerinden arkadaşlık isteği',
  );
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _toxIdController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final id = _toxIdController.text.trim().toUpperCase();
    if (id.length != 76) {
      setState(() => _error = 'Tox ID 76 karakter olmalı (şu an ${id.length})');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await btox.sendFriendRequest(
        toxId: id,
        message: _messageController.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Arkadaşlık isteği gönderildi')),
      );
      Navigator.pop(context);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Arkadaş Ekle')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _toxIdController,
              maxLength: 76,
              decoration: const InputDecoration(
                labelText: 'Tox ID (76 karakter HEX)',
                border: OutlineInputBorder(),
                hintText: 'ÖRN: 76A1B2C3...',
              ),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _messageController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'İstek Mesajı',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send),
              label: Text(_sending ? 'Gönderiliyor...' : 'İstek Gönder'),
              onPressed: _sending ? null : _send,
            ),
          ],
        ),
      ),
    );
  }
}
