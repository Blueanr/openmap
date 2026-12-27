import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/design.dart';
import 'package:openmap/online_map.dart';
import 'package:openmap/personalization.dart';
import 'package:openmap/web_service.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAMAAAADCAYAAABWKLW/AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAMSURBVBhXY2AgCgAAACcAAWCd1pYAAAAASUVORK5CYII=',
);

class _Api extends WebService {
  _Api([Provider source = Provider.amap])
    : super(Profile(source, 'demo-test-key', {'map'}));

  final requests =
      <
        ({
          WebPlace center,
          int zoom,
          int width,
          int height,
          List<List<num>> path,
          WebPlace? marker,
        })
      >[];
  int cancelled = 0;
  String? failure;
  Completer<Uint8List>? pending;

  WebPlace point([double lon = 116.0, double lat = 39.0]) =>
      WebPlace(source, '', '', lon, lat);

  @override
  void cancel() => cancelled++;

  @override
  Future<Uint8List> frame(
    WebPlace center, {
    required int zoom,
    required int width,
    required int height,
    List<List<num>> path = const [],
    WebPlace? marker,
  }) async {
    requests.add((
      center: center,
      zoom: zoom,
      width: width,
      height: height,
      path: path,
      marker: marker,
    ));
    if (failure != null) throw ServiceError(failure!);
    return pending?.future ?? _png;
  }
}

Future<void> _show(
  WidgetTester t,
  _Api api, {
  WebPlace? center,
  WebPlace? position,
  WebPlace? marker,
  Profile? profile,
  List<List<num>> path = const [],
  ValueChanged<WebPlace>? pick,
  VoidCallback? pan,
  MediaPrefs? media,
  bool follow = true,
  int zoom = 15,
  double controlsTop = 10,
  Size size = const Size.square(300),
}) async {
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: SizedBox.fromSize(
            size: size,
            child: OnlineMap(
              profile: profile ?? api.config,
              center: center ?? api.point(),
              position: position,
              marker: marker,
              service: api,
              path: path,
              onPick: pick,
              onPan: pan,
              media: media,
              follow: follow,
              initialZoom: zoom,
              controlsTop: controlsTop,
            ),
          ),
        ),
      ),
    ),
  );
  await t.pump();
}

Future<void> _decoded(WidgetTester t) async {
  for (var i = 0; i < 50; i++) {
    await t.pump();
    if (find.byType(RawImage).evaluate().isNotEmpty &&
        find.byType(LinearProgressIndicator).evaluate().isEmpty) {
      return;
    }
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
  }
  fail('Frame was not decoded');
}

void main() {
  for (final provider in Provider.values) {
    testWidgets('${provider.name} full image, coordinate picking and limits', (
      t,
    ) async {
      final api = _Api(provider);
      WebPlace? selected;
      await _show(
        t,
        api,
        marker: api.point(),
        zoom: 17,
        pick: (p) => selected = p,
      );
      await _decoded(t);
      expect(api.requests.single.width, 300);
      expect(api.requests.single.height, 300);
      expect(api.requests.single.marker!.source, provider);
      expect(t.widget<RawImage>(find.byType(RawImage)).fit, BoxFit.contain);
      await t.tap(find.byTooltip('放大'));
      expect(api.requests.length, 1);
      final center = t.getCenter(find.byType(OnlineMap));
      await t.longPressAt(center);
      expect(selected!.source, provider);
      expect(selected!.lng, closeTo(116, 1e-6));
      expect(selected!.lat, closeTo(39, 1e-6));
      await t.longPressAt(center + const Offset(-64, -64));
      expect(
        selected!.lng,
        closeTo(provider == Provider.amap ? 115.999313 : 115.99885, .00001),
      );
      expect(selected!.lat, greaterThan(39));
      await t.tap(find.byTooltip('缩小'));
      await _decoded(t);
      expect(api.requests.last.zoom, 16);
      expect(api.requests.length, 2);
    });
  }

  testWidgets('pan previews without requests and reloads once on release', (
    t,
  ) async {
    final api = _Api();
    var pans = 0;
    await _show(t, api, pan: () => pans++);
    await _decoded(t);
    final map = find.byType(OnlineMap);
    final drag = await t.startGesture(t.getCenter(map));
    await drag.moveBy(const Offset(30, 0));
    await drag.moveBy(const Offset(60, 0));
    await t.pump();
    final bounds = t.getRect(map);
    final picture = t.getRect(find.byType(RawImage));
    expect(picture.left, greaterThanOrEqualTo(bounds.left));
    expect(picture.right, lessThanOrEqualTo(bounds.right + .01));
    expect(api.requests, hasLength(1));
    await drag.up();
    await _decoded(t);
    expect(pans, 1);
    expect(api.requests, hasLength(2));
    expect(api.requests.last.center.lng, lessThan(116));
    expect(api.requests.last.center.lat, closeTo(39, 1e-6));
  });

  testWidgets('large screens, toolbar clearance and animated resizing', (
    t,
  ) async {
    t.view.physicalSize = const Size(1920, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = _Api();
    await _show(t, api, size: const Size(1600, 800), controlsTop: 84);
    await _decoded(t);
    expect(api.requests.single.width, 1024);
    expect(api.requests.single.height, 512);
    final top = t.getTopLeft(find.byType(OnlineMap)).dy;
    expect(
      t.getTopLeft(find.byTooltip('放大')).dy,
      greaterThanOrEqualTo(top + 84),
    );
    for (final height in [500.0, 360.0, 168.0]) {
      await _show(t, api, size: Size(320, height), controlsTop: 84);
      await t.pump(const Duration(milliseconds: 25));
    }
    expect(api.requests, hasLength(1));
    await t.pump(const Duration(milliseconds: 200));
    await _decoded(t);
    expect(api.requests, hasLength(2));
    expect(api.requests.last.width, 320);
    expect(api.requests.last.height, 168);
  });

  testWidgets(
    'adding and removing a pin keeps the current view and loads only once',
    (t) async {
      final api = _Api();
      await _show(t, api);
      await _decoded(t);
      final view = api.point(113, 25);
      t.state<OnlineMapState>(find.byType(OnlineMap)).recenter(view, zoom: 17);
      await _decoded(t);
      final marker = api.point(113.0001, 25.0001);
      await _show(
        t,
        api,
        follow: false,
        marker: marker,
        size: const Size(300, 265),
      );
      await _decoded(t);
      await t.pump(const Duration(seconds: 1));
      expect(api.requests, hasLength(3));
      expect(api.requests.last.center, same(view));
      expect(api.requests.last.zoom, 17);
      expect(api.requests.last.marker, same(marker));
      expect(api.requests.last.height, 265);
      await _show(t, api, follow: false);
      await _decoded(t);
      await t.pump(const Duration(seconds: 1));
      expect(api.requests, hasLength(4));
      expect(api.requests.last.center, same(view));
      expect(api.requests.last.zoom, 17);
      expect(api.requests.last.marker, isNull);
    },
  );

  testWidgets(
    'loss of a fix hides the marker without panning to an unrelated city',
    (t) async {
      final api = _Api();
      await _show(t, api, center: api.point(121), position: api.point(121));
      await _decoded(t);
      expect(find.bySemanticsLabel('我的位置'), findsOneWidget);
      await _show(t, api);
      await t.pump(const Duration(seconds: 10));
      expect(find.bySemanticsLabel('我的位置'), findsNothing);
      expect(api.requests, hasLength(1));
    },
  );

  testWidgets(
    'a disabled service or another key cannot query the current map',
    (t) async {
      final api = _Api();
      await _show(
        t,
        api,
        profile: Profile(api.source, api.config.apiKey, {'plan'}),
      );
      expect(find.textContaining('未开通'), findsOneWidget);
      await _show(
        t,
        api,
        profile: Profile(api.source, 'another-test-key', {'map'}),
      );
      expect(find.textContaining('不匹配'), findsOneWidget);
      expect(api.requests, isEmpty);
    },
  );

  testWidgets('pinch updates zoom on release without switching off follow', (
    t,
  ) async {
    final api = _Api();
    var pans = 0;
    await _show(t, api, pan: () => pans++);
    await _decoded(t);
    final center = t.getCenter(find.byType(OnlineMap));
    final left = await t.startGesture(center - const Offset(32, 0), pointer: 1);
    final right = await t.startGesture(
      center + const Offset(32, 0),
      pointer: 2,
    );
    for (var i = 0; i < 8; i++) {
      await left.moveBy(const Offset(-5, 0));
      await right.moveBy(const Offset(5, 0));
    }
    await t.pump();
    expect(api.requests, hasLength(1));
    await left.up();
    await right.up();
    await _decoded(t);
    expect(api.requests, hasLength(2));
    expect(api.requests.last.zoom, 16);
    expect(pans, 0);
  });

  testWidgets('initial fit requests once and stays at the route midpoint', (
    t,
  ) async {
    final api = _Api();
    final path = <List<num>>[
      [116, 39],
      [116.2, 39.08],
    ];
    t.binding.addPostFrameCallback((_) {
      t.state<OnlineMapState>(find.byType(OnlineMap)).fitPath(path);
    });
    await _show(t, api, path: path);
    await _decoded(t);
    await t.pump(const Duration(seconds: 10));
    expect(api.requests.single.center.lng, closeTo(116.1, 1e-6));
    expect(api.requests.single.zoom, lessThan(15));
  });

  testWidgets('guidance text resizing shares the following cooldown', (
    t,
  ) async {
    final api = _Api();
    final media = MediaPrefs();
    await _show(t, api, media: media, position: api.point());
    await _decoded(t);
    for (final height in [285.0, 240.0, 255.0]) {
      await _show(
        t,
        api,
        size: Size(300, height),
        media: media,
        position: api.point(),
      );
      await t.pump(const Duration(seconds: 1));
    }
    expect(api.requests, hasLength(1));
    final fix = api.point(116.003);
    await _show(
      t,
      api,
      size: const Size(300, 250),
      media: media,
      center: fix,
      position: fix,
    );
    await t.pump(const Duration(seconds: 3));
    await _decoded(t);
    expect(api.requests, hasLength(2));
    expect(api.requests.last.height, 250);
    expect(api.requests.last.center, same(fix));
  });

  testWidgets(
    'moving marker is local, following is throttled, overview stays put',
    (t) async {
      final api = _Api();
      final media = MediaPrefs();
      final path = <List<num>>[
        [116, 39],
        [116.07, 39.05],
      ];
      await _show(t, api, position: api.point(), media: media, path: path);
      await _decoded(t);
      expect(api.requests.single.path, same(path));
      final arrow = find.bySemanticsLabel('我的车标');
      final atStart = t.getCenter(arrow);
      final fix = api.point(116.002);
      await _show(t, api, center: fix, position: fix, media: media, path: path);
      expect(t.getCenter(arrow).dx, greaterThan(atStart.dx));
      await t.pump(const Duration(seconds: 5));
      expect(api.requests, hasLength(1));
      await t.pump(const Duration(seconds: 1));
      await _decoded(t);
      expect(api.requests.last.center.lng, fix.lng);
      expect(api.requests, hasLength(2));
      await _show(
        t,
        api,
        center: fix,
        position: fix,
        path: path,
        follow: false,
      );
      final state = t.state<OnlineMapState>(find.byType(OnlineMap));
      state.fitPath(path);
      await _decoded(t);
      expect(api.requests.last.center.lng, closeTo(116.035, 1e-6));
      expect(api.requests.last.zoom, lessThan(15));
      await _show(t, api, center: api.point(116.04), path: path, follow: false);
      await t.pump(const Duration(seconds: 8));
      expect(api.requests, hasLength(3));
      state.recenter(fix, zoom: 21);
      await _decoded(t);
      expect(api.requests.last.zoom, 17);
      expect(api.requests.last.center, same(fix));
    },
  );

  testWidgets(
    'failures require a manual retry, late frames cannot cross providers',
    (t) async {
      final api = _Api()..failure = 'quota';
      await _show(t, api);
      expect(find.textContaining('额度'), findsOneWidget);
      await _show(t, api, center: api.point(116.01));
      await t.pump(const Duration(seconds: 8));
      expect(api.requests, hasLength(1));
      api.failure = null;
      final blocked = api.pending = Completer<Uint8List>();
      await t.tap(find.text('重试'));
      await t.pump();
      expect(api.requests, hasLength(2));
      final previous = api.cancelled;
      final baidu = _Api(Provider.baidu);
      await _show(t, baidu);
      await _decoded(t);
      expect(api.cancelled, greaterThan(previous));
      blocked.completeError(const ServiceError('auth'));
      await t.pump();
      expect(find.textContaining('鉴权失败'), findsNothing);
      expect(find.byType(RawImage), findsOneWidget);
      await _show(t, baidu, marker: api.point());
      expect(find.textContaining('不匹配'), findsOneWidget);
      expect(baidu.requests, hasLength(1));
    },
  );

  testWidgets('no follow requests while the app is paused or after disposal', (
    t,
  ) async {
    final api = _Api();
    await _show(t, api);
    await _decoded(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await _show(t, api, center: api.point(116.01));
    await t.pump(const Duration(seconds: 10));
    expect(api.requests, hasLength(1));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _decoded(t);
    expect(api.requests, hasLength(2));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 10));
    expect(api.requests, hasLength(2));
  });
}
