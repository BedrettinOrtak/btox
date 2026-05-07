import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../bridge_generated.dart';
import '../main.dart' show toxPollTick, activeChatFriendId, clearUnread;
import '../message_filter.dart';
import '../widgets/push_to_talk_button.dart';
import '../widgets/tox_avatar.dart';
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

  // Filtre durumu
  Set<int> _deletedTs = {};
  int _clearedBefore = 0;

  // Cevaplama durumu
  ChatMessage? _replyTo;

  // Son mesaj değişim takibi
  int _lastMsgTimestamp = 0;
  int _lastMsgCount = 0;

  @override
  void initState() {
    super.initState();
    activeChatFriendId = widget.friend.id;
    clearUnread(widget.friend.id);
    _loadFilter().then((_) => _loadHistory());
    _loadTransfers();
    // Global Tox poller olayları drain ediyor; biz sadece tick aldıkça
    // sohbet geçmişini tazeliyoruz (yeni mesaj geldiyse setState).
    toxPollTick.addListener(_onTick);
  }

  void _onTick() {
    // Bu sohbet açıkken gelen mesajlar otomatik okunmuş sayılır.
    clearUnread(widget.friend.id);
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

  Future<void> _loadFilter() async {
    final deleted = await MessageFilter.deletedTimestamps(widget.friend.id);
    final cleared = await MessageFilter.clearedBefore(widget.friend.id);
    if (!mounted) return;
    _deletedTs = deleted;
    _clearedBefore = cleared;
  }

  Future<void> _loadHistory() async {
    final h = await btox.getChatHistory(friendId: widget.friend.id);
    if (!mounted) return;
    final filtered = h
        .where((m) =>
            m.timestamp > _clearedBefore &&
            !_deletedTs.contains(m.timestamp))
        .toList();
    final lastTs = filtered.isEmpty ? 0 : filtered.last.timestamp;
    if (lastTs == _lastMsgTimestamp && filtered.length == _lastMsgCount) return;
    final shouldScroll = filtered.length > _lastMsgCount;
    _lastMsgTimestamp = lastTs;
    _lastMsgCount = filtered.length;
    setState(() => _messages = filtered);
    if (shouldScroll) _scrollToBottom();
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

  // Seçilen mesaj için uzun-basış menüsü
  void _showMessageMenu(ChatMessage msg) {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text('Cevapla'),
              onTap: () {
                Navigator.pop(context);
                setState(() => _replyTo = msg);
                _input.selection = TextSelection.fromPosition(
                  TextPosition(offset: _input.text.length),
                );
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline,
                  color: Theme.of(context).colorScheme.error),
              title: Text('Sil',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error)),
              onTap: () async {
                Navigator.pop(context);
                await MessageFilter.markDeleted(
                    widget.friend.id, msg.timestamp);
                if (!mounted) return;
                setState(() {
                  _deletedTs = {..._deletedTs, msg.timestamp};
                  _messages = _messages
                      .where((m) => m.timestamp != msg.timestamp)
                      .toList();
                  _lastMsgCount = _messages.length;
                  if (_replyTo?.timestamp == msg.timestamp) _replyTo = null;
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _quoteText(String text) {
    // Çok satırlı alıntıyı "> " ile işaretle
    const maxLen = 120;
    final truncated =
        text.length > maxLen ? '${text.substring(0, maxLen)}…' : text;
    return truncated.split('\n').map((l) => '> $l').join('\n');
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    String toSend = text;
    if (_replyTo != null) {
      toSend = '${_quoteText(_replyTo!.text)}\n$text';
      setState(() => _replyTo = null);
    }
    await btox.sendTextMessage(friendId: widget.friend.id, text: toSend);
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

  String _localStatus(String s) {
    switch (s.toLowerCase()) {
      case 'online':  return '● Çevrimiçi';
      case 'offline': return '● Çevrimdışı';
      case 'away':    return '● Uzakta';
      case 'busy':    return '● Meşgul';
      default:        return s.isEmpty ? '● Çevrimdışı' : s;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOnline = widget.friend.status.toLowerCase() == 'online';
    final stColor = toxUserStatusColor(
        connected: isOnline, userStatus: widget.friend.userStatus);
    final statusLabel = isOnline
        ? (widget.friend.statusMessage.isNotEmpty
            ? widget.friend.statusMessage
            : toxUserStatusLabel(widget.friend.userStatus))
        : 'Çevrimdışı';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerGradient = isDark
        ? const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF14532D), Color(0xFF0B2F1A)],
          )
        : const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF2AA763), Color(0xFF14532D)],
          );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
      extendBodyBehindAppBar: false,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: Container(
          decoration: BoxDecoration(
            gradient: headerGradient,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.4 : 0.1),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            titleSpacing: 0,
            title: Row(
              children: [
                ToxAvatar(
                  name: widget.friend.name,
                  size: 38,
                  statusColor: stColor,
                  imagePath: widget.friend.avatarPath.isEmpty
                      ? null
                      : widget.friend.avatarPath,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.friend.name.isEmpty ? '(isimsiz)' : widget.friend.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          letterSpacing: -0.2,
                        ),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 1),
                      Row(
                        children: [
                          Container(
                            width: 6, height: 6,
                            decoration: BoxDecoration(
                              color: stColor, shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                    color: stColor.withOpacity(0.7),
                                    blurRadius: 4),
                              ],
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withOpacity(0.85),
                              fontWeight: FontWeight.w500,
                              fontStyle: isOnline &&
                                      widget.friend.statusMessage.isNotEmpty
                                  ? FontStyle.italic
                                  : FontStyle.normal,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.swap_vert_rounded, color: Colors.white),
                tooltip: 'Aktarımlar',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FileTransferScreen(friend: widget.friend),
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? const [Color(0xFF0F1115), Color(0xFF15181D)]
                : const [Color(0xFFEFF4F1), Color(0xFFE3ECE6)],
          ),
        ),
        child: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(8),
              itemCount: _messages.length,
              itemBuilder: (_, i) => _Bubble(
                msg: _messages[i],
                onLongPress: () => _showMessageMenu(_messages[i]),
              ),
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
                              await btox.cancelTransfer(
                                  transferId: t.transferId);
                              _loadTransfers();
                            } catch (_) {}
                          },
                        ))
                    .toList(),
              ),
            ),
          // Cevap önizlemesi
          if (_replyTo != null)
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color:
                    Theme.of(context).colorScheme.surfaceContainerLow,
                border: Border(
                  top: BorderSide(
                      color: Theme.of(context).dividerColor, width: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _replyTo!.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color:
                            Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => setState(() => _replyTo = null),
                  ),
                ],
              ),
            ),
          SafeArea(
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).dividerColor,
                    width: 0.5,
                  ),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  PushToTalkButton(friendId: widget.friend.id),
                  IconButton(
                    icon: Icon(Icons.attach_file_rounded,
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                    tooltip: 'Dosya gönder',
                    onPressed: _pickAndSendFile,
                  ),
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(maxHeight: 120),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: TextField(
                        controller: _input,
                        maxLines: null,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          hintText: 'Mesaj yaz…',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          fillColor: Colors.transparent,
                          filled: false,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Theme.of(context).colorScheme.primary,
                          const Color(0xFF14532D),
                        ],
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withOpacity(0.35),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _send,
                        child: const Padding(
                          padding: EdgeInsets.all(11),
                          child: Icon(Icons.send_rounded,
                              color: Colors.white, size: 20),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      ), // body Container
      ), // Scaffold
    ); // AnnotatedRegion
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage msg;
  final VoidCallback? onLongPress;
  const _Bubble({required this.msg, this.onLongPress});

  static String _formatStamp(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    final dd = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final yyyy = dt.year.toString();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$dd.$mo.$yyyy $hh:$mm';
  }

  /// Mesaj metnini alıntı satırları ("> ...") ve gövde olarak ayırır.
  static ({String quote, String body}) _parseQuote(String text) {
    final lines = text.split('\n');
    final qLines = <String>[];
    int i = 0;
    while (i < lines.length && lines[i].startsWith('> ')) {
      qLines.add(lines[i].substring(2));
      i++;
    }
    final body = lines.sublist(i).join('\n').trimLeft();
    return (quote: qLines.join('\n'), body: body);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final timeLabel = _formatStamp(msg.timestamp);
    final metaColor = msg.outgoing
        ? (isDark ? Colors.white60 : const Color(0xFF4A7A4A))
        : scheme.onSurfaceVariant;

    // Modern, qTox + Telegram esinli renkler
    final bubbleBg = msg.outgoing
        ? (isDark ? const Color(0xFF1F4D2E) : const Color(0xFFDCF7E3))
        : (isDark ? const Color(0xFF1B1F25) : Colors.white);

    final textColor = msg.outgoing
        ? (isDark ? Colors.white : const Color(0xFF0D2818))
        : scheme.onSurface;

    final parsed = _parseQuote(msg.text);
    final hasQuote = parsed.quote.isNotEmpty;
    final bodyText = hasQuote ? parsed.body : msg.text;

    return Align(
      alignment: msg.outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
          margin: EdgeInsets.only(
            top: 3, bottom: 3,
            left: msg.outgoing ? 56 : 4,
            right: msg.outgoing ? 4 : 56,
          ),
          padding: const EdgeInsets.fromLTRB(13, 8, 13, 6),
          decoration: BoxDecoration(
            color: bubbleBg,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(msg.outgoing ? 18 : 4),
              bottomRight: Radius.circular(msg.outgoing ? 4 : 18),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.25 : 0.05),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Alıntı bloğu
              if (hasQuote)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: msg.outgoing
                        ? (isDark ? Colors.white10 : const Color(0xFFB8E6B8))
                        : scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(6),
                    border: Border(
                      left: BorderSide(
                        color: msg.outgoing
                            ? const Color(0xFF2AAF29)
                            : scheme.primary,
                        width: 3,
                      ),
                    ),
                  ),
                  child: Text(
                    parsed.quote,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: metaColor),
                  ),
                ),
              // Gövde
              Padding(
                padding: const EdgeInsets.only(top: 1, bottom: 4),
                child: Text(bodyText, style: TextStyle(color: textColor, fontSize: 14)),
              ),
              // Zaman + onay işareti
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(timeLabel, style: TextStyle(fontSize: 10, color: metaColor)),
                  if (msg.outgoing) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.done, size: 13, color: metaColor),
                  ],
                ],
              ),
            ],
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
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w500),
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
                  style: TextStyle(
                      fontSize: 10, color: scheme.onSurfaceVariant),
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
