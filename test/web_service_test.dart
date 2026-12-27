import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openmap/web_service.dart';

const fixtureKey = 'test-user-key-abcd';
Profile fixture(Provider p) =>
    Profile(p, fixtureKey, {'map', 'locate', 'search', 'plan'});
Matcher failure(String code) => throwsA(
  isA<ServiceError>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.toString(), 'message', isNot(contains(fixtureKey))),
);
http.Response payload(Object value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);

WebService mock(Provider source, MockClientHandler handler) =>
    WebService(fixture(source), client: () => MockClient(handler));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'profiles mask their credentials and reject obsolete connection records',
    () {
      for (final invalid in [
        '',
        'short',
        'https://test.invalid',
        'a&secret=xyz',
        ' key123456789',
        'a' * 129,
      ]) {
        expect(Profile.validKey(invalid), isFalse);
      }
      final profile = fixture(Provider.amap);
      expect(profile.maskedKey, '••••abcd');
      expect(profile.toString(), isNot(contains(fixtureKey)));
      expect(Profile.decode(profile.encode()).apiKey, fixtureKey);
      expect(Profile.decode(profile.encode()).enabled, profile.enabled);
      final saved = Profile(Provider.baidu, fixtureKey, {
        'map',
        'plan',
        'search',
      });
      expect(Profile.decode(saved.encode()).enabled, saved.enabled);
      expect(
        () => Profile.decode({
          ...profile.encode(),
          'enabled': ['unrecognized'],
        }),
        throwsFormatException,
      );
      expect(
        () => Profile.decode({...profile.encode(), 'token': 'legacy'}),
        throwsFormatException,
      );
      expect(
        () => Profile.decode({
          'source': 'amap',
          'url': 'https://example.invalid',
          'token': 'legacy',
          'enabled': ['map'],
        }),
        throwsFormatException,
      );
    },
  );
  for (final provider in Provider.values) {
    final amap = provider == Provider.amap;
    final a = WebPlace(provider, 'A', '', 116.32, 39.92);
    final b = WebPlace(provider, 'B', '', 116.42, 39.93);
    final other = amap ? Provider.baidu : Provider.amap;
    final search = amap ? '/v3/place/text' : '/place/v2/search';
    final route = amap ? '/v5/direction/driving' : '/directionlite/v1/driving';
    final convert = amap ? '/v3/assistant/coordinate/convert' : '/geoconv/v2/';
    final converted = amap
        ? {'status': '1', 'locations': '116.427287,39.904983'}
        : {
            'status': 0,
            'result': [
              {'x': 116.433692, 'y': 39.911101},
            ],
          };
    final samples = List.generate(
      110,
      (i) => [116.32 + i / 1000, 39.92 + i % 2 * .01],
    );
    final line = samples.map((p) => p.join(',')).join(';');
    final step = {
      'instruction': '在<b>2 号出口</b>右转',
      amap ? 'polyline' : 'path': line,
    };
    final option = {
      'distance': '400',
      'steps': [step],
      if (amap)
        'cost': {'duration': '60', 'tolls': '0'}
      else ...{
        'duration': 60,
        'toll': 0,
      },
    };
    final driving = amap
        ? {
            'status': '1',
            'route': {'paths': List.filled(4, option)},
          }
        : {
            'status': 0,
            'result': {
              'routes': [option],
            },
          };
    final place = {
      'name': '湖畔书店',
      'address': '湖滨路',
      'location': amap ? '116.32,39.92' : {'lng': 116.32, 'lat': 39.92},
    };
    final locations = amap
        ? {
            'status': '1',
            'pois': [place, {}],
          }
        : {
            'status': 0,
            'results': [place, {}],
          };

    test(
      '${provider.name} sends only its Web key to official HTTPS endpoints',
      () async {
        final requests = <http.Request>[];
        final service = mock(provider, (req) async {
          requests.add(req);
          if (req.url.path == search) return payload(locations);
          if (req.url.path == route) return payload(driving);
          return payload(converted);
        });
        final result = await service.search('北城', '湖畔书店 &key=other');
        expect(result.single.source, provider);
        expect(result.single.name, '湖畔书店');
        expect(result.single.address, '湖滨路');
        expect(result.single.lng, 116.32);
        expect(result.single.lat, 39.92);
        final routes = await service.plan(a, b);
        expect(routes.length, amap ? 3 : 1);
        final first = routes.first;
        expect(first.meters, 400);
        expect(first.seconds, 60);
        expect(first.tolls, 0);
        expect(first.steps, ['在2 号出口右转']);
        expect(first.points, samples);
        expect(first.geometry, same(first.points));
        await service.locate(116.42, 39.90);
        expect(requests.map((r) => r.url.path), [search, route, convert]);
        for (final req in requests) {
          expect(
            req.url.origin,
            amap ? 'https://restapi.amap.com' : 'https://api.map.baidu.com',
          );
          expect(req.url.queryParametersAll[amap ? 'key' : 'ak'], [fixtureKey]);
          expect(
            req.url.queryParameters.containsKey(amap ? 'ak' : 'key'),
            isFalse,
          );
          expect(req.followRedirects, isFalse);
          expect(req.method, 'GET');
          expect(req.headers['Authorization'], isNull);
          expect(req.headers['Cache-Control'], 'no-store');
        }
        final query = requests[0].url.queryParameters;
        expect(query[amap ? 'city' : 'region'], '北城');
        expect(query[amap ? 'citylimit' : 'city_limit'], 'true');
        expect(query[amap ? 'keywords' : 'query'], '湖畔书店 &key=other');
        final plan = requests[1].url.queryParameters;
        expect(plan['steps_info'], amap ? null : '1');
        expect(
          plan['origin'],
          amap ? '116.320000,39.920000' : '39.920000,116.320000',
        );
        expect(
          plan['destination'],
          amap ? '116.420000,39.930000' : '39.930000,116.420000',
        );
        expect(
          plan[amap ? 'show_fields' : 'coord_type'],
          amap ? 'cost,polyline' : 'bd09ll',
        );
        final fix = requests[2].url.queryParameters;
        expect(fix[amap ? 'locations' : 'coords'], '116.420000,39.900000');
      },
    );

    test(
      '${provider.name} refuses invalid parameters before contacting the network',
      () async {
        var calls = 0;
        final service = mock(provider, (req) async {
          calls++;
          return payload({});
        });
        final third = WebPlace(other, 'C', '', 116.35, 39);
        await expectLater(service.search('北城', ' '), failure('invalid'));
        await expectLater(service.plan(a, a), failure('invalid'));
        await expectLater(service.plan(a, third), failure('mismatch'));
        await expectLater(service.plan(third, b), failure('mismatch'));
        await expectLater(service.locate(0, 91), failure('invalid'));
        await expectLater(
          service.plan(a, WebPlace(provider, '', '', double.nan, 20)),
          failure('invalid'),
        );
        expect(calls, 0);
      },
    );

    test(
      '${provider.name} probes only the three Web APIs with public samples',
      () async {
        final requests = <Uri>[];
        final service = mock(provider, (req) async {
          requests.add(req.url);
          if (req.url.path == convert) return payload(converted);
          return payload(req.url.path == search ? locations : driving);
        });
        for (final feature in ['locate', 'search', 'plan']) {
          await service.probe(feature);
        }
        // A local renderer permission must never trigger a platform request.
        await expectLater(service.probe('map'), failure('invalid'));
        expect(requests.map((url) => url.path), [convert, search, route]);
        expect(
          requests.first.queryParameters[amap ? 'locations' : 'coords'],
          '116.421000,39.902300',
        );
        expect(requests[1].queryParameters[amap ? 'keywords' : 'query'], '北京站');
        final broken = mock(
          provider,
          (req) async => payload({'status': amap ? 1 : 0}),
        );
        await expectLater(broken.probe('locate'), failure('conversion'));
        await expectLater(broken.probe('search'), failure('unavailable'));
        await expectLater(broken.probe('plan'), failure('unavailable'));
      },
    );

    test(
      '${provider.name} retains a route summary without step details',
      () async {
        final summary = {...option}..remove('steps');
        final response = amap
            ? {
                'status': '1',
                'route': {
                  'paths': [summary],
                },
              }
            : {
                'status': 0,
                'result': {
                  'routes': [summary],
                },
              };
        final service = mock(provider, (req) async => payload(response));
        final result = (await service.plan(a, b)).first;
        expect(result.seconds, 60);
        expect(result.meters, 400);
        expect(result.steps, isEmpty);
        expect(result.points, isEmpty);
      },
    );

    test(
      '${provider.name} classifies errors inside HTTP 200 responses and hides upstream details',
      () async {
        final errors = amap
            ? {
                10001: 'auth',
                10005: 'ip',
                10007: 'signature',
                10002: 'permission',
                10003: 'quota',
              }
            : {
                3: 'permission',
                5: 'auth',
                9: 'permission',
                200: 'auth',
                2: 'invalid',
                210: 'ip',
                211: 'signature',
                240: 'permission',
                302: 'quota',
              };
        for (final entry in errors.entries) {
          final service = mock(
            provider,
            (req) async => payload({
              if (amap) ...{
                'status': '0',
                'infocode': entry.key.toString(),
              } else
                'status': entry.key,
              'message': req.url.toString(),
            }),
          );
          await expectLater(service.search('测试', '测试'), failure(entry.value));
          await expectLater(service.plan(a, b), failure(entry.value));
        }
      },
    );
  }
  test(
    'malformed JSON and transport failures never expose query keys',
    () async {
      for (final code in ['network', 'unavailable']) {
        final service = mock(Provider.amap, (request) async {
          if (code == 'network') {
            throw http.ClientException('error: ${request.url}', request.url);
          }
          return http.Response(request.url.toString(), 200);
        });
        await expectLater(
          service.probe('search'),
          throwsA(
            isA<ServiceError>()
                .having((e) => e.code, 'code', code)
                .having(
                  (e) => e.toString(),
                  'message',
                  isNot(contains(fixtureKey)),
                ),
          ),
        );
      }
    },
  );
  test('redirect and oversized responses do not trigger retries', () async {
    var calls = 0;
    final service = mock(Provider.baidu, (request) async {
      calls++;
      if (calls == 1) {
        return http.Response(
          '',
          302,
          headers: {'Location': 'https://unrelated.invalid'},
        );
      }
      return http.Response.bytes(Uint8List(4 * 1024 * 1024 + 1), 200);
    });
    await expectLater(service.probe('search'), failure('unavailable'));
    await expectLater(service.probe('plan'), failure('unavailable'));
    await expectLater(service.probe('locate'), failure('unavailable'));
    expect(calls, 3);
  });
  test('a late result after cancellation is discarded', () async {
    final result = Completer<http.Response>();
    final service = mock(Provider.baidu, (request) => result.future);
    final pending = service.probe('search');
    service.cancel();
    result.complete(payload({'status': 0, 'results': []}));
    await expectLater(pending, failure('cancelled'));
  });
  testWidgets('requests time out after eight seconds', (tester) async {
    final service = mock(
      Provider.amap,
      (request) => Completer<http.Response>().future,
    );
    final done = expectLater(service.probe('plan'), failure('timeout'));
    await tester.pump(const Duration(seconds: 8));
    await done;
  });
}
