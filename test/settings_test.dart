import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/design.dart';
import 'package:openmap/preferences.dart';
import 'package:openmap/settings.dart';
import 'package:openmap/web_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Probe extends WebService {
  _Probe(super.config, this.run);
  final Future<void> Function(String) run;
  bool cancelled = false;
  @override
  Future<void> probe(String feature) => run(feature);
  @override
  void cancel() => cancelled = true;
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      finder,
      160,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('openmap/media');
  late Preferences prefs;
  final calls = <String>[];
  late Future<void> Function(String) run;
  late _Probe lastProbe;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    prefs = Preferences(await SharedPreferences.getInstance());
    calls.clear();
    run = (feature) async => calls.add(feature);
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> open(WidgetTester t, {bool compact = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = compact ? const Size(320, 640) : const Size(390, 920);
    if (compact) t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      MaterialApp(
        theme: appTheme(compact ? Brightness.dark : Brightness.light),
        home: ServicesPage(
          prefs,
          createService: (config) => lastProbe = _Probe(config, run),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  for (final source in Provider.values) {
    testWidgets(
      '${source.name} takes a single private key field with explicit consent',
      (t) async {
        await open(t, compact: source == Provider.baidu);
        await _tap(t, find.text(source.label));
        final field = t.widget<TextField>(find.byType(TextField));
        expect(
          field.decoration!.labelText,
          source == Provider.amap ? 'Web 服务 Key' : '服务端 AK',
        );
        expect(field.obscureText, isTrue);
        expect(field.enableIMEPersonalizedLearning, isFalse);
        expect(field.autofillHints, isNull);
        expect(field.enableSuggestions, isFalse);
        expect(field.autocorrect, isFalse);
        expect(find.textContaining('当前视口的地图瓦片和字形'), findsOneWidget);
        expect(find.textContaining('OpenStreetMap'), findsOneWidget);
        for (final word in ['令牌', '部署', '服务地址', '个人服务', 'OPENMAP_TOKEN']) {
          expect(find.textContaining(word), findsNothing);
        }
        await t.enterText(find.byType(TextField), '  ${'a' * 32}  ');
        await t.pumpAndSettle();
        await _tap(t, find.text('检测服务'));
        expect(calls, isEmpty);
        await _tap(t, find.byType(Checkbox));
        await _tap(t, find.text('检测服务'));
        expect(calls, unorderedEquals(['locate', 'search', 'plan']));
        expect(lastProbe.config.source, source);
        expect(lastProbe.config.apiKey, 'a' * 32);
        expect(prefs.current, isNull);
        await t.scrollUntilVisible(
          find.text('启用服务'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await _tap(t, find.text('启用服务'));
        expect(prefs.current?.source, source);
        expect(prefs.current?.enabled, {'map', 'locate', 'search', 'plan'});
        expect(prefs.needsVectorConsent(source), isFalse);
        expect(find.textContaining('••••aaaa'), findsOneWidget);
        expect(find.textContaining('矢量地图'), findsWidgets);
        expect(find.textContaining('a' * 32), findsNothing);
      },
      skip: !Preferences.allowWeb,
    );
  }

  testWidgets(
    'recheck uses the stored key without autofill and failed replacement keeps it',
    (t) async {
      final original = Profile(Provider.amap, 'a' * 32, {'map', 'plan'});
      await prefs.save(original, vectorConsent: true);
      await open(t);
      await _tap(t, find.text('编辑与重检'));
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('重新检测'));
      expect(lastProbe.config.apiKey, original.apiKey);
      expect(prefs.current?.enabled, {'map', 'plan'});
      run = (_) async {
        throw const ServiceError('auth');
      };
      await t.enterText(find.byType(TextField), 'b' * 32);
      await t.pumpAndSettle();
      await _tap(t, find.text('检测服务'));
      expect(lastProbe.config.apiKey, 'b' * 32);
      expect(find.textContaining('原密钥及功能保持不变'), findsOneWidget);
      expect(find.text('启用服务'), findsNothing);
      expect(prefs.current, original);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.byTooltip('删除密钥并撤回同意'));
      await _tap(t, find.text('删除'));
      expect(prefs.current, isNull);
      expect(prefs.profiles, isEmpty);
    },
    skip: !Preferences.allowWeb,
  );

  testWidgets(
    'cancellation ignores late probes and a retry enables only working features',
    (t) async {
      final pending = Completer<void>();
      run = (_) => pending.future;
      await open(t);
      await _tap(t, find.text('高德地图'));
      await t.enterText(find.byType(TextField), 'a' * 32);
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('检测服务'));
      await _tap(t, find.text('取消检测'));
      expect(lastProbe.cancelled, isTrue);
      run = (feature) async {
        if (feature != 'search') throw const ServiceError('permission');
      };
      await _tap(t, find.text('检测服务'));
      pending.complete();
      await t.pumpAndSettle();
      await _tap(t, find.text('仅启用可用功能'));
      expect(prefs.current?.enabled, {'map', 'search'});
    },
    skip: !Preferences.allowWeb,
  );

  testWidgets(
    'old profiles require fresh consent, keep the key out of the input and do not probe the map',
    (t) async {
      final old = Profile(Provider.amap, 'legacy-direct-key', {
        'map',
        'search',
        'plan',
      });
      final record = jsonEncode(old.encode());
      await Preferences.vault.write(key: 'amap', value: record);
      await prefs.store.setString('current', 'amap');
      await prefs.store.setBool('started', true);
      await prefs.load();
      await open(t);
      expect(prefs.current, isNull);
      expect(find.textContaining('待重新确认'), findsOneWidget);
      await _tap(t, find.text(Provider.amap.label));
      expect(find.textContaining('已保留旧版密钥'), findsOneWidget);
      expect(find.textContaining(old.apiKey), findsNothing);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      await _tap(t, find.text('重新检测'));
      expect(calls, isEmpty);
      expect(prefs.current, isNull);
      expect(await Preferences.vault.read(key: 'amap'), record);
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('重新检测'));
      expect(calls, unorderedEquals(['locate', 'search', 'plan']));
      expect(lastProbe.config.apiKey, old.apiKey);
      expect(await Preferences.vault.read(key: 'amap'), record);
      expect(prefs.current, isNull);
      await _tap(t, find.text('启用服务'));
      final saved = jsonDecode((await Preferences.vault.read(key: 'amap'))!);
      expect(saved['vectorConsent'], isTrue);
      expect(prefs.current?.enabled, {'map', 'locate', 'search', 'plan'});
      expect(prefs.current?.apiKey, old.apiKey);
      await prefs.load();
      expect(prefs.current?.apiKey, old.apiKey);
      expect(prefs.needsVectorConsent(Provider.amap), isFalse);
    },
    skip: !Preferences.allowWeb,
  );

  testWidgets(
    'data and permissions discloses the tile host and per-trip location choice',
    (t) async {
      await t.pumpWidget(MaterialApp(home: SettingsPage(prefs)));
      await _tap(t, find.text('数据与权限'));
      expect(find.textContaining('OpenStreetMap'), findsOneWidget);
      expect(find.textContaining('OpenFreeMap'), findsOneWidget);
      expect(find.textContaining('普通定位仅在前台'), findsOneWidget);
      expect(find.textContaining('每次出发时单独同意'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );
}
