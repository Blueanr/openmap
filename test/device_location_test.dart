import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/device_location.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('openmap/location');
  const device = DeviceLocation();
  final calls = <MethodCall>[];
  int currentId() =>
      calls.lastWhere((c) => c.method == 'start').arguments as int;

  Future<void> send(Map<String, Object?> args) async {
    final message = channel.codec.encodeMethodCall(
      MethodCall('update', {'session': currentId(), ...args}),
    );
    await messenger.handlePlatformMessage(channel.name, message, null);
    await Future<void>.delayed(Duration.zero);
  }

  final sample = {
    'lng': 20.5,
    'lat': 15.25,
    'accuracy': 5,
    'time': 1700000000123,
    'bearing': 90,
    'speed': 12.5,
  };

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'foreground location is lazy and shared until last cancellation',
    () async {
      final watch = device.watch();
      expect(calls, isEmpty);
      final fixes = <GpsFix>[];
      final a = watch.listen(fixes.add);
      final b = device.watch().listen(fixes.add);
      expect(calls.single.method, 'start');
      await send(sample);
      expect(fixes, hasLength(2));
      expect(fixes.first.lng, 20.5);
      expect(fixes.first.lat, 15.25);
      expect(fixes.first.accuracy, 5.0);
      expect(fixes.first.time.millisecondsSinceEpoch, sample['time']);
      expect(fixes.first.bearing, 90.0);
      expect(fixes.first.speed, 12.5);
      await a.cancel();
      expect(calls, hasLength(1));
      await send({...sample, 'speed': -1, 'bearing': double.nan});
      expect(fixes, hasLength(3));
      expect(fixes.last.speed, isNull);
      expect(fixes.last.bearing, isNull);
      await b.cancel();
      expect(calls.last.method, 'stop');
      expect(calls.last.arguments, currentId());
    },
  );

  test(
    'an old fix or permission result cannot reach a later session',
    () async {
      final first = device.watch().listen((_) {});
      final old = currentId();
      await first.cancel();
      final fixes = <GpsFix>[];
      final next = device.watch().listen(fixes.add);
      expect(currentId(), isNot(old));
      await send({...sample, 'session': old});
      await send({'error': 'denied', 'session': old});
      expect(fixes, isEmpty);
      await send(sample);
      expect(fixes, hasLength(1));
      await next.cancel();
    },
  );

  test(
    'errors end the watch and permission retries get a fresh session',
    () async {
      for (final code in [
        'denied',
        'disabled',
        'approximate',
        'background',
        'invalid',
      ]) {
        final done = Completer<void>();
        final errors = <LocationFailure>[];
        device.watch().listen(
          (_) => fail('Unexpected fix'),
          onError: (Object e) => errors.add(e as LocationFailure),
          onDone: done.complete,
        );
        await send(
          code == 'invalid' ? {...sample, 'lat': 95} : {'error': code},
        );
        await done.future;
        expect(errors.single.code, code);
        expect(errors.single.toString(), isNot(contains(code)));
        expect(calls.last.method, 'stop');
      }
    },
  );

  test(
    'platform errors omit native diagnostics and stay recoverable',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'stop') return null;
        throw PlatformException(code: 'denied', message: 'private context');
      });
      final safeError = throwsA(
        isA<LocationFailure>()
            .having((e) => e.code, 'code', 'denied')
            .having((e) => e.toString(), 'message', isNot(contains('private'))),
      );
      await expectLater(device.watch().first, safeError);
      await expectLater(device.openSettings(), safeError);
      await device.setAwake(true);
    },
  );

  test('settings and screen control do not start tracking', () async {
    await device.openSettings();
    await device.setAwake(true);
    await device.setAwake(false);
    expect(calls.map((call) => call.method), [
      'openSettings',
      'awake',
      'awake',
    ]);
    expect(calls.map((call) => call.arguments), [null, true, false]);
  });
}
