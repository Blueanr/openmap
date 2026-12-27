import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/route_tracker.dart';

// A short synthetic route in local metric coordinates, not recorded GPS data.
List<double> p(double east, [double north = 0]) => [
  113 + east / 96297.76,
  30 + north / 111195.08,
];

RouteTracker trip([String instruction = '沿测试路行驶400米，右转进入示例路']) => RouteTracker([
  RouteLeg(instruction, [p(0), p(180), p(180), p(400)]),
  RouteLeg('沿示例路行驶200米到达目的地', [p(400), p(400, -200)]),
]);

Progress fix(
  RouteTracker tracker,
  int seconds,
  double east, {
  double north = 0,
  double accuracy = 5,
  double? bearing,
  double? speed,
}) {
  final coords = p(east, north);
  return tracker.update(
    coords.first,
    coords.last,
    accuracy: accuracy,
    time: DateTime.utc(2026, 1, 1).add(Duration(seconds: seconds)),
    bearing: bearing,
    speed: speed,
  );
}

void main() {
  test('the initial heading cannot jump to the end of a closed loop', () {
    final t = RouteTracker([
      RouteLeg('右转', [p(0), p(200)]),
      RouteLeg('返回起点', [p(200), p(0)]),
    ]);
    final facingBack = fix(t, 0, 1, speed: 6, bearing: 270);
    expect(facingBack.arrived, isFalse);
    expect(facingBack.fraction, 0);
    expect(facingBack.uncertain, isTrue);
    expect(fix(t, 1, 3).legIndex, 0);
    expect(fix(t, 2, 5).remaining, closeTo(395, .1));
  });

  test('an outage resets pending arrival without repeating earlier cues', () {
    final t = trip();
    expect(fix(t, 0, 400, north: -187).announcement, isNotNull);
    t.signalLost();
    final gotFix = fix(t, 2, 400, north: -190);
    expect(gotFix.announcement, isNull);
    expect(gotFix.arrived, isFalse);
    expect(fix(t, 3, 400, north: -192).arrived, isTrue);
  });

  test('matches inside a segment, snaps laterally and follows the path', () {
    final t = trip();
    expect(t.usable, isTrue);
    expect(t.length, closeTo(600, .1));
    final start = fix(t, 0, 100, north: 8);
    expect(start.lat, closeTo(30, 1e-7));
    expect(start.lng, closeTo(p(100).first, 1e-7));
    expect(start.bearing, closeTo(90, .01));
    expect(start.toNext, closeTo(300, .1));
    expect(start.remaining, closeTo(500, .1));
    expect(start.fraction, closeTo(1 / 6, .0001));
    expect(start.legIndex, 0);
    expect(start.action, '右转进入示例路');
    final end = fix(t, 30, 405, north: -60);
    expect(end.legIndex, 1);
    expect(end.bearing, closeTo(180, .01));
    expect(end.remaining, closeTo(140, .1));
    expect(end.action, isEmpty);
  });

  test(
    'counts down each spoken distance once without outdated step lengths',
    () {
      final t = trip();
      expect(fix(t, 0, 10).announcement, isNull);
      expect(fix(t, 5, 120).announcement, '前方约280米，右转进入示例路');
      expect(fix(t, 6, 130).announcement, isNull);
      expect(fix(t, 10, 336).announcement, '前方约65米，右转进入示例路');
      expect(fix(t, 11, 330).remaining, closeTo(264, .1));
      expect(fix(t, 12, 342).announcement, isNull);
      expect(fix(t, 13, 382).announcement, '前方约20米，右转进入示例路');
      expect(fix(t, 14, 389).announcement, isNull);
      expect(fix(t, 15, 400, north: -20).announcement, contains('路线终点'));
    },
  );

  test('preserves ambiguous text rather than inventing the next turn', () {
    const original = '左转，沿示例路行驶400米';
    final t = trip(original);
    final first = fix(t, 0, 3);
    expect(first.action, isEmpty);
    expect(first.announcement, original);
    final rest = fix(t, 9, 310);
    expect(rest.instruction, original);
    expect(rest.announcement, isNull);
    expect(fix(trip(original), 0, 200).announcement, isNull);
    final complex = trip('沿测试路行驶100米，掉头行驶300米，左转');
    expect(fix(complex, 0, 160).action, isEmpty);
    final named = trip('沿测试路行驶0.4公里后，向右前方行驶进入2号出口');
    expect(fix(named, 0, 130).action, '向右前方行驶进入2号出口');
  });

  test('noisy bearings at low speed do not rotate the vehicle', () {
    final t = trip();
    expect(fix(t, 1, 10, speed: 6, bearing: 87).bearing, 87);
    expect(fix(t, 2, 12, speed: .5, bearing: 292).bearing, 87);
    expect(fix(t, 3, 18, speed: 5, bearing: -1).bearing, 90);
  });

  test('requires repeated misses, then recovers without repeating cues', () {
    final t = trip();
    expect(fix(t, 1, 185).announcement, isNotNull);
    for (final seconds in [2, 3, 4]) {
      final miss = fix(t, seconds, 188, north: 75);
      expect(miss.instruction, isEmpty);
      expect(miss.announcement, isNull);
      expect(miss.uncertain, seconds < 4);
      expect(miss.offRoute, seconds == 4);
      expect(miss.lat, closeTo(p(188, 75).last, 1e-7));
      expect(miss.remaining, closeTo(415, .1));
    }
    final recovered = fix(t, 5, 230);
    expect(recovered.offRoute || recovered.uncertain, isFalse);
    expect(recovered.remaining, closeTo(370, .1));
    expect(recovered.announcement, isNull);
    expect(fix(t, 6, 230, north: 75).uncertain, isTrue);
  });

  test('weak, implausible and repeated fixes cannot trigger rerouting', () {
    final t = trip();
    fix(t, 0, 10);
    expect(fix(t, 1, 400, north: -200).uncertain, isTrue);
    expect(fix(t, 2, 130, north: 100, accuracy: 90).uncertain, isTrue);
    expect(fix(t, 3, 130, north: 100, speed: 160).uncertain, isTrue);
    expect(fix(t, 4, 130, north: 100).uncertain, isTrue);
    expect(fix(t, 4, 130, north: 100).uncertain, isTrue);
    expect(fix(t, 5, 130, north: 100).uncertain, isTrue);
    expect(fix(t, 16, 130, north: 100).uncertain, isTrue);
    expect(fix(t, 15, 400, north: -200).uncertain, isTrue);
    expect(fix(t, 17, 140).remaining, closeTo(460, .1));
  });

  test('wrong-way traffic must be confirmed even on a matching polyline', () {
    final t = trip();
    fix(t, 0, 200);
    for (final i in [1, 2, 3]) {
      final wrong = fix(t, i, 200 - i * 5, speed: 5, bearing: 269);
      expect(wrong.announcement, isNull);
      expect(wrong.offRoute, i == 3);
    }
  });

  test('a return leg next to the outbound one cannot skip the route', () {
    final t = RouteTracker([
      RouteLeg('右转', [p(0), p(900)]),
      RouteLeg('右转', [p(900), p(900, -9)]),
      RouteLeg('返回', [p(900, -9), p(0, -9)]),
    ]);
    expect(fix(t, 0, 10).legIndex, 0);
    for (final i in [1, 2, 3]) {
      final near = fix(t, i, 10, north: -8);
      expect(near.legIndex, 0);
      expect(near.arrived, isFalse);
      expect(near.remaining, greaterThan(1700));
    }
    final returning = fix(t, 90, 830, north: -9, bearing: 270, speed: 10);
    expect(returning.legIndex, 2);
    expect(returning.remaining, closeTo(830, .1));
  });

  test(
    'arrival needs sustained, slow, precise observations of the endpoint',
    () {
      final t = trip();
      fix(t, 0, 10);
      expect(fix(t, 30, 400, north: -191, speed: 18).arrived, isFalse);
      expect(fix(t, 31, 400, north: -195, accuracy: 28).arrived, isFalse);
      expect(fix(t, 32, 400, north: -195).arrived, isFalse);
      expect(fix(t, 33, 423, north: -195).arrived, isFalse);
      expect(fix(t, 34, 400, north: -198).arrived, isFalse);
      final end = fix(t, 35, 400, north: -199);
      expect(end.arrived, isTrue);
      expect(end.remaining, 0);
      expect(end.fraction, 1);
      expect(end.announcement, isNull);
      expect(fix(t, 36, 300), same(end));
    },
  );

  test('broken, missing or invalid geometry disables matching safely', () {
    final first = RouteLeg('到达', [p(0), p(200)]);
    for (final legs in <List<RouteLeg>>[
      [],
      [
        RouteLeg('路线', [p(0), p(0)]),
      ],
      [
        RouteLeg('', [p(0), p(40)]),
      ],
      [
        RouteLeg('不完整', [
          p(0),
          [118],
        ]),
      ],
      [
        RouteLeg('经纬度', [
          p(0),
          [double.nan, 30],
        ]),
      ],
      [
        RouteLeg('超出范围', [
          p(0),
          [181, 30],
        ]),
      ],
      [
        first,
        RouteLeg('缺失连接', [p(300), p(600)]),
      ],
      [first, const RouteLeg('没有点串', [])],
      [
        RouteLeg('过于稀疏', [p(0), p(8000)]),
      ],
    ]) {
      final t = RouteTracker(legs);
      expect(t.usable, isFalse);
      final uncertain = fix(t, 0, 30);
      expect(uncertain.uncertain, isTrue);
      expect(uncertain.fraction, 0);
      expect(uncertain.announcement, isNull);
    }
  });
}
