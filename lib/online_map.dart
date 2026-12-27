import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'personalization.dart';
import 'web_service.dart';

/// A single, complete, north-up image from the provider's Static Map API.
/// Keep the frame out of ImageCache. Never tile, crop or persist it.
class OnlineMap extends StatefulWidget {
  const OnlineMap({
    super.key,
    required this.profile,
    required this.center,
    this.marker,
    this.position,
    this.bearing = 0,
    this.path = const [],
    this.media,
    this.initialZoom = 15,
    this.controlsTop = 10,
    this.follow = true,
    this.onPick,
    this.onPan,
    this.service,
  });

  final Profile profile;
  final WebPlace center;
  final WebPlace? marker, position;
  final double bearing;
  final List<List<num>> path;
  final MediaPrefs? media;
  final int initialZoom;
  final double controlsTop;
  final bool follow;
  final ValueChanged<WebPlace>? onPick;
  final VoidCallback? onPan;
  final WebService? service;

  @override
  OnlineMapState createState() => OnlineMapState();
}

const _minZoom = 4, _maxZoom = 17;
const _radians = math.pi / 180;

bool _same(WebPlace? a, WebPlace? b) =>
    a?.source == b?.source && a?.lng == b?.lng && a?.lat == b?.lat;

// Local screen projection only. Input is already in the provider's CRS.
// AMap uses Web Mercator. Baidu's 18th level has 1 projected m/px.
// Approximate local BD-09 deltas with an ellipsoidal Mercator. The official
// API draws the actual route and destination. No GPS conversion happens here.
// https://lbsyun.baidu.com/docs/jsapi/jsapi4/guide/concept/zoom
// https://lbs.amap.com/api/javascript-api-v2/guide/abc/components
class _Frame {
  _Frame(this.center, this.zoom, this.size);

  final WebPlace center;
  final int zoom;
  final Size size;
  bool get baidu => center.source == Provider.baidu;
  double get eccentricity => baidu ? .0818191908 : 0;
  double get limit => baidu ? 74 : 85;
  double get radius =>
      baidu ? 6378137.0 / (1 << (18 - zoom)) : (256 << zoom) / (2 * math.pi);

  double _correction(double phi) {
    final e = eccentricity;
    final s = e * math.sin(phi);
    return e / 2 * math.log((1 - s) / (1 + s));
  }

  double _north(double lat) {
    final phi = lat.clamp(-limit, limit) * _radians;
    return math.log(math.tan(math.pi / 4 + phi / 2)) + _correction(phi);
  }

  Offset delta(WebPlace p) => Offset(
    (p.lng - center.lng) * _radians * radius,
    (_north(center.lat) - _north(p.lat)) * radius,
  );

  WebPlace point(Offset delta) {
    final lng = center.lng + delta.dx / (radius * _radians);
    final north = _north(center.lat) - delta.dy / radius;
    double phi = 0;
    for (var i = 0; i < (baidu ? 6 : 1); i++) {
      phi = 2 * math.atan(math.exp(north - _correction(phi))) - math.pi / 2;
    }
    return WebPlace(
      center.source,
      '地图选点',
      '',
      lng.clamp(-180.0, 180.0),
      (phi / _radians).clamp(-limit, limit),
    );
  }
}

class OnlineMapState extends State<OnlineMap> with WidgetsBindingObserver {
  late WebService _service = widget.service ?? WebService(widget.profile);
  late WebPlace _center = widget.center;
  late int _zoom = widget.initialZoom.clamp(_minZoom, _maxZoom);
  Size _size = Size.zero;
  Size _issuedSize = Size.zero;
  ui.Image? _image;
  _Frame? _shown;
  String? _error;
  int _generation = 0;
  bool _busy = false, _paused = false, _moved = false;
  Timer? _cooldown, _resize;
  Offset? _start;
  Offset _pan = Offset.zero;
  double _scale = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(OnlineMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        widget.service != oldWidget.service ||
        widget.profile.source != oldWidget.profile.source ||
        widget.profile.apiKey != oldWidget.profile.apiKey ||
        widget.profile.enabled.contains('map') !=
            oldWidget.profile.enabled.contains('map');
    if (changed) {
      _stop();
      _busy = false;
      _service = widget.service ?? WebService(widget.profile);
    }
    final reset =
        changed ||
        oldWidget.path != widget.path ||
        widget.initialZoom != oldWidget.initialZoom;
    if (reset || !_same(oldWidget.marker, widget.marker)) {
      if (reset) {
        _clear();
        _center = widget.center;
        _zoom = widget.initialZoom.clamp(_minZoom, _maxZoom);
      }
      // A point selection may cause the bottom sheet to resize this view.
      // Request once after layout, preserving the user's pan and zoom.
      _stop();
      _moved = false;
      final stamp = _generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (stamp == _generation) _load();
      });
    } else if (!widget.follow ||
        (oldWidget.position != null && widget.position == null)) {
      // Losing a GPS fix must not pan back to the initial search location.
      _moved = false;
    } else if (!oldWidget.follow && widget.position != null) {
      if (!_same(_center, widget.center)) recenter(widget.center);
    } else if (!_same(widget.center, oldWidget.center)) {
      _moved = true;
      _track();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_paused) return;
      _paused = false;
      if (_error != null) return;
      if (_shown == null || _busy) {
        _load();
      } else {
        _track();
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _paused = true;
      _stop();
    }
  }

  void _stop() {
    _generation++;
    if (_busy) _service.cancel();
    _cooldown?.cancel();
    _resize?.cancel();
  }

  void _clear() {
    _image?.dispose();
    _image = null;
    _shown = null;
    _resetGesture();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _clear();
    super.dispose();
  }

  /// Explicit user action. Position updates from the parent use [_track].
  void recenter(WebPlace center, {int? zoom}) {
    if (center.source != widget.profile.source) return;
    _moved = false;
    _resetGesture();
    _center = center;
    _zoom = (zoom ?? _zoom).clamp(_minZoom, _maxZoom);
    _load();
  }

  /// Find the largest integer zoom with space around all vertices.
  void fitPath(List<List<num>> path) {
    if (_size.isEmpty || path.isEmpty) return;
    final frame = _Frame(_center, _maxZoom, _size);
    Rect? bounds;
    for (final point in path) {
      if (point.length != 2 || !point.every((v) => v.isFinite)) return;
      final p = frame.delta(
        WebPlace(
          _center.source,
          '',
          '',
          point.first.toDouble(),
          point.last.toDouble(),
        ),
      );
      final rect = Rect.fromPoints(p, p);
      bounds = bounds?.expandToInclude(rect) ?? rect;
    }
    if (bounds == null) return;
    var zoom = _maxZoom;
    // Account for the floating search bar when computing overview margins.
    final inset = widget.controlsTop.clamp(0.0, _size.height * .3);
    var factor = math.max(
      bounds.width / _size.width,
      bounds.height / (_size.height - 2 * inset),
    );
    while (factor > .75 && zoom > _minZoom) {
      zoom--;
      factor /= 2;
    }
    recenter(frame.point(bounds.center), zoom: zoom);
  }

  // Move the local marker every fix, but spend quota on a new image only
  // when the center has moved appreciably and the cooldown has elapsed.
  void _track() {
    if (!mounted ||
        !_moved ||
        !widget.follow ||
        _paused ||
        _busy ||
        _start != null ||
        _error != null ||
        _size.isEmpty ||
        (_cooldown?.isActive ?? false) ||
        widget.center.source != _center.source) {
      return;
    }
    final movement = _Frame(_center, _zoom, _size).delta(widget.center);
    if (movement.distance < math.max(10.0, _size.shortestSide * .1)) return;
    recenter(widget.center);
  }

  Future<void> _load() async {
    if (!mounted || _paused || _size.isEmpty) return;
    _stop();
    final stamp = _generation;
    final frame = _Frame(_center, _zoom, _size);
    _issuedSize = _size;
    setState(() {
      _busy = true;
      _error = null;
    });
    _cooldown = Timer(const Duration(seconds: 6), () {
      _track();
      _refreshSize();
    });
    try {
      if (!widget.profile.enabled.contains('map')) {
        throw const ServiceError('permission');
      }
      if (_service.source != widget.profile.source ||
          _service.config.apiKey != widget.profile.apiKey ||
          _center.source != _service.source ||
          (widget.marker != null && widget.marker!.source != _service.source)) {
        throw const ServiceError('mismatch');
      }
      final bytes = await _service.frame(
        frame.center,
        zoom: frame.zoom,
        width: frame.size.width.toInt(),
        height: frame.size.height.toInt(),
        path: widget.path,
        marker: widget.marker,
      );
      if (stamp != _generation) return;
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: frame.size.width.toInt(),
        allowUpscaling: false,
      );
      late final ui.Image image;
      try {
        image = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      if (stamp != _generation) {
        image.dispose();
        return;
      }
      setState(() {
        _clear();
        _image = image;
        _shown = frame;
        _busy = false;
      });
      _refreshSize();
    } catch (error) {
      if (stamp != _generation) return;
      setState(() {
        _clear();
        _error = error is ServiceError ? error.toString() : '无法显示地图';
        _busy = false;
      });
    }
  }

  void _resizeTo(Size view) {
    if (view.isEmpty) return;
    final scale = math.min(
      1024 / view.longestSide,
      math.max(1.0, 128 / view.shortestSide),
    );
    final size = Size(
      (view.width * scale).roundToDouble().clamp(128.0, 1024.0),
      (view.height * scale).roundToDouble().clamp(128.0, 1024.0),
    );
    if (_size == size) return;
    final first = _size.isEmpty;
    _size = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _size != size) return;
      _resize?.cancel();
      if (_issuedSize == size) return;
      // A parent may already have fitted the route in a post-frame callback.
      if (first && !_busy && _error == null) {
        _load();
      } else if (!first && _error == null) {
        _resize = Timer(const Duration(milliseconds: 180), _refreshSize);
      }
    });
  }

  void _refreshSize() {
    if (!mounted ||
        _busy ||
        _paused ||
        _error != null ||
        _start != null ||
        (_resize?.isActive ?? false) ||
        _issuedSize == _size) {
      return;
    }
    // Changing guidance text may wrap a line and resize the map. Avoid
    // turning a series of position updates into billable extra frames.
    if (widget.media != null || widget.position != null) {
      if (_cooldown?.isActive ?? false) return;
      if (_issuedSize.width == _size.width &&
          (_issuedSize.height - _size.height).abs() < 32) {
        return;
      }
    }
    _load();
  }

  void _resetGesture() {
    _start = null;
    _pan = Offset.zero;
    _scale = 1;
  }

  int get _previewZoom =>
      (_zoom + (math.log(_scale) / math.ln2).round()).clamp(_minZoom, _maxZoom);

  void _finishGesture(double px) {
    if (_start == null || _shown == null) return;
    final delta = _pan;
    final zoom = _previewZoom;
    setState(_resetGesture);
    final drag = delta.distance > 5;
    if (!drag && zoom == _zoom) return;
    if (drag) widget.onPan?.call();
    recenter(drag ? _shown!.point(-delta / px) : _center, zoom: zoom);
  }

  Widget _position(_Frame frame, Rect rect, double px) {
    final p = widget.position;
    if (p == null || p.source != frame.center.source) {
      return const SizedBox.shrink();
    }
    final offset = rect.center + frame.delta(p) * px;
    // Never pin an off-screen fix to the edge or cover the attribution row.
    final margin = widget.media == null ? 12.0 : 36.0;
    if (!rect.deflate(margin).contains(offset) ||
        offset.dy > rect.bottom - 32 - margin) {
      return const SizedBox.shrink();
    }
    return Positioned(
      left: offset.dx,
      top: offset.dy,
      child: FractionalTranslation(
        translation: const Offset(-.5, -.5),
        child:
            widget.media?.marker(widget.bearing) ??
            Semantics(
              label: '我的位置',
              child: Container(
                width: 19,
                height: 19,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xff087dff),
                  border: Border.all(width: 3, color: Colors.white),
                  boxShadow: const [
                    BoxShadow(color: Color(0x55004eae), blurRadius: 7),
                  ],
                ),
              ),
            ),
      ),
    );
  }

  Widget _scene(Size size, _Frame frame, ui.Image image) {
    final fitted = applyBoxFit(BoxFit.contain, frame.size, size).destination;
    final px = fitted.width / frame.size.width;
    final bounds = Alignment.center.inscribe(fitted, Offset.zero & size);
    // During a gesture, pull the whole image back just enough to preserve
    // all four edges. A single new frame is requested on release.
    final shrink = math.min(
      _scale,
      math.min(
        size.width / (size.width + 2 * _pan.dx.abs()),
        size.height / (size.height + 2 * _pan.dy.abs()),
      ),
    );
    final rect = Rect.fromCenter(
      center: bounds.center + _pan * shrink,
      width: fitted.width * shrink,
      height: fitted.height * shrink,
    );
    return Semantics(
      label: '${widget.profile.source.label} · 地图 $_zoom 级',
      container: true,
      explicitChildNodes: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onLongPressStart: widget.onPick == null || _busy
            ? null
            : (d) {
                if (bounds.contains(d.localPosition)) {
                  widget.onPick!(
                    frame.point((d.localPosition - bounds.center) / px),
                  );
                }
              },
        onScaleStart: _busy ? null : (d) => _start = d.localFocalPoint,
        onScaleUpdate: _busy
            ? null
            : (d) {
                if (_start == null) return;
                setState(() {
                  _pan = d.localFocalPoint - _start!;
                  _scale = d.scale.clamp(.25, 4.0);
                });
              },
        onScaleEnd: _busy ? null : (_) => _finishGesture(px),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: rect,
              child: RawImage(image: image, fit: BoxFit.contain),
            ),
            _position(frame, rect, px * shrink),
            if (_start != null)
              const Center(
                child: Icon(
                  Icons.gps_fixed,
                  size: 24,
                  color: Color(0xff145658),
                  shadows: [Shadow(color: Colors.white, blurRadius: 5)],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _controls(Size size, double top) {
    final compact = size.height - top < 150;
    return Positioned(
      right: 10,
      top: top,
      child: Material(
        elevation: 2,
        borderRadius: BorderRadius.circular(16),
        child: Flex(
          direction: compact ? Axis.horizontal : Axis.vertical,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final step in [1, -1])
              IconButton(
                tooltip: step > 0 ? '放大' : '缩小',
                icon: Icon(step > 0 ? Icons.add : Icons.remove),
                onPressed: _zoom + step < _minZoom || _zoom + step > _maxZoom
                    ? null
                    : () => recenter(_center, zoom: _zoom + step),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMap(BuildContext context, BoxConstraints constraints) {
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : 360.0;
    final height = constraints.hasBoundedHeight
        ? constraints.maxHeight
        : width * .7;
    final size = Size(width, height);
    final top = widget.controlsTop
        .clamp(0.0, math.max(0.0, height - 98))
        .toDouble();
    _resizeTo(size);
    final colors = Theme.of(context).colorScheme;
    return SizedBox.fromSize(
      size: size,
      child: ColoredBox(
        color: colors.surfaceContainerLow,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_shown != null) ...[
              _scene(size, _shown!, _image!),
              if (width >= 108 && height >= 86) _controls(size, top),
            ],
            if (_start != null)
              Positioned(
                top: top,
                left: 12,
                child: Material(
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Text('$_previewZoom 级'),
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: EdgeInsets.only(top: top),
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        TextButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (_busy && _shown != null)
              const Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: LinearProgressIndicator(),
              )
            else if (_shown == null)
              const Center(
                child: CircularProgressIndicator(semanticsLabel: '正在加载地图'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildMap);
}
