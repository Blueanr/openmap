import 'dart:async';

import 'device_location.dart';
import 'web_service.dart';

class MapFix {
  const MapFix(this.place, this.gps);
  final WebPlace place;
  final GpsFix gps;
}

/// Keeps a single conversion in flight. Intermediate GPS samples are discarded,
/// never queued up for transmission. Both consumers and callbacks are scoped
/// to the current subscription.
class LivePosition {
  LivePosition(this.device, this.service);
  final DeviceLocation device;
  final WebService service;
  StreamSubscription<GpsFix>? _watch;
  Timer? _watchdog;
  int _serial = 0;
  bool get running => _watch != null;

  void stop() {
    _serial++;
    _watchdog?.cancel();
    _watch?.cancel();
    _watch = null;
    service.cancel();
  }

  void start({
    required void Function(MapFix) onFix,
    required void Function(String) onWeak,
    required void Function(Object) onFailure,
  }) {
    stop();
    final serial = _serial;
    DateTime? latest, sent;
    var busy = false;
    var invalidated = 0;
    void fail(Object error) {
      if (serial != _serial) return;
      stop();
      onFailure(error);
    }

    void weak() {
      if (serial != _serial) return;
      invalidated++;
      onWeak('定位信号弱，正在等待精确位置');
    }

    void arm([Duration duration = const Duration(seconds: 8)]) {
      _watchdog?.cancel();
      _watchdog = Timer(duration, weak);
    }

    arm(const Duration(seconds: 25));
    _watch = device.watch().listen(
      (gps) async {
        if (serial != _serial || latest != null && !gps.time.isAfter(latest!)) {
          return;
        }
        final age = DateTime.now().difference(gps.time);
        if (age < const Duration(seconds: -2) ||
            age > const Duration(seconds: 7)) {
          weak();
          return;
        }
        latest = gps.time;
        if (gps.accuracy > 40 || gps.accuracy <= 0) {
          weak();
          return;
        }
        if (busy ||
            sent != null &&
                gps.time.difference(sent!) < const Duration(seconds: 1)) {
          return;
        }
        busy = true;
        sent = gps.time;
        final generation = invalidated;
        try {
          final point = await service.locate(gps.lng, gps.lat);
          if (serial != _serial || generation != invalidated) return;
          if (point.source != service.source) {
            throw const ServiceError('mismatch');
          }
          final remaining =
              const Duration(seconds: 8) - DateTime.now().difference(gps.time);
          if (remaining <= Duration.zero) {
            weak();
            return;
          }
          arm(remaining);
          onFix(MapFix(point, gps));
        } on ServiceError catch (e) {
          fail(e);
        } catch (_) {
          fail(const ServiceError('unavailable'));
        } finally {
          busy = false;
        }
      },
      onError: (Object e) =>
          fail(e is LocationFailure ? e : const LocationFailure('unavailable')),
      onDone: () => fail(const LocationFailure('unavailable')),
    );
  }
}

String locationExplanation(
  Provider source, {
  bool once = false,
  bool navigation = false,
}) =>
    '使用手机精确位置，向${source.label}发送${once ? '本次坐标' : '实时坐标（最多每秒一次）'}进行坐标转换，可能消耗配额或产生费用。'
    '${once
        ? '获取起点后立即停止定位。'
        : navigation
        ? '结束导航后停止定位。'
        : '仅在前台运行，可随时停止。'}不保存轨迹。';
