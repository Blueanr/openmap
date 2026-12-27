import 'dart:async';

import 'package:flutter/services.dart';

/// A system WGS-84 fix. Distances are in meters, speed is in meters/second,
/// and bearing is the direction of travel clockwise from true north.
class GpsFix {
  const GpsFix({
    required this.lng,
    required this.lat,
    required this.accuracy,
    required this.time,
    this.bearing,
    this.speed,
  });

  final double lng, lat, accuracy;
  final DateTime time;
  final double? bearing, speed;

  static GpsFix _decode(Map<Object?, Object?> args) {
    double? number(String key) {
      final value = args[key];
      return value is num && value.isFinite ? value.toDouble() : null;
    }

    final lng = number('lng'),
        lat = number('lat'),
        accuracy = number('accuracy');
    final milliseconds = args['time'];
    if (lng == null ||
        lng.abs() > 180 ||
        lat == null ||
        lat.abs() > 90 ||
        accuracy == null ||
        accuracy < 0 ||
        milliseconds is! int ||
        milliseconds <= 0 ||
        milliseconds > 8640000000000000) {
      throw const LocationFailure('invalid');
    }
    final speed = number('speed'), bearing = number('bearing');
    return GpsFix(
      lng: lng,
      lat: lat,
      accuracy: accuracy,
      time: DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true),
      bearing: bearing != null && bearing >= 0 && bearing < 360
          ? bearing
          : null,
      speed: speed != null && speed >= 0 ? speed : null,
    );
  }
}

class LocationFailure implements Exception {
  const LocationFailure(this.code);
  final String code;

  @override
  String toString() => switch (code) {
    'denied' => '未获定位权限，请在系统设置中允许使用期间访问位置。',
    'restricted' => '系统限制了此设备的定位权限。',
    'approximate' => '当前仅允许大致位置，请在系统设置中开启精确位置。',
    'disabled' => '系统定位服务已关闭，请开启后重试。',
    'background' => '已离开前台，定位已停止。',
    'ended' => '已从系统通知结束导航',
    'invalid' => '设备返回的位置无效，请重新定位。',
    'timeout' => '定位超时，请到开阔处重试。',
    _ => '无法使用设备定位，请检查系统设置后重试。',
  };
}

class DeviceLocation {
  const DeviceLocation();

  static const _channel = MethodChannel('openmap/location');
  static int _serial = 0;
  static int? _active;
  static final _events = StreamController<GpsFix>.broadcast(
    onListen: _start,
    onCancel: _stop,
  );

  /// The first subscriber requests permission. The last cancellation stops
  /// the system listener. A terminal error closes each current subscription.
  Stream<GpsFix> watch() => _events.stream.transform(
    StreamTransformer.fromHandlers(
      handleError: (Object error, StackTrace stack, EventSink<GpsFix> sink) {
        sink.addError(error, stack);
        sink.close();
      },
    ),
  );

  static void _start() {
    final session = ++_serial;
    _active = session;
    _channel.setMethodCallHandler(_receive);
    unawaited(
      _command('start', session).onError<LocationFailure>((e, _) {
        if (session == _active) _events.addError(e);
      }),
    );
  }

  static void _stop() {
    final session = _active;
    _active = null;
    _channel.setMethodCallHandler(null);
    if (session != null) {
      unawaited(_command('stop', session).ignoreFailure());
    }
  }

  static Future<void> _receive(MethodCall call) async {
    if (call.method != 'update') return;
    final args = call.arguments;
    if (args is! Map || _active == null || args['session'] != _active) return;
    final error = args['error'];
    if (error is String) {
      _events.addError(LocationFailure(error));
      return;
    }
    try {
      _events.add(GpsFix._decode(args.cast<Object?, Object?>()));
    } on LocationFailure catch (e) {
      _events.addError(e);
    }
  }

  static Future<void> _command(String method, [Object? argument]) async {
    try {
      await _channel.invokeMethod<void>(method, argument);
    } on PlatformException catch (error) {
      throw LocationFailure(error.code);
    } on MissingPluginException {
      throw const LocationFailure('unavailable');
    }
  }

  Future<void> openSettings() => _command('openSettings');

  Future<bool> background(bool enabled) async {
    try {
      return await _channel.invokeMethod<bool>('background', enabled) == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> summary(String text) =>
      _command('summary', text).ignoreFailure();

  /// Keeping the display awake is optional. Do not interrupt navigation
  /// when a host does not support this request.
  Future<void> setAwake(bool enabled) =>
      _command('awake', enabled).ignoreFailure();
}

extension on Future<void> {
  Future<void> ignoreFailure() => onError<LocationFailure>((_, _) {});
}
