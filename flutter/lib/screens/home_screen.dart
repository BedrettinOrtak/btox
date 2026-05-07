import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../bridge_generated.dart';
import '../main.dart' show toxPollTick, unreadCounts, clearUnread;
import '../widgets/tox_avatar.dart';
import 'add_friend_screen.dart';
import 'chat_screen.dart';

const _kOnlineColor  = Color(0xFF2AAF29);
const _kOfflineColor = Color(0xFF888888);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _myToxId = '';
  String _myName = '';
  String _myAvatarPath = '';
  String _myStatusMessage = '';
  int _myUserStatus = 0; // 0=Online, 1=Away, 2=Busy
  List<Friend> _friends = [];
  int _connection = 0;
  Timer? _statusTimer;
  String _query = '';
  final _searchCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refresh();
    toxPollTick.addListener(_refresh);
    _statusTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        final conn = await btox.getConnectionStatus();
        if (mounted && conn != _connection) setState(() => _connection = conn);
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    toxPollTick.removeListener(_refresh);
    _statusTimer?.cancel();
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final id = await btox.getMyToxId();
    final name = await btox.getSelfName();
    final friends = await btox.listFriends();
    final conn = await btox.getConnectionStatus();
    final avatarPath = await btox.getSelfAvatarPath();
    final statusMsg = await btox.getSelfStatusMessage();
    final userStatus = await btox.getSelfUserStatus();
    if (!mounted) return;
    setState(() {
      _myToxId = id;
      _myName = name;
      _friends = friends;
      _connection = conn;
      _myAvatarPath = avatarPath;
      _myStatusMessage = statusMsg;
      _myUserStatus = userStatus;
    });
  }

  Future<void> _copyToxId() async {
    await Clipboard.setData(ClipboardData(text: _myToxId));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Tox ID panoya kopyalandı')),
    );
  }

  void _showQr() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36, height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),
            Text('Tox ID QR', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('Tara veya kopyala',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 13)),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: _myToxId.isNotEmpty
                  ? QrImageView(data: _myToxId, size: 220)
                  : const SizedBox(
                      width: 220, height: 220,
                      child: Center(child: CircularProgressIndicator())),
            ),
            const SizedBox(height: 20),
            SelectableText(
              _myToxId,
              style: const TextStyle(
                  fontFamily: 'monospace', fontSize: 10, height: 1.4),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _copyToxId,
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Kopyala'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Tamam'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String get _connLabel {
    switch (_connection) {
      case 1: return 'TCP üzerinden bağlı';
      case 2: return 'UDP üzerinden bağlı';
      default: return 'Bağlanıyor…';
    }
  }

  Color get _connColor => _connection > 0
      ? toxUserStatusColor(connected: true, userStatus: _myUserStatus)
      : _kOfflineColor;

  String get _myStatusLabel {
    if (_connection == 0) return 'Çevrimdışı';
    return toxUserStatusLabel(_myUserStatus);
  }

  // ---------------------------------------------------------------------------
  //  Profil düzenleyici (qTox tarzı): avatar seç, ad, durum, durum mesajı.
  // ---------------------------------------------------------------------------
  Future<void> _pickAvatar() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      final p = res?.files.single.path;
      if (p == null) return;
      await btox.setSelfAvatar(sourcePath: p);
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profil fotoğrafı güncellendi')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Avatar ayarlanamadı: $e')),
      );
    }
  }

  Future<void> _removeAvatar() async {
    await btox.setSelfAvatar(sourcePath: '');
    await _refresh();
  }

  Future<void> _setUserStatus(int s) async {
    await btox.setSelfUserStatus(status: s);
    await _refresh();
  }

  Future<void> _editStatusMessage() async {
    final ctl = TextEditingController(text: _myStatusMessage);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Durum mesajı'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 200,
          decoration: const InputDecoration(
            hintText: 'Bugün nasılsın?',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('Kaydet')),
        ],
      ),
    );
    if (result == null) return;
    await btox.setSelfStatusMessage(message: result);
    await _refresh();
  }

  Future<void> _editName() async {
    final ctl = TextEditingController(text: _myName);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Görünen ad'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 64,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('Kaydet')),
        ],
      ),
    );
    if (result == null || result.isEmpty) return;
    await btox.setSelfName(name: result);
    await _refresh();
  }

  void _showProfileSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        Widget statusOption(int s, String label, Color color, IconData icon) {
          final selected = _myUserStatus == s;
          return ListTile(
            leading: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color.withOpacity(0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 18, color: color),
            ),
            title: Text(label),
            trailing: selected
                ? Icon(Icons.check_circle, color: cs.primary, size: 22)
                : null,
            onTap: () async {
              Navigator.pop(ctx);
              await _setUserStatus(s);
            },
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 18),
                Stack(
                  children: [
                    ToxAvatar(
                      name: _myName,
                      size: 88,
                      imagePath: _myAvatarPath.isEmpty ? null : _myAvatarPath,
                      statusColor: _connColor,
                    ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Material(
                        color: cs.primary,
                        shape: const CircleBorder(),
                        elevation: 2,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () {
                            Navigator.pop(ctx);
                            _pickAvatar();
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(7),
                            child: Icon(Icons.camera_alt_rounded,
                                size: 16, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(_myName.isEmpty ? 'Ben' : _myName,
                    style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 2),
                Text(
                  _myStatusMessage.isEmpty
                      ? 'Durum mesajı yok'
                      : _myStatusMessage,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 13,
                    fontStyle: _myStatusMessage.isEmpty
                        ? FontStyle.italic
                        : FontStyle.normal,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.edit_rounded),
                  title: const Text('Adı düzenle'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _editName();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.chat_bubble_outline_rounded),
                  title: const Text('Durum mesajını düzenle'),
                  subtitle: _myStatusMessage.isEmpty
                      ? null
                      : Text(_myStatusMessage,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () {
                    Navigator.pop(ctx);
                    _editStatusMessage();
                  },
                ),
                if (_myAvatarPath.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.delete_outline,
                        color: Colors.redAccent),
                    title: const Text('Avatarı kaldır',
                        style: TextStyle(color: Colors.redAccent)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _removeAvatar();
                    },
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'DURUM',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                statusOption(0, 'Çevrimiçi', const Color(0xFF2AAF29),
                    Icons.check_circle),
                statusOption(
                    1, 'Uzakta', const Color(0xFFE6B800), Icons.access_time),
                statusOption(
                    2, 'Meşgul', const Color(0xFFCC2222), Icons.do_not_disturb),
                const SizedBox(height: 6),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildProfileHeader(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shortId = _myToxId.length > 16
        ? '${_myToxId.substring(0, 8)}…${_myToxId.substring(_myToxId.length - 8)}'
        : _myToxId;

    final gradient = isDark
        ? const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF14532D), Color(0xFF0B2F1A)],
          )
        : const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF2AA763), Color(0xFF14532D)],
          );

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: const BorderRadius.only(
          bottomLeft: Radius.circular(28),
          bottomRight: Radius.circular(28),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.4 : 0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(
          20,
          MediaQuery.of(context).padding.top + 14,
          16,
          22),
      child: Row(
        children: [
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.25),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ToxAvatar(
              name: _myName,
              size: 56,
              statusColor: _connColor,
              imagePath: _myAvatarPath.isEmpty ? null : _myAvatarPath,
              onTap: _showProfileSheet,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _showProfileSheet,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _myName.isEmpty ? 'Ben' : _myName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        width: 8, height: 8,
                        decoration: BoxDecoration(
                          color: _connColor,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(color: _connColor.withOpacity(0.7), blurRadius: 6),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          _myStatusMessage.isNotEmpty
                              ? _myStatusMessage
                              : (_connection == 0 ? _connLabel : _myStatusLabel),
                          style: TextStyle(
                              color: Colors.white.withOpacity(0.85),
                              fontSize: 12,
                              fontWeight: FontWeight.w500),
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  GestureDetector(
                    onTap: _copyToxId,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            shortId,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              color: Colors.white.withOpacity(0.85),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.copy,
                              size: 11, color: Colors.white.withOpacity(0.7)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _HeaderBtn(icon: Icons.qr_code_2_rounded, onTap: _showQr),
        ],
      ),
    );
  }

  Widget _buildSearch() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: TextField(
        controller: _searchCtl,
        onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
        decoration: InputDecoration(
          hintText: 'Arkadaş ara…',
          prefixIcon: Icon(Icons.search,
              size: 20,
              color: Theme.of(context).colorScheme.onSurfaceVariant),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    _searchCtl.clear();
                    setState(() => _query = '');
                  },
                ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 92, height: 92,
              decoration: BoxDecoration(
                color: cs.primary.withOpacity(0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.people_alt_rounded,
                  size: 44, color: cs.primary.withOpacity(0.6)),
            ),
            const SizedBox(height: 20),
            Text('Henüz arkadaş yok',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: cs.onSurface.withOpacity(0.75),
                )),
            const SizedBox(height: 6),
            Text(
              'Tox ID\'ni paylaş ya da aşağıdaki + butonu ile\nyeni bir arkadaş ekle',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cs.onSurface.withOpacity(0.5),
                fontSize: 13, height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFriendTile(BuildContext context, Friend f, int unreadCount) {
    final hasUnread = unreadCount > 0;
    final isOnline = f.status.toLowerCase() == 'online';
    final stColor = toxUserStatusColor(
        connected: isOnline, userStatus: f.userStatus);
    final cs = Theme.of(context).colorScheme;

    // Alt satır: durum mesajı varsa onu, yoksa lokalize edilmiş durumu göster.
    String subtitle;
    Color subtitleColor;
    FontWeight subtitleWeight = FontWeight.w500;
    if (hasUnread) {
      subtitle = 'Yeni mesajın var';
      subtitleColor = cs.primary;
      subtitleWeight = FontWeight.w600;
    } else if (f.statusMessage.isNotEmpty) {
      subtitle = f.statusMessage;
      subtitleColor = cs.onSurface.withOpacity(0.6);
    } else if (isOnline) {
      subtitle = toxUserStatusLabel(f.userStatus);
      subtitleColor =
          f.userStatus == 0 ? _kOnlineColor : stColor;
    } else {
      subtitle = 'Çevrimdışı';
      subtitleColor = cs.onSurface.withOpacity(0.5);
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          clearUnread(f.id);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ChatScreen(friend: f)),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              ToxAvatar(
                name: f.name,
                size: 48,
                statusColor: stColor,
                imagePath: f.avatarPath.isEmpty ? null : f.avatarPath,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            f.name.isEmpty ? '(isimsiz)' : f.name,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight:
                                  hasUnread ? FontWeight.w700 : FontWeight.w600,
                              letterSpacing: -0.2,
                              color: cs.onSurface,
                            ),
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (hasUnread) _UnreadBadge(count: unreadCount),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: subtitleColor,
                        fontWeight: subtitleWeight,
                        fontStyle: !hasUnread && f.statusMessage.isNotEmpty
                            ? FontStyle.italic
                            : FontStyle.normal,
                      ),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _localizeStatus(String s) {
    switch (s.toLowerCase()) {
      case 'online': return 'Çevrimiçi';
      case 'offline': return 'Çevrimdışı';
      case 'away': return 'Uzakta';
      case 'busy': return 'Meşgul';
      default: return s;
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.isEmpty
        ? _friends
        : _friends.where((f) => f.name.toLowerCase().contains(_query)).toList();
    final cs = Theme.of(context).colorScheme;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        body: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: Theme.of(context).brightness == Brightness.dark
                  ? const [Color(0xFF0F1115), Color(0xFF15181D)]
                  : const [Color(0xFFEFF4F1), Color(0xFFE3ECE6)],
            ),
          ),
          child: Column(
            children: [
              _buildProfileHeader(context),
              _buildSearch(),
              if (_friends.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                  child: Row(
                    children: [
                      Text(
                        'ARKADAŞLAR',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: cs.onSurface.withOpacity(0.45),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                        decoration: BoxDecoration(
                          color: cs.primary.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${filtered.length}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                          ),
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: _refresh,
                        borderRadius: BorderRadius.circular(20),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(Icons.refresh_rounded,
                              size: 18,
                              color: cs.onSurface.withOpacity(0.5)),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _friends.isEmpty
                    ? _buildEmpty()
                    : ValueListenableBuilder<Map<int, int>>(
                        valueListenable: unreadCounts,
                        builder: (_, unread, __) {
                          if (filtered.isEmpty) {
                            return Center(
                              child: Text(
                                '"$_query" eşleşmedi',
                                style: TextStyle(
                                    color: cs.onSurface.withOpacity(0.5)),
                              ),
                            );
                          }
                          return ListView.separated(
                            padding: const EdgeInsets.only(bottom: 96, top: 4),
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => Padding(
                              padding: const EdgeInsets.only(left: 78),
                              child: Divider(
                                height: 1,
                                color: cs.outlineVariant.withOpacity(0.5),
                              ),
                            ),
                            itemBuilder: (ctx, i) {
                              final f = filtered[i];
                              return _buildFriendTile(ctx, f, unread[f.id] ?? 0);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AddFriendScreen()),
            );
            _refresh();
          },
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: const Text('Arkadaş Ekle',
              style: TextStyle(fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

class _HeaderBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _HeaderBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withOpacity(0.16),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 42, height: 42,
          alignment: Alignment.center,
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  final int count;
  const _UnreadBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFEF4444), Color(0xFFDC2626)],
        ),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFEF4444).withOpacity(0.4),
            blurRadius: 6, offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: const TextStyle(
            color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}
