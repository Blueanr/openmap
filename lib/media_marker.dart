part of 'personalization.dart';

class _MarkerPainter extends CustomPainter {
  const _MarkerPainter(this.car);
  final bool car;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48);
    final fill = Paint();
    if (!car) {
      final shape = Path()
        ..moveTo(24, 4)
        ..lineTo(42, 42)
        ..lineTo(24, 35)
        ..lineTo(6, 42)
        ..close();
      canvas.drawShadow(shape, const Color(0xff004233), 6, false);
      canvas.drawPath(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeJoin = StrokeJoin.round
          ..color = Colors.white,
      );
      canvas.drawPath(shape, fill..color = const Color(0xff087dff));
      canvas.drawPath(
        Path()
          ..moveTo(24, 4)
          ..lineTo(42, 42)
          ..lineTo(24, 35)
          ..close(),
        fill..color = const Color(0xff0053cf),
      );
      return;
    }
    void panel(
      double x,
      double y,
      double w,
      double h,
      double radius,
      int color,
    ) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, w, h),
          Radius.circular(radius),
        ),
        fill..color = Color(color),
      );
    }

    final body = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(11, 2, 26, 44),
          const Radius.circular(9),
        ),
      );
    canvas.drawShadow(body, const Color(0xff002f2b), 6, false);
    panel(7, 15, 34, 4, 2, 0xff0e4349);
    canvas.drawPath(body, fill..color = const Color(0xff143e48));
    panel(12.5, 3.5, 23, 41, 8, 0xfff6fdff);
    panel(14, 10, 20, 28, 6, 0xff173f53);
    panel(16, 18, 16, 15, 4, 0xffe1eff4);
    panel(16, 19, 16, 12, 4, 0xffffffff);
    for (final x in [15.0, 28.0]) {
      panel(x, 6, 5, 2.5, 1, 0xffffc75b);
      panel(x, 40, 5, 2.5, 1, 0xfff35440);
    }
  }

  @override
  bool shouldRepaint(_MarkerPainter oldDelegate) => car != oldDelegate.car;
}

class _RoadPainter extends CustomPainter {
  const _RoadPainter(this.dark, this.angle);
  final bool dark;
  final double angle;

  @override
  void paint(Canvas canvas, Size size) {
    final half = size.center(Offset.zero);
    canvas.drawColor(Color(dark ? 0xff213836 : 0xffe3f1e9), BlendMode.src);
    canvas.save();
    canvas.translate(half.dx, half.dy);
    canvas.rotate(angle * math.pi / 180);
    final road = Paint()..color = Color(dark ? 0xff46625e : 0xffffffff);
    for (var i = -6; i <= 6; i++) {
      final p = i * 82.0;
      road.strokeWidth = i == 0 ? 29 : 10;
      canvas.drawLine(Offset(p, -600), Offset(p, 600), road);
      canvas.drawLine(Offset(-600, p), Offset(600, p), road);
    }
    canvas.drawLine(
      const Offset(0, 600),
      const Offset(0, -600),
      Paint()
        ..color = Color(dark ? 0xff54d2af : 0xff68d4b4)
        ..strokeWidth = 10,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RoadPainter oldDelegate) =>
      angle != oldDelegate.angle || dark != oldDelegate.dark;
}
