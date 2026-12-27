import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/design.dart';
import 'package:openmap/device_location.dart';
import 'package:openmap/live_guide.dart';
import 'package:openmap/online_map.dart';
import 'package:openmap/personalization.dart';
import 'package:openmap/route_tracker.dart';
import 'package:openmap/web_home.dart';
import 'package:openmap/web_service.dart';

class _Device extends DeviceLocation {
  final fixes = StreamController<GpsFix>.broadcast();
  bool awake = false;
  bool backgroundEnabled = false;
  @override
  Future<bool> background(bool enabled) async => backgroundEnabled = enabled;
  @override
  Future<void> summary(String text) async {}
  @override
  Stream<GpsFix> watch() => fixes.stream;
  @override
  Future<void> setAwake(bool enabled) async => awake = enabled;
  void fix({int age = 2}) => fixes.add(
    GpsFix(
      lng: 112,
      lat: 30,
      accuracy: 6,
      time: DateTime.now().subtract(Duration(seconds: age)),
    ),
  );
}

class _Api extends WebService {
  _Api(super.config);
  int conversions = 0;
  @override
  Future<WebPlace> locate(double lng, double lat) async {
    conversions++;
    return WebPlace(source, '我的位置', '', lng, lat);
  }

  @override
  Future<List<WebRoute>> plan(WebPlace from, WebPlace to) async => [
    WebRoute(
      source,
      {
        'points': [
          [112, 30],
          [112.001, 30],
          [112.001, 29.999],
        ],
        'meters': 210,
        'seconds': 60,
        'steps': ['沿甲路行驶96米，右转进入乙路', '沿乙路到达终点'],
      },
      legs: const [
        RouteLeg('沿甲路行驶96米，右转进入乙路', [
          [112, 30],
          [112.001, 30],
        ]),
        RouteLeg('沿乙路到达终点', [
          [112.001, 30],
          [112.001, 29.999],
        ]),
      ],
    ),
  ];
}

Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 65));
    if (find.byType(CircularProgressIndicator).evaluate().isNotEmpty) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
  }
}

void main() {
  for (final small in [false, true]) {
    testWidgets('browser to GPS plan to guidance, compact = $small', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = small ? const Size(320, 568) : const Size(390, 844);
      if (small) t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final device = _Device();
      final api = _Api(
        Profile(small ? Provider.baidu : Provider.amap, 'fake-test-key', {
          'map',
          'locate',
          'plan',
        }),
      );
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pump();
        await t.tap(f.first);
        await _pump(t);
      }

      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(small ? Brightness.dark : Brightness.light),
          home: WebHome(
            profile: api.config,
            service: api,
            device: device,
            media: MediaPrefs(),
            onServices: () {},
            onSettings: () {},
          ),
        ),
      );
      await _pump(t);
      expect(device.fixes.hasListener, isFalse);
      expect(find.byType(OnlineMap), findsOneWidget);
      await tap(find.byTooltip('实时定位'));
      expect(device.fixes.hasListener, isFalse);
      await tap(find.text('同意并定位'));
      device.fix();
      await _pump(t);
      expect(find.textContaining('定位精度约'), findsOneWidget);
      await tap(find.byTooltip('停止定位'));
      expect(device.fixes.hasListener, isFalse);
      await tap(find.text('输入坐标'));
      await t.enterText(find.byType(TextField).first, '112.001');
      await t.enterText(find.byType(TextField).last, '29.999');
      await tap(find.text('用作终点'));
      await tap(find.text('从我的位置出发'));
      await tap(find.text('同意并定位'));
      device.fix();
      await _pump(t);
      expect(device.fixes.hasListener, isFalse);
      await t.scrollUntilVisible(
        find.text('开始导航'),
        140,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(find.text('开始导航'));
      expect(find.text('后台与锁屏导航'), findsOneWidget);
      await tap(find.text('同意并开始'));
      expect(find.byType(LiveGuide), findsOneWidget);
      expect(device.awake, isTrue);
      device.fix();
      await _pump(t);
      expect(api.conversions, 3);
      expect(find.text('右转进入乙路'), findsOneWidget);
      final map = t.widget<OnlineMap>(find.byType(OnlineMap));
      expect(map.position, isNotNull);
      expect(map.media, isNotNull);
      expect(device.backgroundEnabled, isTrue);
      expect(find.textContaining('锁屏引导已开启'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(device.fixes.hasListener, isTrue);
      await t.pump(const Duration(milliseconds: 1100));
      device.fix(age: 0);
      await t.pump();
      expect(api.conversions, 4);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pump(t);
      await tap(find.byTooltip('静音'));
      expect(find.byTooltip('恢复播报'), findsOneWidget);
      await tap(find.text('全览'));
      await tap(find.text('跟随'));
      await t.binding.handlePopRoute();
      await _pump(t);
      await tap(find.text('结束导航'));
      expect(device.awake, isFalse);
      expect(device.backgroundEnabled, isFalse);
      expect(device.fixes.hasListener, isFalse);
      expect(find.byType(LiveGuide), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      await device.fixes.close();
    });
  }
}
