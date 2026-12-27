import 'dart:async';
import 'dart:convert';
import 'dart:math' show Point;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:openmap/online_map.dart';
import 'package:openmap/personalization.dart';
import 'package:openmap/vector_projection.dart';
import 'package:openmap/vector_style.dart';
import 'package:openmap/web_service.dart';

typedef _Json = Map<String, dynamic>;
const _key = 'private-fixture-key';
const _station = LatLng(39.9023, 116.421);
const _route = <List<num>>[
  [116.42, 39.90],
  [116.43, 39.92],
  [116.44, 39.91],
];
final _amap = Profile(Provider.amap, _key, {'map', 'plan', 'locate'});
final _baidu = Profile(Provider.baidu, _key, {'map', 'plan', 'locate'});

WebPlace _place(Profile p, [double x = 116.42, double y = 39.90]) =>
    WebPlace(p.source, '测试位置', '', x, y);

class _Media extends MediaPrefs {
  int requests = 0;
  @override
  Future<Uint8List> vehicleSprite() async {
    requests++;
    return Uint8List.fromList([1, 2, 3]);
  }
}

// Exercise the actual MapLibre widget and controller. Only the native surface
// is substituted, so an unexpected platform operation is a test failure.
class _Surface extends MapLibrePlatform {
  late _Json params;
  final sources = <String, _Json>{};
  final writes = <String>[];
  final layers = <String, _Json>{};
  final cameras = <List<dynamic>>[];
  final images = <String>[];
  bool created = false, loaded = false, disposed = false;
  Completer<void>? blocked;

  @override
  Widget buildView(
    _Json creationParams,
    OnPlatformViewCreatedCallback ready,
    Set<Factory<OneSequenceGestureRecognizer>>? gestures,
  ) {
    params = creationParams;
    if (!created) {
      created = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => ready(1));
    }
    return const SizedBox.expand();
  }

  @override
  Future<void> initPlatform(int id) async {}

  @override
  Future<CameraPosition?> updateMapOptions(_Json optionsUpdate) async => null;

  void load() {
    loaded = true;
    onMapStyleLoadedPlatform.call(null);
  }

  @override
  Future<void> addGeoJsonSource(
    String id,
    _Json data, {
    String? promoteId,
  }) async {
    sources[id] = data;
  }

  @override
  Future<void> setGeoJsonSource(String id, _Json data) async {
    if (!sources.containsKey(id)) throw StateError('Missing source $id');
    writes.add(id);
    await blocked?.future;
    sources[id] = data;
  }

  @override
  Future<void> addImage(
    String name,
    Uint8List bytes, [
    bool sdf = false,
    double? pixelRatio,
  ]) async {
    images.add(name);
  }

  @override
  Future<bool?> animateCamera(
    CameraUpdate cameraUpdate, {
    Duration? duration,
  }) async {
    cameras.add(cameraUpdate.toJson() as List<dynamic>);
    return true;
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (const {
      #addCircleLayer,
      #addSymbolLayer,
      #addLineLayer,
    }.contains(invocation.memberName)) {
      final args = invocation.positionalArguments;
      final name = args[1] as String;
      layers[name] = args[2] as _Json;
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

Future<void> _show(
  WidgetTester t,
  List<_Surface> maps, {
  Profile? profile,
  WebPlace? center,
  WebPlace? position,
  WebPlace? destination,
  double bearing = 0,
  List<List<num>> path = const [],
  ValueChanged<WebPlace>? pick,
  VoidCallback? pan,
  MediaPrefs? media,
  bool follow = true,
  bool preview = false,
  bool load = true,
  Brightness theme = Brightness.light,
}) async {
  final p = profile ?? _amap;
  await t.pumpWidget(
    MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: ThemeData(brightness: theme),
      home: Scaffold(
        body: OnlineMap(
          profile: p,
          center: center ?? position ?? _place(p),
          position: position,
          bearing: bearing,
          marker: destination,
          path: path,
          media: media,
          onPick: pick,
          onPan: pan,
          preview: preview,
          follow: follow,
          controlsTop: 48,
        ),
      ),
    ),
  );
  await t.pump();
  if (load && maps.isNotEmpty && !maps.last.loaded && !maps.last.disposed) {
    maps.last.load();
  }
  await t.pump();
  await t.pump();
}

void main() {
  late List<_Surface> maps;
  setUp(() {
    maps = [];
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = () {
      final surface = _Surface();
      maps.add(surface);
      return surface;
    };
    addTearDown(() => MapLibrePlatform.createInstance = original);
  });

  for (final profile in [_amap, _baidu]) {
    final source = profile.source;
    final projection = VectorProjection(source);
    final other = source == Provider.amap ? _baidu : _amap;

    test(
      '$source round-trips map taps and keeps GeoJSON in longitude-first order',
      () {
        final picked = projection.pick(_station);
        expect(picked.source, source);
        expect(
          picked.lng,
          closeTo(source == Provider.amap ? 116.427 : 116.434, .0015),
        );
        expect(
          picked.lat,
          closeTo(source == Provider.amap ? 39.904 : 39.91, .0015),
        );
        final wgs = projection.point(picked);
        expect(wgs.latitude, closeTo(_station.latitude, .00005));
        expect(wgs.longitude, closeTo(_station.longitude, .00005));
        final geo = projection.symbol(picked, heading: -10)['features'].single;
        expect(geo['geometry']['coordinates'], [wgs.longitude, wgs.latitude]);
        expect(geo['properties']['heading'], 350);
        expect(projection.symbol(null), VectorProjection.empty);
        expect(projection.line(const []), VectorProjection.empty);
        final bounds = projection.bounds(_route);
        for (final pair in _route) {
          expect(
            bounds.contains(
              projection.display(pair.first.toDouble(), pair.last.toDouble()),
            ),
            isTrue,
          );
        }
        expect(
          () => projection.point(_place(other)),
          throwsA(
            isA<ServiceError>().having((e) => e.code, 'code', 'mismatch'),
          ),
        );
        expect(
          () => projection.display(double.nan, 30),
          throwsA(isA<ServiceError>()),
        );
      },
    );

    testWidgets('$source uses the native gesture and long-press callbacks', (
      t,
    ) async {
      var pans = 0;
      WebPlace? selected;
      await _show(
        t,
        maps,
        profile: profile,
        pan: () => pans++,
        pick: (p) => selected = p,
      );
      final map = maps.single;
      map.onCameraMoveStartedPlatform.call(CameraMoveReason.programmatic);
      expect(pans, 0);
      map.onCameraMoveStartedPlatform.call(CameraMoveReason.gesture);
      expect(pans, 1);
      map.onMapLongClickPlatform.call({
        'point': const Point<double>(30, 100),
        'latLng': _station,
      });
      expect(selected!.source, source);
      expect(selected!.lng, projection.pick(_station).lng);
      expect(selected!.lat, projection.pick(_station).lat);
      await t.tap(find.byTooltip('放大'));
      await t.tap(find.byTooltip('缩小'));
      await t.pump();
      expect(map.cameras, [
        ['zoomIn'],
        ['zoomOut'],
      ]);
      expect(t.getTopLeft(find.byTooltip('放大')).dy, greaterThanOrEqualTo(48));
    });
  }

  testWidgets(
    'only vector streets and fonts leave the device, in both themes',
    (t) async {
      for (final brightness in Brightness.values) {
        await _show(
          t,
          maps,
          theme: brightness,
          position: _place(_amap),
          path: _route,
        );
        final native = maps.last;
        final raw = native.params['styleString'] as String;
        final style = jsonDecode(raw);
        expect(style['version'], 8);
        expect(style['sources'], {
          'streets': {'type': 'vector', 'url': VectorStyle.source},
        });
        expect(style['glyphs'], VectorStyle.glyphs);
        expect(Uri.parse(VectorStyle.source).host, 'tiles.openfreemap.org');
        expect(Uri.parse(VectorStyle.glyphs).host, 'tiles.openfreemap.org');
        expect(style['layers'].any((l) => l['type'] == 'raster'), isFalse);
        expect(native.params['options']['myLocationEnabled'], isFalse);
        for (final forbidden in [
          _key,
          'restapi.amap.com',
          'api.map.baidu.com',
          '测试位置',
        ]) {
          expect(jsonEncode(native.params), isNot(contains(forbidden)));
          expect(jsonEncode(native.sources), isNot(contains(forbidden)));
        }
        expect(native.layers.keys, [
          'route-outline',
          'route',
          'finish',
          'my-location',
        ]);
        expect(find.textContaining('OpenStreetMap'), findsOneWidget);
        expect(find.byType(RawImage), findsNothing);
      }
      expect(maps, hasLength(2));
      expect(maps.first.disposed, isTrue);
      expect(
        maps.first.params['styleString'],
        isNot(maps.last.params['styleString']),
      );
    },
  );

  testWidgets(
    'updates vehicle heading and marker without rewriting the journey',
    (t) async {
      const projection = VectorProjection(Provider.amap);
      final media = _Media();
      addTearDown(media.dispose);
      final initial = _place(_amap);
      final next = _place(_amap, 116.422);
      final pin = _place(_amap, 116.44);
      await _show(
        t,
        maps,
        position: initial,
        destination: pin,
        path: _route,
        media: media,
      );
      final native = maps.single;
      expect(native.images, ['car']);
      expect(native.layers, contains('my-car'));
      expect(native.layers['my-car']!['icon-rotate'], ['get', 'heading']);
      expect(native.sources['journey'], projection.line(_route));
      expect(native.sources['destination'], projection.symbol(pin));
      expect(native.sources['vehicle'], projection.symbol(initial));
      await _show(
        t,
        maps,
        position: next,
        bearing: 80,
        path: _route,
        media: media,
      );
      expect(native.sources['destination'], VectorProjection.empty);
      expect(native.sources['vehicle'], projection.symbol(next, heading: 80));
      expect(
        native.cameras.single,
        CameraUpdate.newLatLng(projection.point(next)).toJson(),
      );
      await _show(t, maps, path: _route, media: media);
      expect(native.sources['vehicle'], VectorProjection.empty);
      expect(native.cameras, hasLength(1));
      expect(native.writes.where((id) => id == 'journey'), hasLength(1));
      expect(media.requests, 1);
    },
  );

  testWidgets('overview fits every projected turn and deactivates following', (
    t,
  ) async {
    const projection = VectorProjection(Provider.amap);
    await _show(t, maps, path: _route, preview: true, follow: false);
    final native = maps.single;
    final bounds = projection.bounds(_route);
    expect(
      native.cameras.single,
      CameraUpdate.newLatLngBounds(
        bounds,
        left: 26,
        top: 64,
        right: 42,
        bottom: 32,
      ).toJson(),
    );
    expect(find.byTooltip('放大'), findsNothing);
    final fix = _place(_amap, 116.435);
    await _show(
      t,
      maps,
      path: _route,
      position: fix,
      preview: true,
      follow: false,
    );
    expect(native.cameras, hasLength(1));
    final state = t.state<OnlineMapState>(find.byType(OnlineMap));
    state.recenter(fix, zoom: 16);
    await t.pump();
    expect(
      native.cameras.last,
      CameraUpdate.newLatLngZoom(projection.point(fix), 16).toJson(),
    );
    state.fitPath(_route);
    await t.pump();
    expect(native.cameras.last, native.cameras.first);
  });

  testWidgets('only the latest fix is drawn after background suspension', (
    t,
  ) async {
    const projection = VectorProjection(Provider.amap);
    await _show(t, maps, position: _place(_amap), path: _route);
    final native = maps.single;
    final before = native.writes.length;
    final latest = _place(_amap, 116.44);
    // Drive this observer directly. Pausing the entire test binding would
    // defer all widget updates until resume, skipping the suspended map code.
    final state = t.state<OnlineMapState>(find.byType(OnlineMap));
    state.didChangeAppLifecycleState(AppLifecycleState.paused);
    try {
      await _show(t, maps, position: _place(_amap, 116.43), path: _route);
      await _show(t, maps, position: latest, path: _route);
      expect(native.writes, hasLength(before));
      expect(native.cameras, isEmpty);
    } finally {
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
    }
    await t.pump();
    expect(native.sources['vehicle'], projection.symbol(latest));
    expect(
      native.cameras.single,
      CameraUpdate.newLatLng(projection.point(latest)).toJson(),
    );
  });

  testWidgets(
    'style reload restores the existing route and respects changed pick handlers',
    (t) async {
      var picks = 0;
      await _show(t, maps, path: _route, pick: (_) => picks++);
      final native = maps.single;
      final route = native.sources['journey'];
      native.load();
      await t.pump();
      await t.pump();
      expect(native.sources['journey'], route);
      expect(native.writes.where((id) => id == 'journey'), hasLength(2));
      await _show(t, maps, path: _route);
      void press() => native.onMapLongClickPlatform.call({
        'point': const Point<double>(10, 20),
        'latLng': _station,
      });
      press();
      expect(picks, 0);
      await _show(t, maps, path: _route, pick: (_) => picks++);
      press();
      expect(picks, 1);
      expect(maps, hasLength(1));
    },
  );

  testWidgets(
    'a changed coordinate source retires the current view before recenter',
    (t) async {
      await _show(t, maps, position: _place(_amap));
      final native = maps.single;
      await _show(t, maps, position: _place(_baidu, 116.44));
      expect(native.disposed, isTrue);
      expect(native.cameras, isEmpty);
      expect(find.textContaining('数据来源'), findsOneWidget);
      await _show(t, maps, position: _place(_amap));
      expect(maps, hasLength(2));
      expect(find.textContaining('数据来源'), findsNothing);
    },
  );

  testWidgets(
    'a pending GeoJSON update cannot overwrite a different provider',
    (t) async {
      await _show(t, maps, path: _route, position: _place(_amap));
      final first = maps.single;
      final blocked = first.blocked = Completer<void>();
      await _show(t, maps, path: _route, position: _place(_amap, 116.45));
      final secondFix = _place(_baidu);
      await _show(t, maps, profile: _baidu, position: secondFix);
      expect(first.disposed, isTrue);
      final second = maps.last;
      expect(second, isNot(same(first)));
      final writes = second.writes.length;
      blocked.complete();
      await t.pump();
      expect(second.writes, hasLength(writes));
      expect(second.sources['journey'], VectorProjection.empty);
      expect(
        second.sources['vehicle'],
        const VectorProjection(Provider.baidu).symbol(secondFix),
      );
      expect(find.textContaining('加载失败'), findsNothing);
    },
  );

  testWidgets('style timeout allows retry and ignores disposed callbacks', (
    t,
  ) async {
    await _show(t, maps, load: false);
    final first = maps.single;
    await t.pump(const Duration(seconds: 19));
    expect(find.textContaining('加载失败'), findsOneWidget);
    await t.tap(find.textContaining('重试'));
    await t.pump();
    await t.pump();
    expect(first.disposed, isTrue);
    first.load();
    maps.last.load();
    await t.pump();
    await t.pump();
    expect(first.writes, isEmpty);
    expect(maps.last.writes, contains('vehicle'));
    expect(find.textContaining('加载失败'), findsNothing);
  });

  testWidgets('denied maps and mixed providers never create a renderer', (
    t,
  ) async {
    await _show(t, maps, profile: Profile(Provider.amap, _key, {'plan'}));
    expect(find.textContaining('数据来源'), findsOneWidget);
    await _show(t, maps, destination: _place(_baidu));
    expect(find.textContaining('数据来源'), findsOneWidget);
    expect(maps, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
