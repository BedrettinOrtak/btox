import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../bridge_generated.dart';
import '../main.dart' show toxPollTick, activeChatFriendId;
import '../widgets/push_to_talk_button.dart';
import 'file_transfer_screen.dart';

class ChatScreen extends StatefulWidget {
  final Friend friend;
  const ChatScreen({super.key, required this.friend});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<ChatMessage> _messages = [];
  List<FileTransferInfo> _activeTransfers = [];
  int _lastMsgCount = 0;

  @override
  void initState() {
    super.initState();
    activeChatFriendId = widget.friend.id;
    _loadHistory();
    _loadTransfers();
    // Global Tox poller olayları drain ediyor; biz sadece tick aldıkça
    // sohbet geçmişini tazeliyoruz (yeni mesaj geldiyse setState).
    toxPollTick.addListener(_onTick);
  }

  void _onTick() {
    _loadHistory();
    _loadTransfers();
  }

  @override
  void dispose() {
    if (activeChatFriendId == widget.friend.id) activeChatFriendId = null;
    toxPollTick.removeListener(_onTick);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final h = await btox.getChatHistory(friendId: widget.friend.id);
    if (!mounted) return;
    if (h.length == _lastMsgCount) return;
    _lastMsgCount = h.length;
    setState(() => _messages = h);
    _scrollToBottom();
  }

  Future<void> _loadTransfers() async {
    try {
      final all = await btox.listTransfers();
      final mine = all.where((t) => t.friendId == widget.friend.id).toList();
      if (!mounted) return;
      // gereksiz setState'i önle
      bool changed = mine.length != _activeTransfers.length;
      if (!changed) {
        for (var i = 0; i < mine.length; i++) {
          if (mine[i].transferId != _activeTransfers[i].transferId ||
              mine[i].bytesTransferred != _activeTransfers[i].bytesTransferred ||
              mine[i].state != _activeTransfers[i].state) {
            changed = true;
            break;
          }
        }
      }
      if (changed) setState(() => _activeTransfers = mine);
    } catch (_) {}
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    await btox.sendTextMessage(friendId: widget.friend.id, text: text);
    _loadHistory();
  }

  Future<void> _pickAndSendFile() async {
    final result = await FilePicker.platform.pickFiles(withData: false);
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    final path = picked.path;
    if (path == null) return;
    try {
      final size = await File(path).length();
      final t = await btox.startFileSend(
        friendId: widget.friend.id,
        filePath: path,
        chunkSize: 1024 * 1024,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${t.fileName} gönderiliyor (${_human(size)})'),
          action: SnackBarAction(
            label: 'Aktarımlar',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FileTransferScreen(friend: widget.friend),
              ),
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Dosya gönderilemedi: $e')));
    }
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
      appBar: AppBar(
        title: Text(widget.friend.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.swap_vert),
            tooltip: 'Aktarımlar',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FileTransferScreen(friend: widget.friend),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(8),
              itemCount: _messages.length,
              itemBuilder: (_, i) => _Bubble(msg: _messages[i]),
            ),
          ),
          if (_activeTransfers.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).dividerColor,
                    width: 0.5,
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: _activeTransfers
                    .map((t) => _TransferStrip(
                          transfer: t,
                          onCancel: () async {
                            try {
                              await btox.cancelTransfer(transferId: t.transferId);
                              _loadTransfers();
                            } catch (_) {}
                          },
                        ))
                    .toList(),
              ),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  PushToTalkButton(friendId: widget.friend.id),
                  IconButton(
                    icon: const Icon(Icons.attach_file),
                    tooltip: 'Dosya gönder',
                    onPressed: _pickAndSendFile,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      decoration: const InputDecoration(
                        hintText: 'Mesaj yaz...',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    icon: const Icon(Icons.send),
                    onPressed: _send,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage msg;
  const _Bubble({required this.msg});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: msg.outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        decoration: BoxDecoration(
          color: msg.outgoing ? scheme.primary : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          msg.text,
          style: TextStyle(
            color: msg.outgoing ? scheme.onPrimary : scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class _TransferStrip extends StatelessWidget {
  final FileTransferInfo transfer;
  final VoidCallback onCancel;
  const _TransferStrip({required this.transfer, required this.onCancel});

  String _human(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double v = bytes.toDouble();
    int u = 0;
    while (v >= 1024 && u < units.length - 1) {
      v /= 1024;
      u++;
    }
    return '${v.toStringAsFixed(1)} ${units[u]}';
  }

  @override
  Widget build(BuildContext context) {
    final total = transfer.totalSize;
    final sent = transfer.bytesTransferred;
    final progress = total > 0 ? (sent / total).clamp(0.0, 1.0) : 0.0;
    final isDone = transfer.state == 'done';
    final isCancelled = transfer.state == 'cancelled';
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            isDone
                ? Icons.check_circle
                : isCancelled
                    ? Icons.cancel
                    : Icons.upload_file,
            size: 18,
            color: isDone
                ? Colors.green
                : isCancelled
                    ? scheme.error
                    : scheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  transfer.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 2),
                LinearProgressIndicator(
                  value: isDone ? 1.0 : progress,
                  minHeight: 4,
                ),
                const SizedBox(height: 2),
                Text(
                  '${_human(sent)} / ${_human(total)} • ${(progress * 100).toStringAsFixed(0)}%'
                  '${isDone ? " • tamamlandı" : isCancelled ? " • iptal" : ""}',
                  style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (!isDone && !isCancelled)
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: 'İptal',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: onCancel,
            ),
        ],
      ),
    );
  }
}
