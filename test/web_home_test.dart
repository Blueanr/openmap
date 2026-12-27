import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/design.dart';
import 'package:openmap/web_home.dart';
import 'package:openmap/web_service.dart';

class _Service extends WebService {
  _Service(Set<String> modules, [Provider provider = Provider.amap])
    : super(Profile(provider, 'x' * 32, modules));

  final pending = <Completer<List<WebPlace>>>[];
  final maps = <(WebPlace, WebRoute?, int)>[];
  final plans = <(WebPlace, WebPlace)>[];
  Uint8List? image;
  @override
  Future<Uint8List> frame(
    WebPlace center, {
    required int zoom,
    required int width,
    required int height,
    List<List<num>> path = const [],
    WebPlace? marker,
  }) async => throw const ServiceError('network');

  @override
  Future<List<WebPlace>> search(String city, String query) {
    final request = Completer<List<WebPlace>>();
    pending.add(request);
    return request.future;
  }

  @override
  Future<List<WebRoute>> plan(WebPlace from, WebPlace to) async {
    plans.add((from, to));
    return [
      for (final i in [1, 2])
        WebRoute(source, {
          'meters': 2050 * i,
          'seconds': 180 * i,
          if (i == 2) 'tolls': 8,
          'steps': ['沿道路 $i 直行'],
          'points': [
            [from.lng, from.lat],
            [to.lng, to.lat],
          ],
        }),
    ];
  }

  @override
  Future<Uint8List> map(
    WebPlace point, {
    WebRoute? route,
    int zoom = 15,
  }) async {
    maps.add((point, route, zoom));
    if (image != null) return image!;
    throw const ServiceError('network');
  }
}

Future<void> _open(WidgetTester tester, _Service service) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(Brightness.dark),
      home: WebHome(
        profile: service.config,
        service: service,
        onServices: () {},
        onSettings: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (service.config.enabled.contains('map')) {
    await _tap(
      tester,
      find.text(service.config.enabled.contains('search') ? '搜地点或地址' : '输入坐标'),
    );
    await tester.pumpAndSettle();
  }
  expect(service.pending, isEmpty);
  expect(service.maps, isEmpty);
  expect(service.plans, isEmpty);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _fill(
  WidgetTester tester,
  String first,
  String second,
  String submit,
) async {
  await tester.enterText(find.byType(TextField).first, first);
  await tester.enterText(find.byType(TextField).last, second);
  await tester.pump();
  await _tap(tester, find.text(submit));
}

void main() {
  testWidgets('map-only decodes the full image and zooms after selection', (
    tester,
  ) async {
    final service = _Service({'map'});
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawPaint(Paint()..color = Colors.teal);
    final picture = recorder.endRecording();
    service.image = await tester.runAsync(() async {
      final image = await picture.toImage(66, 38);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return bytes!.buffer.asUint8List();
    });
    await _open(tester, service);
    await _fill(tester, '112', '22', '用作终点');
    // Decoding completes on the engine's real clock, independently of pumps.
    for (var i = 0; i < 50 && find.byType(RawImage).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    final frame = tester.widget<RawImage>(find.byType(RawImage));
    expect(frame.fit, BoxFit.contain);
    expect(frame.image?.width, 66);
    expect(service.maps.single.$3, 15);
    await _tap(tester, find.byTooltip('放大'));
    expect(service.maps.last.$3, 16);
    await _tap(tester, find.byType(BackButton));
    expect(find.text('输入坐标'), findsOneWidget);
    expect(service.pending, isEmpty);
    expect(service.plans, isEmpty);
  });

  testWidgets('only the newest of 20 searches reaches the list', (
    tester,
  ) async {
    final service = _Service({'search'});
    await _open(tester, service);
    for (var i = 0; i < 20; i++) {
      await _fill(tester, '甲城', '问题 $i', '搜索');
      expect(find.text('正在搜索地点'), findsOneWidget);
    }
    for (var i = 19; i >= 0; i--) {
      service.pending[i].complete([
        WebPlace(service.source, '地点 $i', '示例地址', 113, 23),
      ]);
      await tester.pump();
      expect(find.text('地点 19'), findsOneWidget);
    }
    await _tap(tester, find.text('地点 19'));
    expect(find.textContaining('当前服务未启用驾车规划'), findsOneWidget);
    expect(service.maps, isEmpty);
  });

  testWidgets(
    'cancel, timeout, retry, and provider switch reject stale replies',
    (tester) async {
      final service = _Service({'search', 'map'});
      await _open(tester, service);
      await _fill(tester, '乙城', '市集', '搜索');
      await _tap(tester, find.text('取消'));
      service.pending.first.completeError(const ServiceError('network'));
      await tester.pump();
      expect(find.text('重试'), findsNothing);
      await _tap(tester, find.text('搜索'));
      service.pending.last.completeError(const ServiceError('timeout'));
      await tester.pump();
      expect(find.textContaining('超时'), findsOneWidget);
      await _tap(tester, find.text('重试'));
      expect(service.pending, hasLength(3));
      await _open(tester, _Service({'plan'}, Provider.baidu));
      service.pending.last.complete([
        WebPlace(service.source, '旧地点', '示例', 110, 21),
      ]);
      await tester.pump();
      expect(find.text('旧地点'), findsNothing);
      expect(find.textContaining('BD-09'), findsOneWidget);
      expect(find.text('市集'), findsNothing);
    },
  );

  testWidgets(
    'planning-only accepts manual points, switches steps, never navigates',
    (tester) async {
      final service = _Service({'plan'}, Provider.baidu);
      await _open(tester, service);
      await _fill(tester, 'NaN', '22', '用作终点');
      expect(find.textContaining('有效坐标'), findsOneWidget);
      await _fill(tester, '112', '22', '用作终点');
      await _tap(tester, find.text('去这里'));
      await _fill(tester, '111', '21', '用作起点');
      await tester.pumpAndSettle();
      final (from, to) = service.plans.single;
      expect(from.lng, 111);
      expect(to.lat, 22);
      expect(from.source, Provider.baidu);
      expect(find.text('沿道路 1 直行'), findsOneWidget);
      await _tap(tester, find.textContaining('方案 2'));
      expect(find.text('沿道路 2 直行'), findsOneWidget);
      expect(find.textContaining('过路费 8 元'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('开始导航'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
      );
      expect(button.onPressed, isNull);
      expect(service.maps, isEmpty);
      expect(service.pending, isEmpty);
    },
  );

  testWidgets(
    'map failure preserves routes and retries only the selected line',
    (tester) async {
      final service = _Service({'search', 'map', 'plan'});
      await _open(tester, service);
      await _fill(tester, '甲城', '终点', '搜索');
      service.pending.last.complete([
        WebPlace(service.source, '北站', '示例', 115, 22),
      ]);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('北站'));
      await tester.pumpAndSettle();
      expect(service.maps.single.$2, isNull);
      await _tap(tester, find.text('去这里'));
      await _fill(tester, '甲城', '起点', '搜索');
      service.pending.last.complete([
        WebPlace(service.source, '南站', '示例', 115, 21),
      ]);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('南站'));
      await tester.pumpAndSettle();
      expect(service.maps.last.$2!.seconds, 180);
      await _tap(tester, find.textContaining('方案 2'));
      await tester.pumpAndSettle();
      expect(service.maps.last.$2!.seconds, 360);
      await _tap(tester, find.text('重试'));
      expect(service.maps, hasLength(4));
      expect(service.plans, hasLength(1));
    },
  );
}
