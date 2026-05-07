import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../bridge_generated.dart';
import '../main.dart' show toxPollTick, currentDownloadsDir, lastPublishedFilePath;

/// Chunk tabanlı (10 GB+) dosya gönderim ekranı.
class FileTransferScreen extends StatefulWidget {
  final Friend friend;
  const FileTransferScreen({super.key, required this.friend});

  @override
  State<FileTransferScreen> createState() => _FileTransferScreenState();
}

class _FileTransferScreenState extends State<FileTransferScreen> {
  List<FileTransferInfo> _transfers = [];

  static const int _defaultChunk = 1024 * 1024; // 1 MiB

  @override
  void initState() {
    super.initState();
    _refresh();
    toxPollTick.addListener(_refresh);
    lastPublishedFilePath.addListener(_onPublished);
  }

  @override
  void dispose() {
    toxPollTick.removeListener(_refresh);
    lastPublishedFilePath.removeListener(_onPublished);
    super.dispose();
  }

  Future<void> _refresh() async {
    final list = await btox.listTransfers();
    if (!mounted) return;
    setState(() => _transfers = list);
  }

  void _onPublished() {
    final p = lastPublishedFilePath.value;
    if (p == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Dosya kaydedildi → $p'),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Future<void> _pickAndSend() async {
    // withData=false → büyük dosyalar için RAM'e yüklemiyoruz, sadece path alıyoruz.
    final result = await FilePicker.platform.pickFiles(withData: false);
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    final path = picked.path;
    if (path == null) return;

    final size = await File(path).length();
    final t = await btox.startFileSend(
      friendId: widget.friend.id,
      filePath: path,
      chunkSize: _defaultChunk,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${t.fileName} kuyruğa alındı '
          '(${_human(size)}, chunk ${_human(_defaultChunk)})',
        ),
      ),
    );
    _refresh();
  }

  String _human(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double v = bytes.toDouble();
    int u = 0;
    while (v >= 1024 && u < units.length - 1) {
      v /= 1024;
      u++;
    }
    return '${v.toStringAsFixed(2)} ${units[u]}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Dosya Aktarımı — ${widget.friend.name}')),
      body: Column(
        children: [
          ValueListenableBuilder<String?>(
            valueListenable: lastPublishedFilePath,
            builder: (_, lastPath, __) => Container(
              width: double.infinity,
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              padding: const EdgeInsets.all(8),
              child: Text(
                lastPath != null
                    ? 'Son alınan dosya → $lastPath\n(Dosyalar uygulamasında: Downloads/btox)'
                    : (Platform.isAndroid
                        ? 'Gelen dosyalar tamamlanınca Downloads/btox altına kaydedilir.'
                        : (currentDownloadsDir.value == null
                            ? 'Gelen dosyalar: (henüz çözülmedi)'
                            : 'Gelen dosyalar → ${currentDownloadsDir.value}')),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: _transfers.isEmpty
                  ? ListView(
                      children: const [
                        SizedBox(height: 200),
                        Center(child: Text('Aktif transfer yok')),
                      ],
                    )
                  : ListView.builder(
                      itemCount: _transfers.length,
                      itemBuilder: (_, i) {
                        final t = _transfers[i];
                        final progress = t.totalSize == 0
                            ? 0.0
                            : t.bytesTransferred / t.totalSize;
                        return ListTile(
                          leading: const Icon(Icons.insert_drive_file),
                          title: Text(t.fileName),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_human(t.bytesTransferred)} / ${_human(t.totalSize)}'
                                ' • ${t.state}',
                              ),
                              const SizedBox(height: 4),
                              LinearProgressIndicator(value: progress),
                            ],
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) async {
                              switch (action) {
                                case 'pause':
                                  await btox.pauseTransfer(transferId: t.transferId);
                                  break;
                                case 'resume':
                                  await btox.resumeTransfer(transferId: t.transferId);
                                  break;
                                case 'cancel':
                                  await btox.cancelTransfer(transferId: t.transferId);
                                  break;
                              }
                              _refresh();
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'pause', child: Text('Duraklat')),
                              PopupMenuItem(value: 'resume', child: Text('Devam Et')),
                              PopupMenuItem(value: 'cancel', child: Text('İptal')),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.upload_file),
        label: const Text('Dosya Seç & Gönder'),
        onPressed: _pickAndSend,
      ),
    );
  }
}
