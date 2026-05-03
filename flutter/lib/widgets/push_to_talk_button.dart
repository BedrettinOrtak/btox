import 'package:flutter/material.dart';

import '../bridge_generated.dart';

/// Push-to-Talk butonu — geçici UI stub'ı.
///
/// `record` paketi şimdilik devre dışı (Android için Kotlin incremental
/// cache sorunu nedeniyle). UI iskeleti çalışır ve Rust tarafına PTT
/// oturum sinyalleri gönderir; gerçek PCM yakalama daha sonra eklenecek.
class PushToTalkButton extends StatefulWidget {
  final int friendId;
  const PushToTalkButton({super.key, required this.friendId});

  @override
  State<PushToTalkButton> createState() => _PushToTalkButtonState();
}

class _PushToTalkButtonState extends State<PushToTalkButton> {
  bool _active = false;
  int? _sessionId;

  Future<void> _start() async {
    if (_active) return;
    setState(() => _active = true);
    try {
      _sessionId = await btox.startPttSession(friendId: widget.friendId);
    } catch (_) {}
  }

  Future<void> _stop() async {
    if (!_active) return;
    setState(() => _active = false);
    final id = _sessionId;
    if (id != null) {
      try {
        await btox.endPttSession(sessionId: id);
      } catch (_) {}
    }
    _sessionId = null;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _start(),
      onTapUp: (_) => _stop(),
      onTapCancel: _stop,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 80,
        height: 80,
        decoration: BoxDecoration(
          color: _active ? Colors.redAccent : Colors.blueGrey,
          shape: BoxShape.circle,
          boxShadow: [
            if (_active)
              const BoxShadow(
                color: Colors.redAccent,
                blurRadius: 12,
                spreadRadius: 2,
              ),
          ],
        ),
        child: const Icon(Icons.mic, size: 40, color: Colors.white),
      ),
    );
  }
}
