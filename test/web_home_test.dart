import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/design.dart';
import 'package:openmap/online_map.dart';
import 'package:openmap/web_home.dart';
import 'package:openmap/web_service.dart';

class _Service extends WebService {
  _Service(Set<String> modules, [Provider provider = Provider.amap])
    : super(Profile(provider, 'x' * 32, modules));

  final pending = <Completer<List<WebPlace>>>[];
  final plans = <(WebPlace, WebPlace)>[];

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
            [from.lng + i * .001, from.lat + .01],
            [to.lng, to.lat],
          ],
        }),
    ];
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
  testWidgets('preview opens the interactive vector map', (tester) async {
    final service = _Service({'map'});
    await _open(tester, service);
    await _fill(tester, '112', '22', '用作终点');
    final preview = tester.widget<OnlineMap>(find.byType(OnlineMap));
    expect(preview.preview, isTrue);
    expect(preview.marker?.lng, 112);
    await _tap(tester, find.text('查看大图'));
    expect(tester.widget<OnlineMap>(find.byType(OnlineMap)).preview, isFalse);
    await _tap(tester, find.byTooltip('放大'));
    expect(service.pending, isEmpty);
    expect(service.plans, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'city and address request the standard keyboard with suggestions',
    (tester) async {
      await _open(tester, _Service({'search'}));
      for (final field in [
        find.byType(TextField).first,
        find.byType(TextField).last,
      ]) {
        await tester.showKeyboard(field);
        final args = tester.testTextInput.setClientArgs!;
        expect(args['obscureText'], isFalse);
        expect(args['enableSuggestions'], isTrue);
        expect(args['autocorrect'], isTrue);
        expect(args['inputType']['name'], 'TextInputType.text');
      }
    },
  );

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

      expect(service.pending, isEmpty);
    },
  );

  testWidgets(
    'changing plans updates the vector path without a second search or plan',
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
      OnlineMap view() => tester.widget<OnlineMap>(find.byType(OnlineMap));
      expect(view().path, isEmpty);
      await _tap(tester, find.text('去这里'));
      await _fill(tester, '甲城', '起点', '搜索');
      service.pending.last.complete([
        WebPlace(service.source, '南站', '示例', 115, 21),
      ]);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('南站'));
      await tester.pumpAndSettle();
      expect(view().path[1].first, 115.001);
      await _tap(tester, find.textContaining('方案 2'));
      await tester.pumpAndSettle();
      expect(view().path[1].first, 115.002);
      expect(service.pending, hasLength(2));
      expect(service.plans, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
