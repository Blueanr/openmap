import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:ui';

import 'package:ffi/ffi.dart';

typedef Json = Map<String, dynamic>;
typedef _Call = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Free = Void Function(Pointer<Utf8>);

DynamicLibrary _open() {
  if (Platform.isIOS) return DynamicLibrary.process();
  if (Platform.isAndroid) return DynamicLibrary.open('libzetu_core.so');
  final file = Platform.isWindows
      ? 'zetu_core.dll'
      : Platform.isMacOS
      ? 'libzetu_core.dylib'
      : 'libzetu_core.so';
  return DynamicLibrary.open(File('native/target/debug/$file').absolute.path);
}

final _lib = _open();
final _call = _lib.lookupFunction<_Call, _Call>('zetu_call');
final _free = _lib.lookupFunction<_Free, void Function(Pointer<Utf8>)>(
  'zetu_free',
);

Json _request(Json data) {
  final input = jsonEncode(data).toNativeUtf8();
  try {
    final output = _call(input);
    try {
      return jsonDecode(output.toDartString()) as Json;
    } finally {
      _free(output);
    }
  } finally {
    malloc.free(input);
  }
}

String? validateAsset(Json data) =>
    _request({...data, 'op': 'asset'})['error'] as String?;

Set<String> capabilities({
  required Iterable<String> installed,
  required Iterable<String> licensed,
  required Iterable<String> verified,
  required Iterable<String> permitted,
}) =>
    (_request({
              'op': 'capabilities',
              'installed': installed.toList(),
              'licensed': licensed.toList(),
              'verified': verified.toList(),
              'permitted': permitted.toList(),
            })['enabled']
            as List)
        .cast<String>()
        .toSet();

Offset _point(dynamic pair) =>
    Offset((pair[0] as num).toDouble(), (pair[1] as num).toDouble());
List<double> _coords(Offset p) => [p.dx, p.dy];

class DriveRoute {
  DriveRoute(this._data);
  final Json _data;
  String get name => _data['name'];
  int get meters => _data['meters'];
  int get seconds => _data['seconds'];
  late final points = (_data['points'] as List).map(_point).toList();

  static List<DriveRoute> plan(Offset from, Offset to) {
    final reply = _request({
      'op': 'plan',
      'from': _coords(from),
      'to': _coords(to),
    });
    if (reply['error'] != null) throw FormatException(reply['error']);
    return (reply['routes'] as List).cast<Json>().map(DriveRoute.new).toList();
  }
}

enum ActionId {
  tick,
  mute,
  unmute,
  reroute,
  success,
  failure,
  weak,
  offline,
  pause,
  resume,
  end,
}

enum Phase { guiding, rerouting, paused, arrived, ended }

class Journey {
  Journey._(Json result)
    : state = result['state'],
      speech = result['speech'],
      cancel = result['cancel'];
  final Json state;
  final String? speech;
  final bool cancel;
  int get trip => state['trip'];
  int get revision => state['revision'];
  Offset get position => _point(state['position']);
  double get heading => (state['heading'] as num).toDouble();
  int get meters => state['meters'];
  int get seconds => state['seconds'];
  int get distance => state['distance'];
  String get turn => state['turn'];
  String get road => state['road'];
  String get reason => state['reason'] ?? '';
  Phase get phase => Phase.values.byName(state['phase']);
  bool get muted => state['muted'];
  late final route = DriveRoute(state['route']);

  factory Journey.start(int id, DriveRoute route) =>
      Journey._(_request({'op': 'start', 'trip': id, 'route': route._data}));

  Journey send(ActionId action, {int seconds = 1, int? version, int? tripId}) =>
      Journey._(
        _request({
          'op': 'event',
          'state': state,
          'trip': tripId ?? trip,
          'revision': version ?? revision,
          'action': action.name,
          if (action == ActionId.tick) 'seconds': seconds,
        }),
      );
}

String distanceLabel(int meters) =>
    meters < 1000 ? '$meters 米' : '${(meters / 1000).toStringAsFixed(1)} 公里';
String minutes(int seconds) => '${(seconds / 60).ceil()} 分钟';
String arrivalTime(int seconds) {
  final time = DateTime.now().add(Duration(seconds: seconds));
  return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}
