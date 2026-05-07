import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../bridge_generated.dart';

/// Push-to-Talk butonu — basılı tut: ses kaydı, bırak: dosya olarak gönderir.
///
/// Toxcore'un toxav modülü henüz bağlanmadığı için sesi düşük kbps AAC olarak
/// kaydediyoruz ve mevcut chunk dosya transferi altyapısı üzerinden anlık
/// gönderiyoruz. Karşı taraf qTox / uTox / başka BTOX olabilir.
class PushToTalkButton extends StatefulWidget {
  final int friendId;
  const PushToTalkButton({super.key, required this.friendId});

  @override
  State<PushToTalkButton> createState() => _PushToTalkButtonState();
}

class _PushToTalkButtonState extends State<PushToTalkButton> {
  final AudioRecorder _recorder = AudioRecorder();
  bool _active = false;
  String? _currentPath;
  DateTime? _startedAt;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;

  @override
  void dispose() {
    _ticker?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  Future<bool> _ensureMicPermission() async {
    final status = await Permission.microphone.status;
    if (status.isGranted) return true;
    final res = await Permission.microphone.request();
    return res.isGranted;
  }

  Future<void> _start() async {
    if (_active) return;
    if (!await _ensureMicPermission()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mikrofon izni verilmedi')),
      );
      return;
    }
    if (!await _recorder.hasPermission()) return;

    final dir = await getTemporaryDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final path = '${dir.path}/btox_ptt_$ts.m4a';

    try {
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 32000,
          sampleRate: 22050,
          numChannels: 1,
        ),
        path: path,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kayıt başlatılamadı: $e')),
      );
      return;
    }

    setState(() {
      _active = true;
      _currentPath = path;
      _startedAt = DateTime.now();
      _elapsed = Duration.zero;
    });
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || _startedAt == null) return;
      setState(() => _elapsed = DateTime.now().difference(_startedAt!));
    });
  }

  Future<void> _stop({bool send = true}) async {
    if (!_active) return;
    _ticker?.cancel();
    _ticker = null;

    String? recordedPath;
    try {
      recordedPath = await _recorder.stop();
    } catch (_) {}
    recordedPath ??= _currentPath;

    final dur = _elapsed;
    setState(() {
      _active = false;
      _currentPath = null;
      _startedAt = null;
      _elapsed = Duration.zero;
    });

    if (recordedPath == null) return;
    final file = File(recordedPath);
    if (!file.existsSync()) return;

    if (!send || dur.inMilliseconds < 400) {
      try { await file.delete(); } catch (_) {}
      return;
    }

    final size = await file.length();
    if (size == 0) {
      try { await file.delete(); } catch (_) {}
      return;
    }

    try {
      await btox.startFileSend(
        friendId: widget.friendId,
        filePath: recordedPath,
        chunkSize: 64 * 1024,
      );
      if (!mounted) return;
      final secs = (dur.inMilliseconds / 1000).toStringAsFixed(1);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('🎙️ Sesli mesaj gönderildi ($secs sn)')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gönderilemedi: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _start(),
      onTapUp: (_) => _stop(send: true),
      onTapCancel: () => _stop(send: false),
      onLongPressStart: (_) => _start(),
      onLongPressEnd: (_) => _stop(send: true),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: _active ? 110 : 56,
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: _active ? Colors.redAccent : Colors.blueGrey,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            if (_active)
              const BoxShadow(
                color: Colors.redAccent,
                blurRadius: 14,
                spreadRadius: 2,
              ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _active ? Icons.fiber_manual_record : Icons.mic,
              size: _active ? 18 : 26,
              color: Colors.white,
            ),
            if (_active) ...[
              const SizedBox(width: 6),
              Text(
                _formatDur(_elapsed),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatDur(Duration d) {
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final m = d.inMinutes.toString().padLeft(2, '0');
    return '$m:$s';
  }
}
