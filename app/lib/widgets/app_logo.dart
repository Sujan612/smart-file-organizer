import 'package:flutter/material.dart';

import '../theme.dart';

/// The app logo, drawn in code (no image assets needed).
/// An index-card folder whose three colored tabs rise out of it.
/// [t] runs 0 -> 1 and drives the rise animation; 1 is the resting logo.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 96, this.t = 1});

  final double size;
  final double t;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Smart File Organizer logo',
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: LogoPainter(t)),
      ),
    );
  }
}

class LogoPainter extends CustomPainter {
  LogoPainter(this.t);

  final double t;

  static const _tabColors = [Palette.amber, Palette.coral, Palette.indigo];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100); // draw in a 100 x 100 space

    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, 100, 100), const Radius.circular(24)),
      Paint()..color = Palette.ink,
    );

    // Tabs first, so the folder front can cover their lower part.
    for (var i = 0; i < 3; i++) {
      final local = ((t - i * 0.16) / 0.5).clamp(0.0, 1.0);
      final rise = Curves.easeOutBack.transform(local);
      final dy = (1 - rise) * 18;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(22.0 + i * 20, 24 + dy, 16, 30),
          const Radius.circular(4),
        ),
        Paint()..color = _tabColors[i],
      );
    }

    final folder = RRect.fromRectAndRadius(
        const Rect.fromLTWH(14, 42, 72, 40), const Radius.circular(8));
    canvas.drawRRect(folder, Paint()..color = Palette.teal);
    // Light strip along the folder's top edge, clipped to the folder's shape.
    canvas.save();
    canvas.clipRRect(folder);
    canvas.drawRect(
      const Rect.fromLTWH(14, 42, 72, 6),
      Paint()..color = const Color(0x2EFFFFFF),
    );
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(LogoPainter oldDelegate) => oldDelegate.t != t;
}
