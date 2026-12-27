import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openmap/web_service.dart';

const _key = 'mock-personal-key';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAMAAAADCAYAAABWKLW/AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAMSURBVBhXY2AgCgAAACcAAWCd1pYAAAAASUVORK5CYII=',
);

http.Response _json(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

Matcher _failure(String code) => throwsA(
  isA<ServiceError>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.toString(), 'message', isNot(contains(_key))),
);

void main() {
  for (final source in Provider.values) {
    final amap = source == Provider.amap;
    final other = amap ? Provider.baidu : Provider.amap;
    final host = amap ? 'restapi.amap.com' : 'api.map.baidu.com';
    final credential = amap ? 'key' : 'ak';
    final pathField = amap ? 'polyline' : 'path';
    final origin = WebPlace(source, 'A', '', 110, 30);
    final target = WebPlace(source, 'B', '', 110.002, 30.001);
    final foreign = WebPlace(other, 'C', '', 110, 30);
    final requests = <http.Request>[];

    WebService service(FutureOr<http.Response> Function(http.Request) respond) {
      return WebService(
        Profile(source, _key, {'map', 'plan'}),
        client: () => MockClient((request) async {
          requests.add(request);
          return respond(request);
        }),
      );
    }

    Map<String, String> query(http.Request request, String endpoint) {
      expect(request.method, 'GET');
      expect(request.url.origin, 'https://$host');
      expect(request.url.path, endpoint);
      expect(request.followRedirects, isFalse);
      expect(request.headers['Cache-Control'], 'no-store');
      expect(request.url.queryParametersAll[credential], [_key]);
      expect(request.url.queryParameters, isNot(contains(amap ? 'ak' : 'key')));
      return request.url.queryParameters;
    }

    http.Response driving(List<Object> steps, {int seconds = 60}) {
      final row = {
        'distance': 320,
        if (amap) 'cost': {'duration': seconds} else 'duration': seconds,
        'steps': steps,
      };
      return _json({
        'status': amap ? '1' : 0,
        amap ? 'route' : 'result': {
          amap ? 'paths' : 'routes': [row],
        },
      });
    }

    group(source.name, () {
      setUp(requests.clear);

      test(
        'converts exactly one WGS-84 fix using the selected Web key',
        () async {
          final api = service(
            (_) => _json(
              amap
                  ? {'status': '1', 'locations': '110.123,30.02'}
                  : {
                      'status': 0,
                      'result': [
                        {'x': 110.123, 'y': 30.02},
                      ],
                    },
            ),
          );
          final fix = await api.locate(110.12345678, 30.01234512);
          final params = query(
            requests.single,
            amap ? '/v3/assistant/coordinate/convert' : '/geoconv/v2/',
          );
          expect(params, {
            credential: _key,
            amap ? 'coordsys' : 'model': amap ? 'gps' : '2',
            amap ? 'locations' : 'coords': '110.123457,30.012345',
            'output': 'json',
          });
          expect(fix.source, source);
          expect(fix.source.crs, amap ? 'GCJ-02' : 'BD-09');
          expect(fix.lng, 110.123);
          expect(fix.lat, 30.02);
        },
      );

      test(
        'rejects missing, multiple, swapped and implausible converted fixes',
        () async {
          final valid = {'x': 110, 'y': 30};
          for (final data in [
            amap ? '' : [],
            amap ? '110,30;110,30' : [valid, valid],
            amap
                ? '30,110'
                : [
                    {'x': 30, 'y': 110},
                  ],
            amap
                ? '110,NaN'
                : [
                    {'x': 110, 'y': 'NaN'},
                  ],
            amap
                ? '111,30'
                : [
                    {'x': 111, 'y': 30},
                  ],
          ]) {
            final api = service(
              (_) => _json({
                'status': amap ? 1 : 0,
                amap ? 'locations' : 'result': data,
              }),
            );
            await expectLater(api.locate(110, 30), _failure('conversion'));
          }
        },
      );

      test('distinguishes platform errors from conversion failures', () async {
        final cases = amap
            ? {10005: 'ip', 10001: 'auth', 10003: 'quota', 20000: 'invalid'}
            : {
                210: 'ip',
                200: 'auth',
                302: 'quota',
                4: 'conversion',
                29: 'conversion',
              };
        for (final entry in cases.entries) {
          final api = service(
            (request) => _json({
              'status': amap ? '0' : entry.key,
              if (amap) 'infocode': entry.key.toString(),
              'message': request.url.toString(),
            }),
          );
          await expectLater(api.locate(110, 30), _failure(entry.value));
        }
        expect(requests, hasLength(cases.length));
      });

      test('a cancelled conversion never replaces the current fix', () async {
        final pending = Completer<http.Response>();
        final api = service((_) => pending.future);
        final fix = api.locate(110, 30);
        api.cancel();
        pending.complete(_json({'status': '0'}));
        await expectLater(fix, _failure('cancelled'));
      });

      test(
        'requests one centered static image with a crossing line and marker',
        () async {
          final api = service((_) => http.Response.bytes(_png, 200));
          final frame = await api.frame(
            origin,
            zoom: 17,
            width: 680,
            height: 810,
            marker: target,
            path: const [
              [109.9, 30],
              [110.1, 30],
            ],
          );
          expect(frame, _png);
          final params = query(
            requests.single,
            amap ? '/v3/staticmap' : '/staticimage/v2',
          );
          expect(params[amap ? 'location' : 'center'], '110.000000,30.000000');
          expect(params['zoom'], '17');
          expect(params['markers'], endsWith('110.002000,30.001000'));
          expect(
            params['paths'],
            endsWith('109.900000,30.000000;110.100000,30.000000'),
          );
          if (amap) {
            expect(params['size'], '680*810');
          } else {
            expect(params['width'], '680');
            expect(params['height'], '810');
            expect(params['coordtype'], 'bd09ll');
            expect(params['pathStyles'], isNotEmpty);
          }
          await api.frame(
            origin,
            zoom: 17,
            width: 680,
            height: 810,
            path: const [
              [112, 30],
              [113, 30],
            ],
          );
          final bare = requests.last.url.queryParameters;
          for (final field in ['paths', 'pathStyles', 'markers']) {
            expect(bare, isNot(contains(field)));
          }
        },
      );

      test(
        'frame rejects non-image responses and preserves quota errors',
        () async {
          final failures = {
            http.Response('unexpected response $_key', 200): 'unavailable',
            http.Response('', 403): 'permission',
            _json({'status': amap ? '1' : 0}): 'unavailable',
            _json({'status': amap ? '0' : 4, if (amap) 'infocode': '10003'}):
                'quota',
          };
          for (final failure in failures.entries) {
            final api = service((_) => failure.key);
            await expectLater(
              api.frame(origin, zoom: 15, width: 720, height: 520),
              _failure(failure.value),
            );
          }
        },
      );

      test(
        'invalid bounds and foreign coordinates never leave the device',
        () async {
          final api = service((_) => http.Response('', 400));
          for (final invalid in [
            () => api.locate(double.nan, 30),
            () => api.locate(110, -91),
            () => api.frame(origin, zoom: 18, width: 10, height: 10),
            () => api.frame(origin, zoom: 15, width: 0, height: 10),
            () => api.frame(origin, zoom: 15, width: 10, height: 1025),
            () => api.frame(
              origin,
              zoom: 15,
              width: 10,
              height: 10,
              path: const [
                [110, 30],
                [181, 30],
              ],
            ),
          ]) {
            await expectLater(invalid(), _failure('invalid'));
          }
          await expectLater(
            api.frame(foreign, zoom: 15, width: 10, height: 10),
            _failure('mismatch'),
          );
          await expectLater(
            api.frame(origin, zoom: 15, width: 10, height: 10, marker: foreign),
            _failure('mismatch'),
          );
          expect(requests, isEmpty);
        },
      );

      test(
        'preview simplification leaves full per-step tracking geometry intact',
        () async {
          final samples = List.generate(
            121,
            (i) => [110 + i / 10000, 30 + i % 2 / 100000],
          );
          String line(int first, int last) => samples
              .sublist(first, last + 1)
              .map((p) => p.join(','))
              .join(';');
          final response = driving([
            {'instruction': '沿<b>甲路</b>行驶后右转', pathField: line(0, 60)},
            {'instruction': '沿乙路到达终点', pathField: line(60, 120)},
          ]);
          final api = service(
            (r) => r.url.path.contains('driving')
                ? response
                : http.Response.bytes(_png, 200),
          );
          final route = (await api.plan(origin, target)).single;
          expect(route.navigable, isTrue);
          expect(route.legs, hasLength(2));
          expect(route.legs.first.instruction, '沿甲路行驶后右转');
          expect(route.legs.first.points, samples.sublist(0, 61));
          expect(route.legs.last.points, samples.sublist(60));
          expect(route.points.length, lessThanOrEqualTo(60));
          expect(route.points.first, samples.first);
          expect(route.points.last, samples.last);
          final full = [...samples.take(61), ...samples.skip(60)];
          expect(route.geometry, full);
          await api.frame(
            origin,
            zoom: 17,
            width: 220,
            height: 350,
            path: route.geometry,
          );
          final path = requests.last.url.queryParameters['paths']!;
          expect(path.split(';').length, lessThanOrEqualTo(60));
          expect(path, isNot(contains('110.012000')));
          expect(route.geometry, full);
          expect(route.navigable, isTrue);
        },
      );

      test(
        'missing details, zero time and disconnected legs disable guidance',
        () async {
          final step = {'instruction': '直行', pathField: '110,30;110.001,30'};
          final next = {
            'instruction': '右转',
            pathField: '110.001,30;110.002,30.001',
          };
          for (final response in [
            driving([]),
            driving([step, next], seconds: 0),
            driving([
              step,
              {...next, 'instruction': '  '},
            ]),
            driving([
              step,
              {'instruction': '右转'},
            ]),
            driving([
              step,
              {...next, pathField: '110.01,30;110.012,30'},
            ]),
            driving([
              step,
              {...next, pathField: '110.001,30;bad;110.002,30.001'},
            ]),
          ]) {
            final api = service((_) => response);
            final route = (await api.plan(origin, target)).single;
            expect(route.meters, 320);
            expect(route.navigable, isFalse);
          }
        },
      );
    });
  }
}
