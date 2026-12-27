import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'design.dart';
import 'personalization.dart';
import 'vector_projection.dart';
import 'vector_style.dart';
import 'web_service.dart';

/// One native renderer for browsing, route previews and guidance. Marker
/// updates edit a local GeoJSON source without replacing the basemap.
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
    this.follow = true,
    this.onPick,
    this.onPan,
    this.controlsTop = 10,
    this.preview = false,
  });
  final Profile profile;
  final WebPlace center;
  final WebPlace? marker, position;
  final double bearing, controlsTop;
  final List<List<num>> path;
  final MediaPrefs? media;
  final int initialZoom;
  final bool follow, preview;
  final ValueChanged<WebPlace>? onPick;
  final VoidCallback? onPan;
  @override
  OnlineMapState createState() => OnlineMapState();
}

class OnlineMapState extends State<OnlineMap> with WidgetsBindingObserver {
  MapLibreMapController? _map;
  VectorProjection get _projection => VectorProjection(widget.profile.source);
  int _epoch = 0, _suspension = 0;
  bool _ready = false,
      _suspended = false,
      _dirty = false,
      _writing = false,
      _error = false;
  Brightness? _theme;
  List<List<num>>? _drawn, _overview;
  CameraUpdate? _pending;
  Timer? _timeout;

  bool _canRender(OnlineMap map) {
    final source = map.profile.source;
    return map.profile.enabled.contains('map') &&
        map.center.source == source &&
        (map.position == null || map.position!.source == source) &&
        (map.marker == null || map.marker!.source == source);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reset();
  }

  @override
  void dispose() {
    _epoch++;
    _timeout?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _reset() {
    final epoch = ++_epoch;
    _ready = false;
    _writing = false;
    _error = false;
    _drawn = null;
    _map = null;
    _timeout?.cancel();
    if (!_canRender(widget)) return;
    _timeout = Timer(const Duration(seconds: 18), () {
      if (mounted && epoch == _epoch && !_ready && !_suspended) {
        setState(() => _error = true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = Theme.of(context).brightness;
    if (_theme != null && current != _theme) _reset();
    _theme = current;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _suspended = true;
      _suspension++;
    } else if (state == AppLifecycleState.resumed && _suspended) {
      // Flutter postpones the guide rebuild while frames are suspended.
      // Wait for that rebuild so the first camera update uses the newest fix.
      final token = ++_suspension;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || token != _suspension) return;
        _suspended = false;
        if (!_ready) {
          setState(_reset);
        } else {
          _update();
          if (_pending case final request?) {
            _camera(request);
          } else if (widget.follow && widget.position != null) {
            recenter(widget.center);
          }
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  @override
  void didUpdateWidget(OnlineMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_canRender(oldWidget) != _canRender(widget) ||
        oldWidget.profile != widget.profile ||
        oldWidget.media != widget.media) {
      _pending = null;
      _overview = null;
      _reset();
      return;
    }
    if (!_canRender(widget)) return;
    if (oldWidget.path != widget.path) {
      if (widget.preview) {
        if (widget.path.length > 1) {
          fitPath(widget.path);
        } else {
          recenter(widget.center, zoom: widget.initialZoom);
        }
      } else if (_overview != null) {
        fitPath(widget.path);
      }
    }
    if (widget.position != null &&
        widget.follow &&
        (!oldWidget.follow ||
            oldWidget.position == null ||
            oldWidget.center.lat != widget.center.lat ||
            oldWidget.center.lng != widget.center.lng)) {
      recenter(widget.center);
    }
    if (widget.marker != oldWidget.marker ||
        widget.path != oldWidget.path ||
        widget.position != oldWidget.position ||
        widget.bearing != oldWidget.bearing) {
      _update();
    }
  }

  void recenter(WebPlace center, {int? zoom}) {
    _overview = null;
    final target = _projection.point(center);
    _camera(
      zoom == null
          ? CameraUpdate.newLatLng(target)
          : CameraUpdate.newLatLngZoom(target, zoom.toDouble()),
    );
  }

  void fitPath(List<List<num>> path) {
    if (path.length < 2) return;
    _overview = path;
    _camera(
      CameraUpdate.newLatLngBounds(
        _projection.bounds(path),
        left: 26,
        right: 42,
        top: widget.controlsTop + 16,
        bottom: 32,
      ),
    );
  }

  void _camera(CameraUpdate request) {
    if (!_ready || _suspended) {
      _pending = request;
      return;
    }
    _pending = null;
    // Gesture interruption of a camera move is expected.
    _map
        ?.animateCamera(request, duration: const Duration(milliseconds: 430))
        .ignore();
  }

  Future<void> _configure(int epoch) async {
    final c = _map;
    if (c == null || epoch != _epoch || !mounted) return;
    _ready = false;
    _drawn = null;
    try {
      for (final name in ['journey', 'destination', 'vehicle']) {
        await c.addGeoJsonSource(name, VectorProjection.empty);
      }
      for (final outer in [true, false]) {
        await c.addLineLayer(
          'journey',
          outer ? 'route-outline' : 'route',
          LineLayerProperties(
            lineColor: outer
                ? (_theme == Brightness.dark ? '#16273a' : '#ffffff')
                : '#146AE7',
            lineWidth: outer ? 9.0 : 5.5,
            lineCap: 'round',
            lineJoin: 'round',
          ),
          enableInteraction: false,
        );
      }
      await c.addCircleLayer(
        'destination',
        'finish',
        const CircleLayerProperties(
          circleRadius: 8.0,
          circleColor: '#E34832',
          circleStrokeWidth: 3.0,
          circleStrokeColor: '#ffffff',
        ),
        enableInteraction: false,
      );
      if (widget.media case final media?) {
        final sprite = await media.vehicleSprite();
        if (!mounted || epoch != _epoch) return;
        await c.addImage('car', sprite, false, 2);
        await c.addSymbolLayer(
          'vehicle',
          'my-car',
          const SymbolLayerProperties(
            iconImage: 'car',
            iconRotate: ['get', 'heading'],
            iconAllowOverlap: true,
            iconIgnorePlacement: true,
            iconRotationAlignment: 'map',
          ),
          enableInteraction: false,
        );
      } else {
        await c.addCircleLayer(
          'vehicle',
          'my-location',
          const CircleLayerProperties(
            circleRadius: 8.0,
            circleColor: '#008cff',
            circleStrokeWidth: 3.0,
            circleStrokeColor: '#ffffff',
          ),
          enableInteraction: false,
        );
      }
      if (!mounted || epoch != _epoch) return;
      _timeout?.cancel();
      setState(() {
        _ready = true;
        _error = false;
      });
      _update();
      if (widget.preview && widget.path.length > 1) {
        fitPath(widget.path);
      } else if (_pending case final request?) {
        _camera(request);
      } else if (_overview case final path?) {
        fitPath(path);
      }
    } catch (_) {
      if (mounted && epoch == _epoch) setState(() => _error = true);
    }
  }

  Future<void> _update() async {
    _dirty = true;
    if (!_ready || _suspended || _writing) return;
    _writing = true;
    final epoch = _epoch;
    final c = _map!;
    try {
      while (mounted && epoch == _epoch && _dirty && !_suspended) {
        _dirty = false;
        final path = widget.path;
        if (!identical(_drawn, path)) {
          await c.setGeoJsonSource('journey', _projection.line(path));
          if (!mounted || epoch != _epoch) return;
          _drawn = path;
        }
        await c.setGeoJsonSource(
          'destination',
          _projection.symbol(widget.marker),
        );
        if (!mounted || epoch != _epoch) return;
        await c.setGeoJsonSource(
          'vehicle',
          _projection.symbol(widget.position, heading: widget.bearing),
        );
      }
    } catch (_) {
      if (mounted && epoch == _epoch) setState(() => _error = true);
    } finally {
      if (epoch == _epoch) _writing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final epoch = _epoch;
    if (!_canRender(widget)) {
      return const Center(child: Text('请确认地图权限与数据来源'));
    }
    final initial = CameraPosition(
      target: _projection.point(widget.center),
      zoom: widget.initialZoom.toDouble(),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        MapLibreMap(
          key: ValueKey(epoch),
          initialCameraPosition: initial,
          styleString: _theme == Brightness.dark
              ? VectorStyle.night
              : VectorStyle.day,
          minMaxZoomPreference: const MinMaxZoomPreference(4, 19),
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          compassEnabled: false,
          myLocationEnabled: false,
          annotationOrder: const [],
          gestureRecognizers: widget.preview
              ? null
              : {
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
          onMapCreated: (c) {
            if (mounted && epoch == _epoch) _map = c;
          },
          onStyleLoadedCallback: () => _configure(epoch),
          onCameraMoveStarted: (reason) {
            if (mounted &&
                epoch == _epoch &&
                reason == CameraMoveReason.gesture) {
              _overview = null;
              widget.onPan?.call();
            }
          },
          onMapLongClick: (_, p) {
            if (mounted && epoch == _epoch) {
              widget.onPick?.call(_projection.pick(p));
            }
          },
        ),
        if (!widget.preview)
          Positioned(
            top: widget.controlsTop,
            right: 10,
            child: Material(
              elevation: 3,
              borderRadius: BorderRadius.circular(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '放大',
                    onPressed: () => _camera(CameraUpdate.zoomIn()),
                    icon: const Icon(Icons.add),
                  ),
                  IconButton(
                    tooltip: '缩小',
                    onPressed: () => _camera(CameraUpdate.zoomOut()),
                    icon: const Icon(Icons.remove),
                  ),
                ],
              ),
            ),
          ),
        if (_error)
          Center(
            child: Material(
              borderRadius: BorderRadius.circular(14),
              child: TextButton.icon(
                icon: const Icon(Icons.refresh),
                label: const Text('矢量地图加载失败，重试'),
                onPressed: () => setState(_reset),
              ),
            ),
          ),
        Positioned(
          left: 5,
          bottom: 3,
          right: 56,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Material(
              color: const Color(0xddffffff),
              borderRadius: BorderRadius.circular(5),
              child: InkWell(
                onTap: () => openLink(context, 'https://openfreemap.org/'),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 3, horizontal: 5),
                  child: Text(
                    'OpenFreeMap · © OpenMapTiles · © OpenStreetMap',
                    style: TextStyle(color: Color(0xff354753), fontSize: 10),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
