import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'core.dart' show distanceLabel;
import 'device_location.dart';
import 'live_position.dart';
import 'personalization.dart';
import 'route_tracker.dart';
import 'web_service.dart';

enum BackgroundMode { foreground, waiting, requesting, enabled, denied }

enum TripState {
  locating,
  guiding,
  weak,
  replan,
  paused,
  failed,
  arrived,
  ended,
}

/// Only real, fresh platform-converted fixes can progress this trip.
/// Stopping or changing the route invalidates every pending result.
class LiveTrip extends ChangeNotifier {
  LiveTrip({
    required this.position,
    required this.planner,
    required this.destination,
    required this.route,
    required this.media,
    required bool manualStart,
    this.allowBackground = false,
  }) : _needPlan = manualStart;
  final LivePosition position;
  final WebService planner;
  final WebPlace destination;
  final MediaPrefs media;
  final bool allowBackground;
  BackgroundMode backgroundMode = BackgroundMode.foreground;
  bool get backgroundActive => backgroundMode == BackgroundMode.enabled;
  int _session = 0;
  String? _lastSummary;
  WebRoute route;
  TripState state = TripState.locating;
  String status = '正在获取精确位置';
  bool muted = false, settingsNeeded = false;
  MapFix? fix;
  Progress? progress;
  RouteTracker? _tracker;
  DateTime? _lastPlan;
  bool _needPlan, _began = false;
  int _generation = 0;

  bool get active => switch (state) {
    TripState.locating ||
    TripState.guiding ||
    TripState.weak ||
    TripState.replan => true,
    _ => false,
  };
  WebPlace? get marker {
    final p = progress;
    if (p == null || state != TripState.guiding) return fix?.place;
    return WebPlace(route.source, '我的位置', '', p.lng, p.lat);
  }

  int get remaining => state == TripState.arrived
      ? 0
      : (route.meters * (1 - (progress?.fraction ?? 0))).round();
  int get seconds => state == TripState.arrived
      ? 0
      : (route.seconds * (1 - (progress?.fraction ?? 0))).ceil();

  Future<void> _enableBackground() async {
    final session = _session;
    backgroundMode = BackgroundMode.requesting;
    final granted = await position.device.background(true);
    if (session != _session || !active) return;
    backgroundMode = granted ? BackgroundMode.enabled : BackgroundMode.denied;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (active && backgroundActive) {
      final p = progress;
      final label = p == null
          ? status
          : '${distanceLabel(p.toNext.round())} · $status';
      if (label != _lastSummary) {
        _lastSummary = label;
        unawaited(position.device.summary(label));
      }
    }
    super.notifyListeners();
  }

  void _invalidate() {
    _session++;
    if (backgroundActive || backgroundMode == BackgroundMode.requesting) {
      unawaited(position.device.background(false));
    }
    backgroundMode = BackgroundMode.foreground;
    _lastSummary = null;
    _generation++;
    position.stop();
    planner.cancel();
    unawaited(position.device.setAwake(false));
    unawaited(media.stop());
    progress = null;
    _tracker = null;
    fix = null;
  }

  void start() {
    if (state == TripState.ended ||
        state == TripState.arrived ||
        position.running) {
      return;
    }
    if (planner.source != destination.source ||
        route.source != planner.source ||
        position.service.source != planner.source) {
      _fail(const ServiceError('mismatch'));
      return;
    }
    if (!route.navigable) {
      _fail(const ServiceError('geometry'));
      return;
    }
    state = TripState.locating;
    status = '正在获取精确位置';
    settingsNeeded = false;
    backgroundMode = allowBackground
        ? BackgroundMode.waiting
        : BackgroundMode.foreground;
    _tracker = RouteTracker(route.legs);
    unawaited(position.device.setAwake(true));
    position.start(
      onFix: _update,
      onWeak: (text) {
        _tracker?.signalLost();
        _weak(text);
      },
      onFailure: _fail,
    );
    notifyListeners();
  }

  void _weak(String text) {
    if (!active) return;
    progress = null;
    fix = null;
    if (state == TripState.replan) {
      _generation++;
      planner.cancel();
      _needPlan = true;
    }
    state = TripState.weak;
    status = text;
    unawaited(media.stop());
    notifyListeners();
  }

  void _fail(Object error) {
    _invalidate();
    if (error is LocationFailure && error.code == 'ended') {
      state = TripState.ended;
      status = error.toString();
      settingsNeeded = false;
      notifyListeners();
      return;
    }
    _needPlan = true;
    state = TripState.failed;
    settingsNeeded = error is LocationFailure;
    status = error is LocationFailure || error is ServiceError
        ? error.toString()
        : '服务暂不可用，请重新定位';
    notifyListeners();
  }

  void pause() {
    if (!active) return;
    _invalidate();
    state = TripState.paused;
    _needPlan = true;
    status = '已离开前台，恢复时将重新定位并算路';
    notifyListeners();
  }

  void toggleMute() {
    muted = !muted;
    if (muted) unawaited(media.stop());
    notifyListeners();
  }

  void _update(MapFix next) {
    if (!active) return;
    fix = next;
    if (backgroundMode == BackgroundMode.waiting) {
      unawaited(_enableBackground());
    }
    if (state == TripState.replan) return;
    if (_needPlan || (!_began && _farFromStart(next.place))) {
      unawaited(_reroute(next.place, deviation: false));
      return;
    }
    _match(next);
  }

  bool _farFromStart(WebPlace p) {
    final start = route.geometry.first;
    final y = (p.lat - start.last) * 111320;
    final x = (p.lng - start.first) * 111320 * math.cos(p.lat * math.pi / 180);
    return x * x + y * y > 50 * 50;
  }

  void _match(MapFix next) {
    final gps = next.gps;
    final point = next.place;
    final result = _tracker!.update(
      point.lng,
      point.lat,
      accuracy: gps.accuracy,
      time: gps.time,
      speed: gps.speed,
      bearing: gps.bearing,
    );
    if (result.offRoute) {
      unawaited(_reroute(point, deviation: true));
      return;
    }
    if (result.uncertain) {
      _weak('正在核对当前位置与路线');
      return;
    }
    if (result.arrived) {
      _invalidate();
      state = TripState.arrived;
      status = '已到达目的地附近';
      if (!muted) {
        unawaited(
          media.hasClip('arrive')
              ? media.playClip('arrive')
              : media.speak(status),
        );
      }
      notifyListeners();
      return;
    }
    progress = result;
    state = TripState.guiding;
    status = result.instruction;
    if (!muted) {
      if (result.announcement case final String words) {
        unawaited(media.speak(words));
      } else if (!_began && media.hasClip('start')) {
        unawaited(media.playClip('start'));
      }
    }
    _began = true;
    notifyListeners();
  }

  Future<void> _reroute(WebPlace from, {required bool deviation}) async {
    final now = DateTime.now();
    if (deviation &&
        _lastPlan != null &&
        now.difference(_lastPlan!) < const Duration(seconds: 15)) {
      _fail(const ServiceError('unstable'));
      return;
    }
    _lastPlan = now;
    final generation = ++_generation;
    progress = null;
    state = TripState.replan;
    status = deviation ? '已偏离路线，正在重新规划' : '正在从当前位置规划';
    unawaited(media.stop());
    if (deviation && !muted) unawaited(media.speak(status));
    notifyListeners();
    try {
      final options = await planner.plan(from, destination);
      if (generation != _generation) return;
      if (options.any((r) => r.source != planner.source)) {
        throw const ServiceError('mismatch');
      }
      final selected = options.where((option) => option.navigable).firstOrNull;
      if (selected == null) throw const ServiceError('geometry');
      route = selected;
      _tracker = RouteTracker(selected.legs);
      _needPlan = false;
      state = TripState.locating;
      final current = fix;
      if (current == null ||
          DateTime.now().difference(current.gps.time) >
              const Duration(seconds: 7)) {
        _weak('正在等待更新的位置');
        return;
      }
      _match(current);
    } catch (e) {
      if (generation == _generation) _fail(e);
    }
  }

  @override
  void dispose() {
    state = TripState.ended;
    _invalidate();
    super.dispose();
  }
}
