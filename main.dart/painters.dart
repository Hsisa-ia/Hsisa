import 'dart:math';
import 'package:flutter/material.dart';

class GlobePainter extends CustomPainter {
  final double t;
  GlobePainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    final paint = Paint()
      ..color = const Color(0xFFA855F7).withOpacity(0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(c, r, paint);
    for (var i = 0; i < 6; i++) {
      final a = t + i * pi / 3;
      canvas.drawLine(
        Offset(c.dx + cos(a) * r, c.dy + sin(a) * r),
        Offset(c.dx - cos(a) * r, c.dy - sin(a) * r),
        paint,
      );
    }
    final dot = Paint()..color = Colors.purpleAccent;
    canvas.drawCircle(
      Offset(c.dx + cos(t * 2) * r * 0.7, c.dy + sin(t * 2) * r * 0.7),
      4,
      dot,
    );
  }
  @override
  bool shouldRepaint(covariant GlobePainter old) => old.t != t;
}

class WavePainter extends CustomPainter {
  final double t;
  WavePainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.green.withOpacity(0.6)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (var x = 0; x <= size.width; x++) {
      final y = size.height / 2 + sin(x / 20 + t * 3) * 12;
      if (x == 0) {
        path.moveTo(x.toDouble(), y);
      } else {
        path.lineTo(x.toDouble(), y);
      }
    }
    canvas.drawPath(path, p);
  }
  @override
  bool shouldRepaint(covariant WavePainter old) => old.t != t;
}
