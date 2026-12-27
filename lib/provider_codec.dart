part of 'web_service.dart';

String _searchText(String value, int limit) {
  final text = value.trim();
  if (text.isEmpty ||
      text.length > limit ||
      text.contains(RegExp(r'[\x00-\x1f|]'))) {
    throw const ServiceError('invalid');
  }
  return text;
}

Json _decode(Uint8List bytes, Provider source, _Endpoint endpoint) {
  final Object? body;
  try {
    body = jsonDecode(utf8.decode(bytes));
  } catch (_) {
    throw const ServiceError('unavailable');
  }
  if (body is! Json) throw const ServiceError('unavailable');
  final amap = source == Provider.amap;
  if (body['status'].toString() == (amap ? '1' : '0')) return body;
  final code = int.tryParse(body[amap ? 'infocode' : 'status'].toString());
  if (endpoint == _Endpoint.convert &&
      !amap &&
      const {4, 24, 25, 26, 27, 28, 29}.contains(code)) {
    throw const ServiceError('conversion');
  }
  if (!amap && code == 7 && endpoint == _Endpoint.search) {
    return {'results': []};
  }
  final error = amap
      ? switch (code) {
          10005 => 'ip',
          10007 => 'signature',
          10001 || 10006 || 10008 || 10009 || 10013 => 'auth',
          10002 ||
          10011 ||
          10012 ||
          10026 ||
          10041 ||
          20011 ||
          40002 => 'permission',
          10003 ||
          10004 ||
          10010 ||
          10014 ||
          10015 ||
          10019 ||
          10020 ||
          10021 ||
          10029 ||
          10044 ||
          10045 ||
          40000 ||
          40003 => 'quota',
          20000 || 20001 || 20002 || 20012 => 'invalid',
          20800 || 20801 || 20802 || 20803 => 'empty',
          _ => 'unavailable',
        }
      : switch (code) {
          210 => 'ip',
          211 => 'signature',
          5 ||
          101 ||
          102 ||
          200 ||
          201 ||
          202 ||
          203 ||
          220 ||
          230 ||
          250 ||
          251 ||
          252 ||
          311 => 'auth',
          3 || 9 || 240 || 260 || 261 || 1001 => 'permission',
          4 || 301 || 302 || 401 || 402 => 'quota',
          2 => 'invalid',
          7 when endpoint == _Endpoint.route => 'empty',
          _ => 'unavailable',
        };
  throw ServiceError(error);
}

String _string(Object? value) => value is String ? value.trim() : '';
double? _number(Object? value) {
  final number = value is num
      ? value.toDouble()
      : double.tryParse(_string(value));
  return number != null && number.isFinite ? number : null;
}

bool _validPair(List<num> pair) =>
    pair.length == 2 && pair.first.abs() <= 180 && pair.last.abs() <= 90;
String _formatPair(List<num> pair) =>
    '${pair.first.toStringAsFixed(6)},${pair.last.toStringAsFixed(6)}';

List<double>? _pair(Object? value) {
  final parts = value is Json
      ? [value['lng'], value['lat']]
      : _string(value).split(',');
  if (parts.length != 2) return null;
  final lng = _number(parts[0]), lat = _number(parts[1]);
  if (lng == null || lat == null || !_validPair([lng, lat])) return null;
  return [lng, lat];
}

List<WebPlace> _places(Provider source, Object? rows) {
  if (rows is! List) throw const ServiceError('unavailable');
  final places = <WebPlace>[];
  for (final row in rows.take(15).whereType<Json>()) {
    final name = _string(row['name']);
    final coords = _pair(row['location']);
    if (name.isEmpty || coords == null) continue;
    final address = _string(row['address']);
    final area = _string(row[source == Provider.amap ? 'adname' : 'area']);
    places.add(
      WebPlace(
        source,
        name,
        address.isEmpty ? area : address,
        coords.first,
        coords.last,
      ),
    );
  }
  if (rows.isNotEmpty && places.isEmpty) {
    throw const ServiceError('unavailable');
  }
  return places;
}

List<WebRoute> _routes(Provider source, Object? rows) {
  if (rows is! List) throw const ServiceError('unavailable');
  if (rows.isEmpty) throw const ServiceError('empty');
  final amap = source == Provider.amap;
  final routes = <WebRoute>[];
  for (final row in rows.take(3).whereType<Json>()) {
    final steps = row['steps'] ?? const [];
    final cost = amap ? row['cost'] : row;
    if (cost is! Json || steps is! List) continue;
    final meters = _number(row['distance']);
    final seconds = _number(cost['duration']);
    final tolls = _number(cost[amap ? 'tolls' : 'toll']);
    if (meters == null || seconds == null || meters < 0 || seconds < 0) {
      continue;
    }
    final clean = RegExp(
      r'</?(?:b|strong|font|span)\b[^>]{0,200}>',
      caseSensitive: false,
    );
    String instruction(Json step) =>
        _string(step['instruction']).replaceAll(clean, '').trim();
    final instructions = steps
        .whereType<Json>()
        .map(instruction)
        .where((s) => s.isNotEmpty);
    final legs = _geometry(steps, amap ? 'polyline' : 'path', instruction);
    routes.add(
      WebRoute(source, {
        'meters': meters,
        'seconds': seconds,
        if (tolls != null && tolls >= 0) 'tolls': tolls,
        'steps': instructions.toList(),
      }, legs: legs),
    );
  }
  if (routes.isEmpty) throw const ServiceError('unavailable');
  return routes;
}

List<RouteLeg> _geometry(
  List<dynamic> steps,
  String key,
  String Function(Json) instruction,
) {
  final legs = <RouteLeg>[];
  var count = 0;
  for (final step in steps) {
    final points = <List<num>>[];
    if (step is! Json || _string(step[key]).isEmpty) return [];
    for (final part in _string(step[key]).split(';')) {
      if (part.trim().isEmpty) continue;
      final p = _pair(part);
      if (p == null) return []; // Never draw a line across a missing segment.
      if (points.isEmpty ||
          points.last.first != p.first ||
          points.last.last != p.last) {
        points.add(p);
      }
      if (++count > 100000) return [];
    }
    if (points.isEmpty) return [];
    if (legs.isNotEmpty) {
      final last = legs.last.points.last;
      final dx =
          (points.first.first - last.first) *
          math.cos(last.last * math.pi / 180);
      final dy = points.first.last - last.last;
      if (math.sqrt(dx * dx + dy * dy) * 111195 > 12) return [];
    }
    legs.add(RouteLeg(instruction(step), points));
  }
  return legs;
}
