import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openmap/device_location.dart';
import 'package:openmap/live_position.dart';
import 'package:openmap/live_trip.dart';
import 'package:openmap/personalization.dart';
import 'package:openmap/web_service.dart';

class _Gps extends DeviceLocation {
  final events = StreamController<GpsFix>.broadcast(sync: true);
  bool awake = false;
  int starts = 0;
  Completer<bool>? pending;
  bool grant = true;
  final requests = <bool>[];
  final summaries = <String>[];

  @override
  Future<bool> background(bool enabled) async {
    requests.add(enabled);
    if (!enabled) return false;
    return await pending?.future ?? grant;
  }

  @override
  Future<void> summary(String text) async => summaries.add(text);

  @override
  Stream<GpsFix> watch() {
    starts++;
    return events.stream;
  }

  @override
  Future<void> setAwake(bool enabled) async => awake = enabled;
}

class _Audio extends MediaPrefs {
  final spoken = <String>[];
  final played = <String>[];
  int stopped = 0;

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  bool hasClip(String event) => ['start', 'arrive'].contains(event);

  @override
  Future<void> playClip(String event) async => played.add(event);

  @override
  Future<void> stop() async => stopped++;
}

// Only the phone and the HTTP transport are fakes. The actual conversion
// request, response decoder, planner, route matcher and trip coordinator run.
class _Replay {
  _Replay(this.tester, this.source, this.width);
  final WidgetTester tester;
  final Provider source;
  final int width;
  final gps = _Gps();
  final audio = _Audio();
  final conversions = <Uri>[], plans = <Uri>[];
  bool get amap => source == Provider.amap;
  Completer<void>? waitingForPlan, waitingForFix;
  bool noQuota = false;
  late LiveTrip trip;
  late DateTime epoch;
  late final profile = Profile(source, 'fixture-web-key', {'map', 'plan'});
  WebService client() => WebService(profile, client: () => MockClient(reply));

  Future<void> init(bool manual, bool background) async {
    final planner = client();
    final origin = WebPlace(source, '起点', '', 113, 30);
    final to = WebPlace(source, '终点', '', 113 + width / 100000, 29.9991);
    final initial = (await planner.plan(origin, to)).single;
    plans.clear();
    trip = LiveTrip(
      position: LivePosition(gps, client()),
      planner: planner,
      destination: to,
      route: initial,
      media: audio,
      manualStart: manual,
      allowBackground: background,
    );
    epoch = DateTime.now().toUtc().subtract(const Duration(seconds: 6));
    trip.start();
  }

  // Use an artificial offset large enough that comparing a raw phone fix with
  // route geometry would put the driver hundreds of metres off course.
  Future<void> sample(
    int seconds,
    int x, {
    int y = 0,
    double accuracy = 4,
  }) async {
    gps.events.add(
      GpsFix(
        lng: 112.995 + x / 100000,
        lat: 29.997 + y / 100000,
        time: epoch.add(Duration(seconds: seconds)),
        accuracy: accuracy,
      ),
    );
    await tester.pump();
  }

  Future<http.Response> reply(http.Request request) async {
    final uri = request.url, query = uri.queryParameters;
    if (uri.path ==
        (amap ? '/v3/assistant/coordinate/convert' : '/geoconv/v2/')) {
      conversions.add(uri);
      await waitingForFix?.future;
      final raw = query[amap ? 'locations' : 'coords']!.split(',');
      final x = double.parse(raw.first) + .005,
          y = double.parse(raw.last) + .003;
      return response(
        amap
            ? {'status': '1', 'locations': '$x,$y'}
            : {
                'status': 0,
                'result': [
                  {'x': x, 'y': y},
                ],
              },
      );
    }
    plans.add(uri);
    await waitingForPlan?.future;
    if (noQuota) return http.Response('', 429);
    String coordinates(String field) {
      final raw = query[field]!.split(',');
      return (amap ? raw : raw.reversed).join(',');
    }

    final origin = coordinates('origin');
    final dest = coordinates('destination');
    final x = dest.split(',').first, y = origin.split(',').last;
    final middle = '$x,$y';
    final road = y == '30.000000' ? '示例路' : '新路线';
    final route = {
      'distance': width + 100,
      if (amap) 'cost': {'duration': '26'} else 'duration': 26,
      'steps': [
        {
          'instruction': '沿测试路行驶$width米，右转进入$road',
          amap ? 'polyline' : 'path': '$origin;$middle',
        },
        {
          'instruction': '沿$road行驶至终点',
          amap ? 'polyline' : 'path': '$middle;$dest',
        },
      ],
    };
    return response(
      amap
          ? {
              'status': '1',
              'route': {
                'paths': [route],
              },
            }
          : {
              'status': 0,
              'result': {
                'routes': [route],
              },
            },
    );
  }

  http.Response response(Object json) =>
      http.Response.bytes(utf8.encode(jsonEncode(json)), 200);
}

void _replay(
  String name,
  Future<void> Function(_Replay) test, {
  Provider source = Provider.amap,
  int width = 120,
  bool manual = false,
  bool background = false,
}) {
  testWidgets(name, (tester) async {
    final r = _Replay(tester, source, width);
    await r.init(manual, background);
    try {
      await test(r);
    } finally {
      if (r.trip.state != TripState.ended) r.trip.dispose();
      await r.gps.events.close();
      r.audio.dispose();
      await tester.pump();
    }
  });
}

void main() {
  _replay('only promote after an accurate fix and end from notification', (
    r,
  ) async {
    expect(r.gps.requests, isEmpty);
    await r.sample(0, 0, accuracy: 110);
    expect(r.gps.requests, isEmpty);
    await r.sample(1, 0);
    expect(r.trip.backgroundActive, isTrue);
    expect(r.gps.summaries.single, contains('右转进入示例路'));
    await r.sample(2, 20);
    expect(r.gps.requests, [true]);
    await r.sample(3, 30, accuracy: 100);
    expect(r.gps.summaries.last, contains('定位信号弱'));
    r.gps.events.addError(const LocationFailure('ended'));
    await r.tester.pump();
    expect(r.trip.state, TripState.ended);
    expect(
      r.gps.awake || r.trip.position.running || r.trip.backgroundActive,
      isFalse,
    );
    expect(r.gps.requests, [true, false]);
    r.trip.start();
    expect(r.gps.starts, 1);
    r.trip.dispose();
  }, background: true);

  _replay(
    'permission refusal keeps foreground guidance without repeated prompts',
    (r) async {
      r.gps.grant = false;
      await r.sample(0, 0);
      await r.sample(1, 10);
      expect(r.trip.state, TripState.guiding);
      expect(r.trip.backgroundMode, BackgroundMode.denied);
      expect(r.gps.requests, [true]);
      expect(r.gps.summaries, isEmpty);
    },
    background: true,
  );

  _replay('late permission response cannot revive a paused trip', (r) async {
    r.gps.pending = Completer<bool>();
    await r.sample(0, 0);
    expect(r.trip.backgroundMode, BackgroundMode.requesting);
    r.trip.pause();
    r.gps.pending!.complete(true);
    await r.tester.pump();
    expect(r.trip.state, TripState.paused);
    expect(r.trip.backgroundActive, isFalse);
    expect(r.gps.requests, [true, false]);
    expect(r.gps.summaries, isEmpty);
  }, background: true);

  for (final provider in Provider.values) {
    _replay(
      '$provider uses converted fixes, speaks once per turn and stops at arrival',
      (r) async {
        r.trip.start();
        expect(r.gps.starts, 1);
        expect(r.gps.awake, isTrue);
        await r.sample(0, 0);
        expect(r.trip.state, TripState.guiding);
        expect(r.trip.marker!.lng, closeTo(113, 1e-7));
        expect(r.trip.marker!.lat, closeTo(30, 1e-7));
        expect(r.trip.fix!.gps.lng, 112.995);
        expect(
          r.conversions.single.host,
          r.amap ? 'restapi.amap.com' : 'api.map.baidu.com',
        );
        expect(r.audio.spoken.single, contains('右转进入示例路'));
        expect(r.audio.played, isEmpty);
        r.trip.toggleMute();
        expect(r.audio.stopped, 1);
        await r.sample(1, 48);
        r.trip.toggleMute();
        await r.sample(2, 90);
        expect(r.audio.spoken, hasLength(1));
        await r.sample(3, 120, y: -5);
        expect(r.trip.progress!.legIndex, 1);
        expect(r.trip.remaining, lessThan(110));
        expect(r.audio.spoken.last, contains('路线终点'));
        await r.sample(4, 120, y: -45);
        await r.sample(5, 120, y: -82);
        expect(r.trip.state, TripState.guiding);
        await r.sample(6, 120, y: -90);
        expect(r.trip.state, TripState.arrived);
        expect(r.gps.requests, isEmpty);
        expect(r.trip.remaining, 0);
        expect(r.trip.seconds, 0);
        expect(r.trip.active, isFalse);
        expect(
          r.trip.position.running || r.gps.awake || r.gps.events.hasListener,
          isFalse,
        );
        await r.sample(7, 120, y: -90);
        expect(r.audio.played, ['arrive']);
        expect(r.conversions, hasLength(7));
        expect(r.plans, isEmpty);
      },
      source: provider,
    );
  }

  _replay(
    'debounces deviations, discards the stale cue and installs a fresh route',
    (r) async {
      await r.sample(0, 0);
      final previous = r.trip.route;
      final pending = r.waitingForPlan = Completer<void>();
      await r.sample(1, 10, y: 80);
      await r.sample(2, 16, y: 80);
      expect(r.trip.state, TripState.weak);
      expect(r.trip.progress, isNull);
      expect(r.audio.stopped, greaterThan(0));
      expect(r.plans, isEmpty);
      await r.sample(3, 20, y: 80);
      expect(r.trip.state, TripState.replan);
      expect(r.plans.single.queryParameters['origin'], '113.000200,30.000800');
      expect(r.audio.spoken.last, contains('偏离路线'));
      await r.sample(4, 30, y: 80);
      pending.complete();
      await r.tester.pump();
      expect(r.trip.state, TripState.guiding);
      expect(r.trip.marker!.lng, closeTo(113.00030, 1e-7));
      expect(r.trip.route, isNot(same(previous)));
      expect(r.trip.status, contains('新路线'));
      expect(r.plans, hasLength(1));
    },
  );

  _replay('an unstable fix cannot start an immediate second reroute', (
    r,
  ) async {
    await r.sample(0, 0);
    for (final i in [1, 2, 3]) {
      await r.sample(i, 10, y: 75);
    }
    expect(r.trip.state, TripState.guiding);
    for (final i in [4, 5, 6]) {
      await r.sample(i, 10, y: -75);
    }
    expect(r.trip.state, TripState.failed);
    expect(r.trip.progress, isNull);
    expect(r.plans, hasLength(1));
    expect(r.gps.awake || r.gps.events.hasListener, isFalse);
  });

  _replay('poor accuracy breaks an otherwise consecutive deviation streak', (
    r,
  ) async {
    await r.sample(0, 0);
    await r.sample(1, 10, y: 75);
    await r.sample(2, 10, y: 75);
    await r.sample(3, 10, y: 75, accuracy: 100);
    await r.sample(4, 10, y: 75);
    expect(r.trip.state, TripState.weak);
    await r.sample(5, 30);
    expect(r.trip.state, TripState.guiding);
    expect(r.plans, isEmpty);
  });

  _replay('quota failure stops the session, with no automatic retries', (
    r,
  ) async {
    await r.sample(0, 0);
    r.noQuota = true;
    for (final i in [1, 2, 3]) {
      await r.sample(i, 10, y: 80);
    }
    expect(r.trip.state, TripState.failed);
    expect(r.trip.status, contains('额度'));
    expect(r.trip.progress, isNull);
    expect(r.trip.marker, isNull);
    expect(r.gps.awake || r.gps.events.hasListener, isFalse);
    await r.sample(4, 20, y: 80);
    expect(r.plans, hasLength(1));
    r.noQuota = false;
    r.trip.start();
    await r.sample(5, 25, y: 80);
    expect(r.trip.state, TripState.guiding);
    expect(r.trip.status, contains('新路线'));
    expect(r.plans, hasLength(2));
  });

  _replay(
    'manual origins and resume both require a fresh, same-provider route',
    (r) async {
      final pending = r.waitingForPlan = Completer<void>();
      await r.sample(0, 1, y: 12);
      expect(r.plans.single.queryParameters['origin'], '30.000120,113.000010');
      expect(r.trip.state, TripState.replan);
      r.trip.pause();
      expect(r.trip.state, TripState.paused);
      expect(r.gps.events.hasListener || r.gps.awake, isFalse);
      pending.complete();
      await r.tester.pump();
      expect(r.trip.state, TripState.paused);
      expect(r.audio.spoken, isEmpty);
      r.trip.start();
      await r.sample(1, 15, y: 31);
      expect(r.trip.state, TripState.guiding);
      expect(r.plans.last.queryParameters['origin'], '30.000310,113.000150');
      expect(r.plans.last.host, 'api.map.baidu.com');
      expect(r.gps.starts, 2);
    },
    manual: true,
    source: Provider.baidu,
  );

  _replay('ending a session quarantines a late drive response', (r) async {
    final pending = r.waitingForPlan = Completer<void>();
    await r.sample(0, 2);
    expect(r.trip.state, TripState.replan);
    r.trip.dispose();
    pending.complete();
    await r.tester.pump();
    expect(r.trip.state, TripState.ended);
    expect(r.audio.spoken, isEmpty);
    expect(r.audio.played, isEmpty);
    expect(r.gps.awake || r.gps.events.hasListener, isFalse);
  }, manual: true);

  _replay('a location outage invalidates the in-flight conversion', (r) async {
    final pending = r.waitingForFix = Completer<void>();
    await r.sample(0, 0);
    await r.sample(1, 1);
    expect(r.conversions, hasLength(1));
    await r.sample(2, 2, accuracy: 130);
    expect(r.trip.state, TripState.weak);
    pending.complete();
    await r.tester.pump();
    expect(r.trip.state, TripState.weak);
    expect(r.audio.spoken, isEmpty);
    await r.sample(3, 0);
    expect(r.trip.state, TripState.guiding);
    expect(r.conversions, hasLength(2));
    await r.tester.pump(const Duration(seconds: 9));
    expect(r.trip.state, TripState.weak);
    expect(r.trip.progress, isNull);
    expect(r.trip.marker, isNull);
    expect(r.audio.stopped, greaterThan(0));
  });

  _replay(
    'stale, inaccurate and repeated fixes do not spend conversion quota',
    (r) async {
      await r.sample(-3, 2);
      await r.sample(0, 8, accuracy: 99);
      expect(r.conversions, isEmpty);
      await r.sample(1, 3);
      await r.sample(1, 15);
      expect(r.conversions, hasLength(1));
      r.gps.events.addError(const LocationFailure('denied'));
      await r.tester.pump();
      expect(r.trip.state, TripState.failed);
      expect(r.trip.settingsNeeded, isTrue);
      expect(r.trip.status, contains('定位权限'));
      expect(r.trip.progress, isNull);
      expect(r.gps.awake || r.gps.events.hasListener, isFalse);
    },
  );

  _replay('a departure clip plays once, ending early never plays arrival', (
    r,
  ) async {
    await r.sample(0, 0);
    await r.sample(1, 10);
    expect(r.audio.spoken, isEmpty);
    expect(r.audio.played, ['start']);
    final pending = r.waitingForFix = Completer<void>();
    await r.sample(2, 102);
    r.trip.dispose();
    pending.complete();
    await r.tester.pump();
    expect(r.trip.state, TripState.ended);
    expect(r.audio.spoken, isEmpty);
    expect(r.audio.played, ['start']);
  }, width: 400);
}
