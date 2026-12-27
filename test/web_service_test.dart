import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openmap/preferences.dart';
import 'package:openmap/web_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Profile fixture(Provider provider) => Profile(
  provider,
  'https://relay.invalid',
  'x' * 32,
  {'map', 'search', 'plan'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'relay origins must be HTTPS without URL credentials or query parameters',
    () {
      for (final bad in [
        'https://usr:pass@relay.invalid',
        'http://relay.invalid',
        'https://relay.invalid?token',
        'file:///example',
        'https://host/#path',
      ]) {
        expect(Profile.validUrl(bad), isFalse);
      }
      expect(Profile.validUrl('https://relay.invalid:8080/maps'), isTrue);
    },
  );

  for (final provider in Provider.values) {
    test(
      'three independent probes use the same provider, order and credentials for ${provider.name}',
      () async {
        var count = 0;
        final config = fixture(provider);
        final service = WebService(
          config,
          client: () => MockClient((request) async {
            count++;
            expect(request.url.origin, config.url);
            expect(request.url.path, startsWith('/v1/${provider.name}/'));
            expect(request.method, 'POST');
            expect(request.headers['Authorization'], 'Bearer ${config.token}');
            expect(request.followRedirects, isFalse);
            expect(request.body, isNot(contains(config.token)));
            final fields = jsonDecode(request.body);
            final payload = switch (request.url.pathSegments.last) {
              'map' => {
                'image': base64Encode([0, 1, 2]),
              },
              'search' => {
                'places': [
                  {
                    'name': fields['query'],
                    'address': fields['city'],
                    'lng': 116.1,
                    'lat': 39.7,
                  },
                ],
              },
              'route' => {
                'routes': [
                  {
                    'meters': 600,
                    'seconds': 120,
                    'steps': ['向北行驶'],
                    'points': [
                      [116, 39],
                      [116, 40],
                    ],
                  },
                ],
              },
              _ => throw StateError('unexpected request'),
            };
            for (final field in ['point', 'from', 'to']) {
              if (fields[field] == null) continue;
              expect(fields[field]['crs'], provider.crs);
              expect(fields[field]['service'], provider.name);
              expect(fields[field]['lng'], greaterThan(fields[field]['lat']));
            }
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'service': provider.name,
                  'crs': provider.crs,
                  ...payload,
                }),
              ),
              200,
            );
          }),
        );
        await Future.wait(['search', 'plan', 'map'].map(service.probe));
        expect(count, 3);
      },
    );
  }

  test(
    'mixed source or coordinate system and remote quota error are rejected',
    () async {
      final config = fixture(Provider.amap);
      var count = 0;
      final service = WebService(
        config,
        client: () => MockClient((request) async {
          count++;
          if (count == 1) {
            return http.Response(
              '{"service":"amap","crs":"BD-09","places":[]}',
              200,
            );
          }
          return http.Response('{"error":"quota"}', 429);
        }),
      );
      final other = WebService(fixture(Provider.baidu));
      final mismatch = isA<ServiceError>().having(
        (e) => e.code,
        'code',
        'mismatch',
      );
      await expectLater(
        service.plan(other.sample, service.sample),
        throwsA(mismatch),
      );
      expect(count, 0);
      await expectLater(service.probe('search'), throwsA(mismatch));
      await expectLater(
        service.probe('search'),
        throwsA(isA<ServiceError>().having((e) => e.code, 'code', 'quota')),
      );
    },
  );

  test(
    'saved services switch ten times and deletion survives relaunch',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('openmap/media'),
            (call) async => null,
          );
      final store = await SharedPreferences.getInstance();
      Future<Preferences> restart() async {
        final prefs = Preferences(store);
        await prefs.load();
        return prefs;
      }

      final settings = await restart();
      await settings.save(fixture(Provider.amap));
      await settings.save(fixture(Provider.baidu));
      for (var i = 0; i < 10; i++) {
        final source = Provider.values[i % 2];
        await settings.select(settings.profiles[source]);
        expect((await restart()).current?.source, source);
      }
      expect(store.getKeys(), unorderedEquals(['current', 'started']));
      await settings.remove(Provider.baidu);
      final loaded = await restart();
      expect(loaded.current, isNull);
      expect(loaded.profiles.keys, [Provider.amap]);
      await loaded.reset();
      expect((await restart()).profiles, isEmpty);
      expect(store.getKeys(), isEmpty);
    },
    skip: !Preferences.allowWeb,
  );
}
