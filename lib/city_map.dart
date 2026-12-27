import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'city.dart';

/// Commands are retained across rebuilds, including a change in panel height.
/// A null focus means "fit the route", not the user's simulated position.
class CityMapController extends ChangeNotifier {
  Offset? _focus = kHome;
  double? _zoom;
  _Camera? _last;

  void center(Offset point) => _move(point, null);
  void overview() => _move(null, null);

  void zoom(double factor) {
    final camera = _last;
    if (camera == null || !factor.isFinite || factor <= 0) return;
    _move(camera.focus, camera.scale * factor);
  }

  void _move(Offset? point, double? zoom) {
    _focus = point == null ? null : _constrain(point);
    _zoom = zoom;
    notifyListeners();
  }
}

Offset _constrain(Offset p) => Offset(
  p.dx.clamp(cityBounds.left, cityBounds.right),
  p.dy.clamp(cityBounds.top, cityBounds.bottom),
);

class _Camera {
  const _Camera(this.focus, this.anchor, this.scale);

  final Offset focus;
  final Offset anchor;
  final double scale;

  Offset project(Offset point) => anchor + (point - focus) * scale;
  Offset unproject(Offset pixel) => focus + (pixel - anchor) / scale;

  factory _Camera.frame(CityMap map, Size size) {
    final visible = map.insets.deflateRect(Offset.zero & size);
    final controller = map.controller;
    final anchor = visible.center;
    final zoom = controller._zoom;
    if (map.following) {
      return _Camera(
        map.position,
        anchor.translate(0, math.max(0, visible.height * .16)),
        (zoom ?? 1.06).clamp(.22, 3.2),
      );
    }
    if (controller._focus == null) {
      final points = map.routes.expand((route) => route);
      if (points.isNotEmpty) {
        var bounds = Rect.fromPoints(points.first, points.first);
        for (final point in points) {
          bounds = bounds.expandToInclude(Rect.fromPoints(point, point));
        }
        final scale = math.min(
          (visible.width - 88) / math.max(1, bounds.width),
          (visible.height - 96) / math.max(1, bounds.height),
        );
        return _Camera(bounds.center, anchor, scale.clamp(.06, 1.35));
      }
    }
    return _Camera(
      controller._focus ?? kHome,
      anchor,
      (zoom ?? (size.width / 600).clamp(.52, 1.1)).clamp(.22, 3.2),
    );
  }
}

class CityMap extends StatefulWidget {
  const CityMap({
    super.key,
    required this.controller,
    required this.routes,
    required this.selected,
    required this.destination,
    required this.origin,
    required this.position,
    required this.heading,
    required this.marker,
    required this.following,
    required this.insets,
    required this.onPlace,
    required this.onLongPress,
    required this.onPan,
    required this.onRoute,
  });

  final CityMapController controller;
  final List<List<Offset>> routes;
  final int selected;
  final Offset? destination;
  final Offset? origin;
  final Offset position;
  final double heading;
  final Widget marker;
  final bool following;
  final EdgeInsets insets;
  final ValueChanged<Place> onPlace;
  final ValueChanged<Offset> onLongPress;
  final VoidCallback onPan;
  final ValueChanged<int> onRoute;

  @override
  State<CityMap> createState() => _CityMapState();
}

class _CityMapState extends State<CityMap> {
  ui.Picture? _terrain;
  bool? _night;
  late Offset _pivot;
  late double _initialScale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final night = Theme.of(context).brightness == Brightness.dark;
    if (_night == night) return;
    _night = night;
    _terrain?.dispose();
    _terrain = _Terrain(night).record();
  }

  @override
  void dispose() {
    _terrain?.dispose();
    super.dispose();
  }

  void _selectRoute(Offset pixel, _Camera camera) {
    var limit = 16 / camera.scale;
    int? closest;
    final point = camera.unproject(pixel);
    for (final (index, route) in widget.routes.indexed) {
      for (var i = 1; i < route.length; i++) {
        final distance = _lineDistance(point, route[i - 1], route[i]);
        if (distance < limit) {
          limit = distance;
          closest = index;
        }
      }
    }
    if (closest != null) widget.onRoute(closest);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ListenableBuilder(
      listenable: widget.controller,
      builder: (context, child) {
        final size = constraints.biggest;
        final camera = _Camera.frame(widget, size);
        widget.controller._last = camera;
        final labels = _Labels(widget, camera, size, _night!);
        final position = camera.project(widget.position);
        return Listener(
          onPointerSignal: (signal) {
            if (signal is PointerScrollEvent) {
              final factor = math.exp(-signal.scrollDelta.dy / 500);
              widget.controller.zoom(factor);
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (details) {
              _initialScale = camera.scale;
              _pivot = camera.unproject(details.localFocalPoint);
              widget.onPan();
            },
            onScaleUpdate: (details) {
              final scale = (_initialScale * details.scale).clamp(.22, 3.2);
              final anchor = widget.insets
                  .deflateRect(Offset.zero & size)
                  .center;
              final focus = _pivot - (details.localFocalPoint - anchor) / scale;
              widget.controller._move(focus, scale);
            },
            onLongPressStart: (details) {
              final point = camera.unproject(details.localPosition);
              if (point == _constrain(point)) widget.onLongPress(point);
            },
            onTapUp: (details) => _selectRoute(details.localPosition, camera),
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: _MapPainter(widget, camera, _terrain!, _night!),
                  ),
                  ...labels.widgets(),
                  if (widget.origin case final start?
                      when start != widget.position)
                    _pin(camera.project(start), start: true),
                  if (widget.destination case final end?)
                    _pin(camera.project(end)),
                  Positioned(
                    left: position.dx,
                    top: position.dy,
                    child: FractionalTranslation(
                      translation: const Offset(-.5, -.5),
                      child: IgnorePointer(child: widget.marker),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _pin(Offset p, {bool start = false}) => Positioned(
    left: p.dx - 23,
    top: p.dy - 42,
    child: IgnorePointer(
      child: Icon(
        Icons.location_on_rounded,
        size: 46,
        semanticLabel: start ? '起点' : '目的地',
        color: start ? const Color(0xff00795f) : const Color(0xffe14b47),
        shadows: const [
          Shadow(color: Color(0x66352c25), offset: Offset(0, 3), blurRadius: 7),
          ..._halo,
        ],
      ),
    ),
  );
}

double _lineDistance(Offset p, Offset a, Offset b) {
  final line = b - a;
  if (line.distanceSquared == 0) return (p - a).distance;
  final dot = (p.dx - a.dx) * line.dx + (p.dy - a.dy) * line.dy;
  return (p - a - line * (dot / line.distanceSquared).clamp(0, 1)).distance;
}

const _halo = [
  Shadow(color: Colors.white, offset: Offset(1, 0), blurRadius: 1),
  Shadow(color: Colors.white, offset: Offset(-1, 0), blurRadius: 1),
  Shadow(color: Colors.white, offset: Offset(0, 1), blurRadius: 1),
  Shadow(color: Colors.white, offset: Offset(0, -1), blurRadius: 1),
];

/// Labels stay at reading size and are placed in priority order. Never obscure
/// a direction arrow, a pin, the route or another name at low zoom.
class _Labels {
  _Labels(this.map, this.camera, Size size, this.night)
    : view = (Offset.zero & size).deflate(3) {
    // Keep the map visible under floating panels, but do not place street or
    // POI labels where only fragments would peek out from their edges.
    final navigating = map.origin == null && map.routes.isNotEmpty;
    final top = map.insets.top;
    final bottom = size.height - map.insets.bottom;
    occupied.addAll([
      Rect.fromLTWH(0, 0, size.width, math.max(0, top - 44)),
      if (navigating)
        Rect.fromLTWH(0, 0, 226, top + (size.width < 350 ? 80 : 36))
      else
        Rect.fromLTWH(0, 0, 160, top + 8),
      Rect.fromLTRB(0, bottom - 3, size.width, size.height),
      if (!navigating && map.insets.bottom < 260)
        Rect.fromLTRB(
          size.width - 72,
          bottom - (map.routes.isEmpty ? 155 : 62),
          size.width,
          bottom,
        ),
    ]);
    for (final location in [
      map.position,
      map.origin,
      map.destination,
    ].nonNulls) {
      occupied.add(
        Rect.fromCircle(center: camera.project(location), radius: 30),
      );
    }
    for (final route in map.routes) {
      for (var i = 1; i < route.length; i++) {
        occupied.add(
          Rect.fromPoints(
            camera.project(route[i - 1]),
            camera.project(route[i]),
          ).inflate(5),
        );
      }
    }
  }

  final CityMap map;
  final _Camera camera;
  final bool night;
  final Rect view;
  final occupied = <Rect>[];

  bool reserve(Rect box) {
    if (!view.contains(box.topLeft) || !view.contains(box.bottomRight)) {
      return false;
    }
    if (occupied.any(box.overlaps)) return false;
    occupied.add(box.inflate(5));
    return true;
  }

  List<Shadow> get halo =>
      night ? const [Shadow(color: Color(0xff182233), blurRadius: 3)] : _halo;

  Iterable<Widget> widgets() sync* {
    for (final place in places) {
      final p = camera.project(place.point);
      final width = place.name.length * 13.0 + 30;
      final left = Rect.fromLTWH(p.dx - width + 11, p.dy - 11, width, 22);
      final right = Rect.fromLTWH(p.dx - 11, p.dy - 11, width, 22);
      final preferLeft = p.dx > view.right * .73;
      final boxes = preferLeft ? [left, right] : [right, left];
      final box = boxes.where(reserve).firstOrNull;
      if (box == null) continue;
      final color = Color.lerp(
        place.color,
        night ? Colors.white : Colors.black,
        night ? .56 : .23,
      );
      yield Positioned(
        left: box.left,
        top: p.dy - 24,
        width: width,
        height: 48,
        child: Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => map.onPlace(place),
            child: Row(
              textDirection: box == left
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              spacing: 4,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: place.color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.5),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x26223443),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                  child: SizedBox.square(
                    dimension: 22,
                    child: Icon(place.icon, size: 14, color: Colors.white),
                  ),
                ),
                Flexible(
                  child: Text(
                    place.name,
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: 13,
                      color: color,
                      fontWeight: FontWeight.w600,
                      shadows: halo,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (camera.scale < .4) return;
    for (final vertical in [false, true]) {
      final names = vertical ? northSouth : eastWest;
      for (final (i, name) in names.indexed) {
        final road = (i + 1) * 100.0;
        if (camera.scale < .78 && !_major(road, vertical)) continue;
        final step = camera.scale < .78 ? 300.0 : 200.0;
        final start = (i.isEven ? .5 : 1) * step;
        for (
          var at = start;
          at < (vertical ? cityBounds.height : cityBounds.width);
          at += step
        ) {
          final p = camera.project(
            vertical ? Offset(road, at) : Offset(at, road),
          );
          final box = Rect.fromCenter(
            center: p,
            width: vertical ? 15 : 56,
            height: vertical ? 56 : 15,
          );
          if (!reserve(box)) continue;
          yield Positioned.fromRect(
            rect: box,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Center(
                  child: Text(
                    vertical ? name.split('').join('\n') : name,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      height: 1.18,
                      fontSize: 11,
                      letterSpacing: vertical ? 0 : 1.4,
                      color: night
                          ? const Color(0xffd2dce5)
                          : const Color(0xff616a73),
                      shadows: halo,
                    ),
                  ),
                ),
              ),
            ),
          );
        }
      }
    }
  }
}

bool _major(double road, bool vertical) => vertical
    ? const [300, 500, 800, 1100].contains(road)
    : const [200, 600, 900, 1200, 1400].contains(road);

Paint _pen(Color color, double width) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..strokeWidth = width
  ..color = color;

class _MapPainter extends CustomPainter {
  const _MapPainter(this.map, this.camera, this.terrain, this.night);

  final CityMap map;
  final _Camera camera;
  final ui.Picture terrain;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final zero = camera.project(Offset.zero);
    canvas.translate(zero.dx, zero.dy);
    canvas.scale(camera.scale);
    canvas.drawPicture(terrain);
    canvas.restore();

    final paths = [
      for (final route in map.routes)
        Path()..addPolygon(route.map(camera.project).toList(), false),
    ];
    for (final (index, path) in paths.indexed) {
      if (index == map.selected) continue;
      canvas.drawPath(path, _pen(night ? Colors.black38 : Colors.white, 9));
      canvas.drawPath(path, _pen(const Color(0xff869bbd), 5));
    }
    if (map.selected < 0 || map.selected >= paths.length) return;
    var path = paths[map.selected];
    final color = night ? const Color(0xff43bfff) : const Color(0xff127bff);
    canvas.drawPath(path, _pen(night ? Colors.black45 : Colors.white, 13));
    // In guidance the position replaces the preview's fixed origin. Retain
    // the travelled section as a muted line, without old direction arrows.
    if (map.origin == null) {
      final points = map.routes[map.selected];
      for (var i = 1; i < points.length; i++) {
        if (_lineDistance(map.position, points[i - 1], points[i]) > .001) {
          continue;
        }
        canvas.drawPath(
          path,
          _pen(night ? const Color(0xff637284) : const Color(0xffa4afbd), 8),
        );
        path = Path()
          ..addPolygon([
            camera.project(map.position),
            ...points.skip(i).map(camera.project),
          ], false);
        break;
      }
    }
    canvas.drawPath(path, _pen(const Color(0xff0555c8), 10));
    canvas.drawPath(path, _pen(color, 7));
    final arrow = Path()
      ..moveTo(-2, -2.5)
      ..lineTo(.6, 0)
      ..lineTo(-2, 2.5);
    final ink = _pen(Colors.white, 1.55);
    for (final metric in path.computeMetrics()) {
      for (var d = 32.0; d < metric.length - 16; d += 46) {
        final tangent = metric.getTangentForOffset(d);
        if (tangent == null) continue;
        canvas.save();
        canvas.translate(tangent.position.dx, tangent.position.dy);
        canvas.rotate(tangent.vector.direction);
        canvas.drawPath(arrow, ink);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.terrain != terrain ||
      old.camera.focus != camera.focus ||
      old.camera.anchor != camera.anchor ||
      old.camera.scale != camera.scale ||
      old.map.position != map.position ||
      old.map.origin != map.origin ||
      old.map.routes != map.routes ||
      old.map.selected != map.selected;
}

/// The same recorded geometry serves every zoom level. Only the labels and
/// route strokes are drawn in screen coordinates. No online tiles or assets.
class _Terrain {
  _Terrain(this.night);

  final bool night;
  final random = math.Random(719);
  late final Canvas canvas;
  late final road = shade(0xfffffefa, 0xff414d5b);
  late final grass = shade(0xffbee6c4, 0xff254a40);
  late final water = shade(0xff96d8ee, 0xff235572);
  late final bank = shade(0xffcfebcc, 0xff305648);

  Color shade(int light, int dark) => Color(night ? dark : light);

  ui.Picture record() {
    final recorder = ui.PictureRecorder();
    canvas = Canvas(recorder);
    canvas.drawPaint(Paint()..color = shade(0xffe8f0dc, 0xff263b38));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        cityBounds.inflate(180),
        const Radius.circular(185),
      ),
      Paint()..color = shade(0xffeeede9, 0xff26313f),
    );
    for (var column = -1; column <= 12; column++) {
      for (var row = -1; row <= 16; row++) {
        canvas.save();
        canvas.translate(column * 100, row * 100);
        if (_parks.contains((column, row))) {
          _park();
        } else {
          _buildings();
        }
        canvas.restore();
      }
    }
    _avenues();
    _waterways();
    _grid();
    return recorder.endRecording();
  }

  static const _parks = {
    (0, 1),
    (0, 2),
    (1, 3),
    (2, 8),
    (1, 10),
    (2, 10),
    (3, 6),
    (4, 6),
    (3, 7),
    (4, 10),
    (5, 10),
    (5, 11),
    (6, 9),
    (7, 9),
    (7, 5),
    (7, 6),
    (8, 4),
    (9, 5),
    (8, 6),
    (8, 7),
    (10, 8),
    (6, 13),
    (7, 13),
    (8, 13),
    (5, 14),
    (6, 14),
    (7, 14),
    (10, 14),
    (1, 14),
    (3, 2),
    (6, 1),
    (7, 2),
    (10, 1),
  };

  void _buildings() {
    final numRows = 2 + random.nextInt(2);
    final height = 78 / numRows;
    final paint = Paint();
    final colors = [
      shade(0xffe1e3e3, 0xff303c4c),
      shade(0xffe5e5e1, 0xff2c3847),
      shade(0xffdfe3e5, 0xff2e3a47),
      shade(0xffe9e4de, 0xff333945),
    ];
    if (random.nextBool()) {
      canvas.translate(100, 0);
      canvas.rotate(math.pi / 2);
    }
    for (var row = 0; row < numRows; row++) {
      var x = 11.0;
      final top = 11 + row * height;
      if (row == 1) {
        canvas.drawLine(
          Offset(0, top - 2),
          Offset(100, top - 2),
          _pen(road, 3),
        );
      }
      while (x < 85) {
        var width = 13.0 + random.nextInt(28);
        if (x + width > 72) width = 89 - x;
        final block = Rect.fromLTWH(x, top, width - 3, height - 5);
        paint.color = colors[random.nextInt(colors.length)];
        canvas.drawRRect(
          RRect.fromRectAndRadius(block, const Radius.circular(2.5)),
          paint,
        );
        if (width > 33 && random.nextBool()) {
          canvas.drawRect(
            block.deflate(8),
            Paint()..color = shade(0xfff2f1ec, 0xff26313f),
          );
        }
        x += width;
      }
    }
  }

  void _park() {
    final paint = Paint()..color = grass;
    canvas.drawRRect(
      RRect.fromLTRBR(6, 6, 94, 94, const Radius.circular(9)),
      paint,
    );
    for (var i = 0; i < 14; i++) {
      paint.color = i.isEven
          ? shade(0xffa9dbb4, 0xff2c5549)
          : shade(0xffb0e1b4, 0xff325946);
      canvas.drawCircle(
        Offset(16 + random.nextDouble() * 68, 16 + random.nextDouble() * 68),
        random.nextDouble() * 7 + 3,
        paint,
      );
    }
    canvas.translate(50, 50);
    canvas.rotate(math.pi / 2 * random.nextInt(4));
    canvas.translate(-50, -50);
    final trail = Path()
      ..moveTo(4, 46)
      ..cubicTo(43, 80, 68, 15, 96, 46)
      ..moveTo(42, 96)
      ..quadraticBezierTo(19, 64, 40, 51);
    canvas.drawPath(trail, _pen(shade(0xfff8f6de, 0xff477066), 3));
    if (random.nextInt(4) == 0) {
      paint.color = water;
      canvas.drawOval(const Rect.fromLTWH(42, 55, 36, 18), paint);
      canvas.drawCircle(const Offset(50, 69), 9, paint);
    }
  }

  void _avenues() {
    final path = Path()
      ..moveTo(-100, 980)
      ..cubicTo(160, 1200, 310, 1190, 470, 1020)
      ..cubicTo(660, 815, 820, 805, 1090, 720)
      ..quadraticBezierTo(1210, 680, 1300, 550)
      ..moveTo(10, -100)
      ..cubicTo(180, 140, 75, 385, 320, 540)
      ..cubicTo(490, 655, 620, 595, 710, 410)
      ..quadraticBezierTo(800, 220, 1100, 70)
      ..moveTo(-100, 290)
      ..quadraticBezierTo(360, 460, 360, 1020)
      ..cubicTo(360, 1220, 620, 1425, 880, 1490);
    canvas.drawPath(path, _pen(shade(0xffe4e3dc, 0xff202733), 17));
    canvas.drawPath(path, _pen(road, 13));
  }

  void _waterways() {
    final river = Path()
      ..moveTo(-400, 280)
      ..cubicTo(180, 180, 55, 790, 430, 792)
      ..cubicTo(630, 790, 552, 950, 815, 924)
      ..cubicTo(1120, 894, 951, 1230, 1600, 1150);
    final branch = Path()
      ..moveTo(872, 520)
      ..cubicTo(960, 684, 782, 725, 861, 924);
    final lake = Path()
      ..moveTo(872, 636)
      ..cubicTo(738, 591, 884, 525, 787, 437)
      ..cubicTo(747, 394, 899, 265, 939, 401)
      ..cubicTo(981, 496, 1077, 484, 1002, 574)
      ..quadraticBezierTo(955, 628, 872, 636)
      ..close();
    canvas.drawPath(river, _pen(bank, 88));
    canvas.drawPath(branch, _pen(bank, 48));
    canvas.drawPath(lake, _pen(grass, 54));
    final walk = _pen(shade(0xfffaf6da, 0xff58746f), 2.5);
    for (final metric in river.computeMetrics()) {
      final edge = Path();
      for (var d = 0.0; d < metric.length; d += 6) {
        final t = metric.getTangentForOffset(d)!;
        final p = t.position + Offset(-t.vector.dy, t.vector.dx) * 35;
        if (d == 0) {
          edge.moveTo(p.dx, p.dy);
        } else {
          edge.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(edge, walk);
    }
    canvas.drawPath(river, _pen(water, 57));
    canvas.drawPath(branch, _pen(water, 25));
    canvas.drawPath(lake, Paint()..color = water);
    canvas.drawOval(
      const Rect.fromLTWH(842, 463, 44, 24),
      Paint()..color = grass,
    );
  }

  void _grid() {
    final main = Path();
    final local = Path();
    for (final vertical in [false, true]) {
      final length = vertical ? cityBounds.height : cityBounds.width;
      final span = vertical ? cityBounds.width : cityBounds.height;
      for (var road = 0.0; road <= span; road += 100) {
        final path = _major(road, vertical) ? main : local;
        if (vertical) {
          path.moveTo(road, -100);
          path.lineTo(road, length + 100);
        } else {
          path.moveTo(-100, road);
          path.lineTo(length + 100, road);
        }
      }
    }
    final edge = shade(0x33a8adaf, 0x80101925);
    canvas.drawPath(local, _pen(edge, 12));
    canvas.drawPath(main, _pen(edge, 21));
    canvas.drawPath(local, _pen(road, 10));
    canvas.drawPath(main, _pen(road, 19));
    canvas.drawPath(main, _pen(shade(0xffffda89, 0xff857157), 12));
    canvas.drawPath(main, _pen(shade(0xfffff0c3, 0xffb39b70), 1.6));
  }
}
