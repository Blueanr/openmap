import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:openmap/city.dart';
import 'package:openmap/core.dart';
import 'package:openmap/main.dart';
import 'package:openmap/preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

const screen = Key('preview');
const capture = bool.fromEnvironment('SCREENSHOTS');
void main() {
  setUpAll(() async {
    if (!capture) return;
    final font = File(Platform.environment['OPENMAP_FONT']!);
    await (FontLoader(
      'Roboto',
    )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
    final sdk = Platform.environment['FLUTTER_ROOT']!;
    await (FontLoader('MaterialIcons')..addFont(
          File(
            '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then(ByteData.sublistView),
        ))
        .load();
  });
  Future<void> screenshot(WidgetTester t, String file) async {
    if (!capture) return;
    await t.runAsync(() async {
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(screen),
      );
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('docs/$file.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> boot(WidgetTester t, {bool small = false}) async {
    t.view.physicalSize = small ? const Size(320, 568) : const Size(390, 844);
    t.view.devicePixelRatio = 1;
    if (small) t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    FlutterSecureStorage.setMockInitialValues({});
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('openmap/media'),
      (call) async => null,
    );
    SharedPreferences.setMockInitialValues({'theme': small ? 'dark' : 'light'});
    final prefs = Preferences(await SharedPreferences.getInstance());
    await prefs.load();
    await t.pumpWidget(RepaintBoundary(key: screen, child: OpenMap(prefs)));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.tap(find.text(label).hitTestable().first);
    await t.pumpAndSettle();
  }

  for (final small in [false, true]) {
    testWidgets('offline journey, ${small ? 'small dark at 130%' : 'light'}', (
      t,
    ) async {
      await boot(t, small: small);
      if (!small) await screenshot(t, 'welcome');
      await tap(t, '先体验');
      if (!small) await screenshot(t, 'map');
      await tap(t, '搜地点或地址');
      await t.enterText(find.byType(TextField), '书店');
      await t.pump();
      await tap(t, '湖畔书店');
      await tap(t, '去这里');
      if (!small) await screenshot(t, 'plan');
      expect(find.text('18 分钟'), findsOneWidget);
      await tap(t, '备选一');
      await tap(t, '推荐路线');
      await tap(t, '开始导航');
      await tap(t, '开始模拟');
      await t.pump(const Duration(seconds: 24));
      expect(find.text('右转进入湖滨路'), findsOneWidget);
      await screenshot(t, small ? 'dark' : 'guide');
      await tap(t, '静音');
      await tap(t, '恢复语音');
      await tap(t, '全览');
      await tap(t, '回到跟随');
      await t.tap(find.textContaining('模拟导航  ·').first);
      await t.pumpAndSettle();
      await tap(t, '偏航后断网');
      await t.pump(const Duration(seconds: 3));
      expect(find.textContaining('重新规划失败'), findsOneWidget);
      await tap(t, '恢复');
      await t.pump(const Duration(seconds: 3));
      expect(find.textContaining('重新规划失败'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(t, '取消');
      if (small) {
        await tap(t, '结束');
        await tap(t, '确认结束');
        expect(find.text('已到达目的地'), findsNothing);
      } else {
        await t.pump(const Duration(minutes: 10));
        await tap(t, '返回地图');
      }
      expect(find.text('探索澜城'), findsOneWidget);
    });
  }
  testWidgets(
    'service catalog and settings are reachable without credentials',
    (t) async {
      await boot(t);
      await tap(t, '添加地图服务');
      expect(find.text('高德地图'), findsOneWidget);
      expect(find.text('百度地图'), findsOneWidget);
      if (Preferences.allowWeb) {
        await screenshot(t, 'services');
        await tap(t, '高德地图');
        expect(find.byType(TextField), findsOneWidget);
        await screenshot(t, 'key');
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      await tap(t, '澜城 · 模拟导航');
      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      await tap(t, '深色');
      await tap(t, '导航个性化');
      expect(find.text('导航个性化'), findsOneWidget);
      await screenshot(t, 'personalize');
    },
  );

  test('native trip rejects stale updates and emits arrival once', () {
    final routes = DriveRoute.plan(kHome, places.first.point);
    expect(routes.first.meters, 8600);
    final initial = Journey.start(1, routes.first);
    final reroute = initial.send(ActionId.reroute);
    expect(reroute.cancel, isTrue);
    expect(reroute.send(ActionId.success, version: 1).phase, Phase.rerouting);
    final arrived = reroute
        .send(ActionId.success)
        .send(ActionId.tick, seconds: 6000);
    expect(arrived.phase, Phase.arrived);
    expect(arrived.speech, isNotNull);
    expect(arrived.send(ActionId.tick).speech, isNull);
  });
}
