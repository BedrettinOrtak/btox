import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';

/// qTox tarzı avatar widget.
/// – `imagePath` (diskteki PNG) veya `imageAsset` varsa onu gösterir.
/// – Yoksa: isimden üretilen renk + baş harf, isim boşsa kişi silüeti.
/// – [statusColor] != null ise sağ altında durum noktası gösterilir.
class ToxAvatar extends StatelessWidget {
  final String name;
  final double size;
  final Color? statusColor;
  final String? imageAsset;
  final String? imagePath; // Diskteki PNG dosyası (avatar)
  final VoidCallback? onTap;

  const ToxAvatar({
    super.key,
    required this.name,
    this.size = 44,
    this.statusColor,
    this.imageAsset,
    this.imagePath,
    this.onTap,
  });

  /// İsimden deterministik arka plan rengi üret (qTox identicon benzeri).
  static Color _bgColor(String name) {
    if (name.isEmpty) return const Color(0xFF607D8B);
    int hash = 0;
    for (final c in name.codeUnits) {
      hash = (hash << 5) - hash + c;
      hash &= 0x7fffffff;
    }
    // Doygun, okunabilir renkler (HSL paleti)
    final hue = (hash % 360).toDouble();
    return HSLColor.fromAHSL(1.0, hue, 0.55, 0.42).toColor();
  }

  @override
  Widget build(BuildContext context) {
    final bg = _bgColor(name);
    final dotSize = size * 0.30;
    final dotOffset = size * 0.05;

    Widget avatar;
    if (imagePath != null && imagePath!.isNotEmpty && File(imagePath!).existsSync()) {
      avatar = ClipOval(
        child: Image.file(
          File(imagePath!),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          // İçerik diskte değişebilir; her build'de yeniden oku.
          key: ValueKey(File(imagePath!).lastModifiedSync()),
        ),
      );
    } else if (imageAsset != null) {
      avatar = ClipOval(
        child: Image.asset(imageAsset!, width: size, height: size, fit: BoxFit.cover),
      );
    } else if (name.isNotEmpty) {
      avatar = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [bg.withOpacity(0.85), bg],
            radius: 0.9,
          ),
        ),
        child: Center(
          child: Text(
            name[0].toUpperCase(),
            style: TextStyle(
              color: Colors.white,
              fontSize: size * 0.44,
              fontWeight: FontWeight.w700,
              height: 1.0,
            ),
          ),
        ),
      );
    } else {
      // Fotoğraf ve isim yok → kişi silüeti (qTox default)
      avatar = Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          color: Color(0xFF607D8B),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.person, color: Colors.white, size: size * 0.62),
      );
    }

    Widget result;
    if (statusColor != null) {
      result = Stack(
        clipBehavior: Clip.none,
        children: [
          avatar,
          Positioned(
            right: dotOffset,
            bottom: dotOffset,
            child: Container(
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  width: 1.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: statusColor!.withOpacity(0.5),
                    blurRadius: 4,
                    spreadRadius: 1,
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      result = avatar;
    }

    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: result);
    }
    return result;
  }
}

/// Arkadaşın bağlantı/durum string'inden renk döndürür (qTox paleti).
Color toxStatusColor(String status) {
  switch (status.toLowerCase()) {
    case 'online':
      return const Color(0xFF2AAF29); // qTox yeşili
    case 'away':
      return const Color(0xFFE6B800); // sarı-turuncu
    case 'busy':
      return const Color(0xFFCC2222); // kırmızı
    default:
      return const Color(0xFF888888); // gri = offline
  }
}

/// qTox uyumlu (connected, userStatus) çiftinden durum noktası rengi.
/// userStatus: 0=NONE, 1=AWAY, 2=BUSY (toxcore).
Color toxUserStatusColor({required bool connected, required int userStatus}) {
  if (!connected) return const Color(0xFF888888);
  switch (userStatus) {
    case 1:
      return const Color(0xFFE6B800); // away
    case 2:
      return const Color(0xFFCC2222); // busy
    default:
      return const Color(0xFF2AAF29); // online
  }
}

/// userStatus → kullanıcıya gösterilecek metin.
String toxUserStatusLabel(int userStatus) {
  switch (userStatus) {
    case 1:
      return 'Uzakta';
    case 2:
      return 'Meşgul';
    default:
      return 'Çevrimiçi';
  }
}

/// Identicon tarzı arka plan deseni (daha gelişmiş varsayılan avatar için).
class IdentIconPainter extends CustomPainter {
  final String seed;
  const IdentIconPainter(this.seed);

  @override
  void paint(Canvas canvas, Size size) {
    final rand = math.Random(seed.hashCode);
    final color = ToxAvatar._bgColor(seed);
    final cellSize = size.width / 5;
    for (int row = 0; row < 5; row++) {
      for (int col = 0; col < 3; col++) {
        if (rand.nextBool()) {
          final paint = Paint()
            ..color = color.withOpacity(0.85)
            ..style = PaintingStyle.fill;
          // Simetrik (sol = sağ)
          final rect1 = Rect.fromLTWH(col * cellSize, row * cellSize, cellSize, cellSize);
          final rect2 = Rect.fromLTWH((4 - col) * cellSize, row * cellSize, cellSize, cellSize);
          canvas.drawRect(rect1, paint);
          canvas.drawRect(rect2, paint);
          if (col == 2) {
            canvas.drawRect(Rect.fromLTWH(2 * cellSize, row * cellSize, cellSize, cellSize), paint);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(IdentIconPainter old) => old.seed != seed;
}

