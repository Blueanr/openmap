import 'dart:math' as math;

/// An entire Web API step in the provider's [longitude, latitude] coordinates.
/// Never supply simplified preview geometry or mix coordinate systems.
class RouteLeg {
  const RouteLeg(this.instruction, this.points);
  final String instruction;
  final List<List<num>> points;
}

class Progress {
  const Progress({
    required this.lng,
    required this.lat,
    required this.bearing,
    required this.remaining,
    required this.fraction,
    required this.legIndex,
    required this.toNext,
    required this.instruction,
    this.action = '',
    this.announcement,
    this.offRoute = false,
    this.uncertain = false,
    this.arrived = false,
  });

  final double lng, lat, bearing;
  final double remaining, fraction;
  final int legIndex;

  /// Along-route distance in metres to the end of the current provider step.
  final double toNext;

  /// The next manoeuvre, or the original step description when ambiguous.
  /// Only [action] is suitable for choosing a specific turn arrow.
  final String instruction, action;
  final String? announcement;
  final bool offRoute, arrived, uncertain;
}

const _metres = math.pi * 6371008.8 / 180;

bool _valid(double x, double y) => x.abs() <= 180 && y.abs() <= 85;

double _distance(double x, double y, double u, double v) {
  final dx = (x - u) * math.cos((y + v) * math.pi / 360);
  final dy = y - v;
  return math.sqrt(dx * dx + dy * dy) * _metres;
}

class _Edge {
  _Edge(this.x, this.y, this.u, this.v, this.start, this.leg) {
    scale = math.cos((y + v) * math.pi / 360) * _metres;
    dx = (u - x) * scale;
    dy = (v - y) * _metres;
    length = math.sqrt(dx * dx + dy * dy);
    bearing = (math.atan2(dx, dy) * 180 / math.pi) % 360;
  }

  final double x, y, u, v, start;
  final int leg;
  late final double dx, dy, scale, length, bearing;
  double get end => start + length;
}

class _Match {
  const _Match(this.at, this.error, this.against);
  final double at, error;
  final bool against;
}

// A leading "右转，沿 A 路行驶…" may already be behind us. Only count down
// an explicit trailing manoeuvre. Keep the complete original text otherwise.
final _travel = RegExp(r'(?:行驶|直行|行进)\s*\d+(?:\.\d+)?\s*(?:公里|千米|米)');
final _punctuation = RegExp(r'^[，,。；;、\s]*(?:后|然后)?[，,。；;、\s]*');
final _turn = RegExp(
  r'^(?:请)?(?:向?[左右](?:转|前方|后方|侧|拐)|靠[左右]|直行|掉头|调头|进入|驶入|驶出|上匝道|下匝道|从环岛)',
);
final _otherDistance = RegExp(r'\d+\s*(?:米|公里|千米)');

String _manoeuvre(String text) {
  final matches = _travel.allMatches(text);
  if (matches.length > 1) return '';
  final suffix = matches.isEmpty
      ? text
      : text.substring(matches.first.end).replaceFirst(_punctuation, '');
  if (!_turn.hasMatch(suffix) || _otherDistance.hasMatch(suffix)) return '';
  return suffix;
}

/// Foreground matching against a fixed route. Create a new instance for every
/// reroute. The caller handles conversion, wall-clock staleness and permissions.
class RouteTracker {
  RouteTracker(List<RouteLeg> legs) {
    usable = _build(legs);
    if (!usable) {
      _edges.clear();
      _ends.clear();
    }
  }

  late final bool usable;
  final _edges = <_Edge>[];
  final _ends = <double>[];
  final _instructions = <String>[], _actions = <String>[];
  double _distanceAlong = 0;
  double get length => _ends.isEmpty ? 0 : _ends.last;

  // Store progress, not a trace. The last successful match bounds the search
  // so crossings, flyovers and return legs cannot cause large forward jumps.
  DateTime? _lastTime, _matchedAt, _outsideSince, _nearSince;
  int _misses = 0, _spokenLeg = -1, _spokenBand = -1;
  double? _bearing;
  Progress? _finished;

  /// Drop pending arrival/deviation evidence on a GPS outage. Keep the
  /// matched route position and utterance state until a fresh fix arrives.
  void signalLost() {
    _nearSince = _outsideSince = null;
    _misses = 0;
  }

  bool _build(List<RouteLeg> legs) {
    if (legs.isEmpty) return false;
    var along = 0.0;
    var points = 0;
    double? x, y;
    for (final (index, leg) in legs.indexed) {
      final instruction = leg.instruction.trim();
      if (instruction.isEmpty || leg.points.length < 2) return false;
      final start = along;
      for (final (i, pair) in leg.points.indexed) {
        if (++points > 100000 || pair.length != 2) return false;
        final u = pair[0].toDouble(), v = pair[1].toDouble();
        if (!_valid(u, v)) return false;
        if (x != null && y != null) {
          final edge = _Edge(x, y, u, v, along, index);
          // Tolerate step-boundary rounding but never bridge disconnected legs.
          if (edge.length > (i == 0 ? 12 : 5000)) return false;
          if (edge.length >= 0.01) {
            _edges.add(edge);
            along = edge.end;
          }
        }
        x = u;
        y = v;
      }
      if (along == start) return false;
      _ends.add(along);
      _instructions.add(instruction);
      _actions.add(_manoeuvre(instruction));
    }
    return along > 1;
  }

  int _firstEdge(double distance) {
    var low = 0, high = _edges.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_edges[mid].end <= distance) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  _Match? _match(
    double lng,
    double lat,
    double accuracy,
    double elapsed,
    double? heading,
    double? speed,
  ) {
    final locked = _matchedAt != null;
    final tolerance = math.max(15.0, accuracy * 1.5);
    final min = locked ? _distanceAlong - tolerance : 0.0;
    final origin = _edges.first;
    // A circular journey can end on top of its starting point. Initial
    // approach bearing must not place us on the return leg before departure.
    final nearOrigin =
        !locked &&
        length > 100 &&
        _distance(lng, lat, origin.x, origin.y) <= 50;
    final max = locked
        ? _distanceAlong + 70 * elapsed + tolerance + 10
        : nearOrigin
        ? math.min(length / 2, 120.0)
        : length;
    final predicted = _distanceAlong + (speed ?? 0) * elapsed;
    _Match? best;
    var bestCost = double.infinity;
    for (var i = _firstEdge(min); i < _edges.length; i++) {
      final e = _edges[i];
      if (e.start > max) break;
      // Orthogonal projection onto a short segment in its local metric frame.
      final x = (lng - e.x) * e.scale, y = (lat - e.y) * _metres;
      final t = ((x * e.dx + y * e.dy) / (e.length * e.length)).clamp(0.0, 1.0);
      final at = e.start + e.length * t;
      if (at < min || at > max) continue;
      final dx = x - t * e.dx, dy = y - t * e.dy;
      final error = math.sqrt(dx * dx + dy * dy);
      final angle = heading == null
          ? 0.0
          : ((heading - e.bearing + 180) % 360 - 180).abs();
      final bias = locked
          ? math.min(25.0, (at - predicted).abs() * 0.16)
          : math.min(8.0, at * 0.02);
      final cost = error + angle / 9 + bias;
      if (cost < bestCost) {
        bestCost = cost;
        best = _Match(at, error, angle > 135 && (speed ?? 0) >= 5);
      }
    }
    return best;
  }

  Progress update(
    double lng,
    double lat, {
    required double accuracy,
    required DateTime time,
    double? bearing,
    double? speed,
  }) {
    if (_finished case final end?) return end;
    if (!usable || (_lastTime != null && !time.isAfter(_lastTime!))) {
      return _waiting(lng, lat);
    }
    final gap = _lastTime != null && time.difference(_lastTime!).inSeconds > 8;
    _lastTime = time;
    final weak =
        !_valid(lng, lat) ||
        !accuracy.isFinite ||
        accuracy <= 0 ||
        accuracy > 40 ||
        (speed ?? 0) > 75;
    if (gap || weak) signalLost();
    if (weak) return _waiting(lng, lat);
    if (speed != null && (!speed.isFinite || speed < 0)) speed = null;
    final heading =
        bearing != null &&
            bearing.isFinite &&
            bearing >= 0 &&
            bearing <= 360 &&
            (speed ?? 0) >= 2
        ? bearing % 360
        : null;
    final elapsed = _matchedAt == null
        ? 0.0
        : time.difference(_matchedAt!).inMilliseconds / 1000;
    final match = _match(lng, lat, accuracy, elapsed, heading, speed);
    if (match == null ||
        match.against ||
        match.error > math.max(30, accuracy * 1.5)) {
      _nearSince = null;
      _outsideSince ??= time;
      _misses++;
      final confirmed =
          _misses >= 3 &&
          time.difference(_outsideSince!).inMilliseconds >= 1500;
      return _waiting(lng, lat, offRoute: confirmed);
    }
    _misses = 0;
    _outsideSince = null;
    _matchedAt = time;
    _distanceAlong = math.max(_distanceAlong, match.at);
    final edge = _edges[_firstEdge(_distanceAlong)];
    final t = ((_distanceAlong - edge.start) / edge.length).clamp(0.0, 1.0);
    final snappedX = edge.x + (edge.u - edge.x) * t;
    final snappedY = edge.y + (edge.v - edge.y) * t;
    _bearing = heading ?? ((speed ?? 2) < 2 ? _bearing : null) ?? edge.bearing;
    final remaining = length - _distanceAlong;
    final next = _ends[edge.leg] - _distanceAlong;
    final radius = math.min(20, length / 4);
    final last = _edges.last;
    if (remaining <= radius &&
        _distance(lng, lat, last.u, last.v) <= radius &&
        accuracy <= 20 &&
        (speed ?? 0) <= 8) {
      _nearSince ??= time;
      if (time.difference(_nearSince!).inMilliseconds >= 800) {
        return _finished = Progress(
          lng: snappedX,
          lat: snappedY,
          bearing: _bearing!,
          remaining: 0,
          fraction: 1,
          legIndex: last.leg,
          toNext: 0,
          instruction: '已到达路线终点附近',
          arrived: true,
        );
      }
    } else {
      _nearSince = null;
    }
    final leg = edge.leg;
    final finalLeg = leg == _ends.length - 1;
    final action = finalLeg ? '' : _actions[leg];
    final instruction = action.isNotEmpty
        ? action
        : finalLeg && remaining < 80
        ? '接近路线终点'
        : _instructions[leg];
    return Progress(
      lng: snappedX,
      lat: snappedY,
      bearing: _bearing!,
      remaining: remaining,
      fraction: _distanceAlong / length,
      legIndex: leg,
      toNext: next,
      instruction: instruction,
      action: action,
      announcement: _cue(leg, next, action, finalLeg),
    );
  }

  Progress _waiting(double lng, double lat, {bool offRoute = false}) {
    final valid = _valid(lng, lat);
    return Progress(
      lng: valid ? lng : 0,
      lat: valid ? lat : 0,
      bearing: _bearing ?? 0,
      remaining: length - _distanceAlong,
      fraction: usable ? _distanceAlong / length : 0,
      legIndex: usable ? _edges[_firstEdge(_distanceAlong)].leg : 0,
      toNext: 0,
      instruction: '',
      uncertain: !offRoute,
      offRoute: offRoute,
    );
  }

  String? _cue(int leg, double metres, String action, bool last) {
    final start = leg == 0 ? 0 : _ends[leg - 1];
    if (leg != _spokenLeg) {
      _spokenLeg = leg;
      _spokenBand = -1;
      if (!last && action.isEmpty && _distanceAlong - start < 12) {
        return _instructions[leg];
      }
    }
    if (!last && action.isEmpty) return null;
    final band = metres <= 25
        ? 2
        : metres <= 80
        ? 1
        : metres <= 300
        ? 0
        : -1;
    if (band <= _spokenBand || metres < 5) return null;
    _spokenBand = band;
    final rounded = (metres / 5).round() * 5;
    final cue = last ? '接近路线终点' : action;
    return '前方约$rounded米，$cue';
  }
}
