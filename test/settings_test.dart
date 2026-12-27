import 'dart:async';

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
        for (final word in ['令牌', '部署', '服务地址', '个人服务', 'OPENMAP_TOKEN']) {
          expect(find.textContaining(word), findsNothing);
        }
        await t.enterText(find.byType(TextField), '  ${'a' * 32}  ');
        await t.pumpAndSettle();
        await _tap(t, find.text('检测服务'));
        expect(calls, isEmpty);
        await _tap(t, find.byType(Checkbox));
        await _tap(t, find.text('检测服务'));
        expect(calls, unorderedEquals(['map', 'search', 'plan']));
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
        expect(find.textContaining('••••aaaa'), findsOneWidget);
        expect(find.textContaining('a' * 32), findsNothing);
      },
      skip: !Preferences.allowWeb,
    );
  }

  testWidgets(
    'recheck uses the stored key without autofill and failed replacement keeps it',
    (t) async {
      final original = Profile(Provider.amap, 'a' * 32, {'plan'});
      await prefs.save(original);
      await open(t);
      await _tap(t, find.text('编辑与重检'));
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('重新检测'));
      expect(lastProbe.config.apiKey, original.apiKey);
      expect(prefs.current?.enabled, {'plan'});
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
      expect(prefs.current?.enabled, {'search'});
    },
    skip: !Preferences.allowWeb,
  );
}
