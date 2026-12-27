import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/preferences.dart';
import 'package:openmap/web_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Profile fixture(Provider provider) => Profile(
  provider,
  'fixture-only-${provider.name}',
  {'map', 'search', 'plan'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('openmap/media'),
          (call) async => null,
        );
    store = await SharedPreferences.getInstance();
  });

  Future<Preferences> restart() async {
    final prefs = Preferences(store);
    await prefs.load();
    return prefs;
  }

  group('personal Web keys', () {
    test('switch ten times, keep secrets out of ordinary preferences and erase on request', () async {
      final settings = await restart();
      await settings.save(fixture(Provider.amap));
      await settings.save(fixture(Provider.baidu));
      for (var i = 0; i < 10; i++) {
        final source = Provider.values[i % 2];
        await settings.select(settings.profiles[source]);
        final current = (await restart()).current!;
        expect(current.source, source);
        expect(current.apiKey, fixture(source).apiKey);
        expect(
          current.maskedKey,
          '••••${current.apiKey.substring(current.apiKey.length - 4)}',
        );
      }
      expect(store.getKeys(), unorderedEquals(['current', 'started']));
      expect(store.getString('current'), 'baidu');
      await settings.remove(Provider.baidu);
      final loaded = await restart();
      expect(loaded.current, isNull);
      expect(loaded.profiles.keys, [Provider.amap]);
      await loaded.reset();
      expect(await Preferences.vault.readAll(), isEmpty);
      expect((await restart()).profiles, isEmpty);
      expect(store.getKeys(), isEmpty);
    });

    test('upgrading never reuses the former token, even if it looks like an API key', () async {
      await store.setString('current', 'amap');
      await store.setBool('started', true);
      await store.setString('theme', 'dark');
      await Preferences.vault.write(
        key: 'amap',
        value: jsonEncode({
          'source': 'amap',
          'url': 'https://old.invalid',
          'token': 'x' * 32,
          'enabled': ['map', 'search', 'plan'],
        }),
      );
      await Preferences.vault.write(
        key: 'baidu',
        value: jsonEncode(fixture(Provider.baidu).encode()),
      );
      final upgraded = await restart();
      expect(upgraded.legacyRemoved, isTrue);
      expect(upgraded.storageError, isFalse);
      expect(upgraded.current, isNull);
      expect(upgraded.started, isFalse);
      expect(upgraded.theme.name, 'dark');
      expect(upgraded.profiles.keys, [Provider.baidu]);
      expect(await Preferences.vault.read(key: 'amap'), isNull);
      expect(store.getString('current'), isNull);
      expect((await restart()).legacyRemoved, isFalse);
    });

    test('refuses a mismatched source and damaged records without selecting a fallback', () async {
      await store.setString('current', 'amap');
      await store.setBool('started', true);
      await Preferences.vault.write(
        key: 'amap',
        value: jsonEncode(fixture(Provider.baidu).encode()),
      );
      await Preferences.vault.write(key: 'baidu', value: '{');
      final prefs = await restart();
      expect(prefs.profiles, isEmpty);
      expect(prefs.current, isNull);
      expect(prefs.started, isFalse);
      expect(prefs.storageError, isTrue);
    });

    test(
      'rejects empty capabilities before replacing an existing profile',
      () async {
        final prefs = await restart();
        await prefs.save(fixture(Provider.amap));
        await expectLater(
          prefs.save(Profile(Provider.amap, 'replacement', {})),
          throwsA(isA<ServiceError>()),
        );
        expect(
          (await restart()).current?.apiKey,
          fixture(Provider.amap).apiKey,
        );
      },
    );
  }, skip: !Preferences.allowWeb);

  test('demo build never exposes a saved direct key', () async {
    await store.setString('current', 'amap');
    await Preferences.vault.write(
      key: 'amap',
      value: jsonEncode(fixture(Provider.amap).encode()),
    );
    final prefs = await restart();
    expect(prefs.current, isNull);
    expect(prefs.profiles, isEmpty);
    await expectLater(
      prefs.save(fixture(Provider.baidu)),
      throwsA(isA<ServiceError>()),
    );
    await prefs.reset();
    expect(await Preferences.vault.readAll(), isEmpty);
  }, skip: Preferences.allowWeb);
}
