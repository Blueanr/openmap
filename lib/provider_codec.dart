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
          500 when endpoint == _Endpoint.map => 'auth',
          502 ||
          503 ||
          504 ||
          505 ||
          506 when endpoint == _Endpoint.map => 'invalid',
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
        'points': _reduce(legs.expand((leg) => leg.points).toList()),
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

// Clip the input range before simplifying so long trips retain detail in
// the visible neighborhood. Keep crossing segments even if both ends lie
// outside the frame. This only affects drawing, never GPS matching.
String? _visiblePath(
  WebPlace center,
  List<List<num>> path,
  int zoom,
  int width,
  int height,
) {
  if (path.length < 2) return null;
  if (path.length > 100000 || !path.every(_validPair)) {
    throw const ServiceError('invalid');
  }
  final degrees = center.source == Provider.baidu
      ? (1 << (18 - zoom)) / 111319.49
      : 360 / (256 * (1 << zoom));
  final dx = degrees * width * .8, dy = degrees * height * .8;
  var start = -1, end = -1;
  for (var i = 1; i < path.length; i++) {
    final a = path[i - 1], b = path[i];
    if (math.min(a.first, b.first) > center.lng + dx ||
        math.max(a.first, b.first) < center.lng - dx ||
        math.min(a.last, b.last) > center.lat + dy ||
        math.max(a.last, b.last) < center.lat - dy) {
      continue;
    }
    if (start < 0) start = i - 1;
    end = i;
  }
  if (start < 0) return null;
  return _reduce(path.sublist(start, end + 1)).map(_formatPair).join(';');
}

// Keep existing vertices, splitting first at the largest deviation. The static
// map has a URL budget and is a preview only, never input to guidance.
const _maxPoints = 60;
List<List<num>> _reduce(List<List<num>> points) {
  if (points.length <= _maxPoints) return points;
  final keep = [0, points.length - 1];
  while (keep.length < _maxPoints) {
    double best = 0;
    int index = 0, insert = 0;
    for (var i = 1; i < keep.length; i++) {
      final a = points[keep[i - 1]], b = points[keep[i]];
      final dx = b.first - a.first, dy = b.last - a.last;
      final length2 = dx * dx + dy * dy;
      for (var j = keep[i - 1] + 1; j < keep[i]; j++) {
        final u = points[j].first - a.first, v = points[j].last - a.last;
        final t = length2 == 0
            ? 0.0
            : ((u * dx + v * dy) / length2).clamp(0.0, 1.0);
        final x = u - t * dx, y = v - t * dy;
        final delta = x * x + y * y;
        if (delta > best) {
          best = delta;
          index = j;
          insert = i;
        }
      }
    }
    if (best == 0) break;
    keep.insert(insert, index);
  }
  return [for (final index in keep) points[index]];
}

String _bounds(List<List<num>> points) {
  final min = <num>[], max = <num>[];
  for (var i = 0; i < 2; i++) {
    final values = points.map((p) => p[i]);
    final low = values.reduce(math.min), high = values.reduce(math.max);
    final pad = math.max((high - low) * .13, .001);
    final limit = i == 0 ? 180 : 90;
    min.add(math.max(low - pad, -limit));
    max.add(math.min(high + pad, limit));
  }
  return '${_formatPair(min)};${_formatPair(max)}';
}

Map<String, String> _mapParams(
  Provider source,
  String center,
  int zoom,
  List<List<num>>? points,
) {
  if (zoom < 4 || zoom > 17) throw const ServiceError('invalid');
  final amap = source == Provider.amap;
  final size = amap
      ? {'size': '660*380'}
      : {'width': '660', 'height': '380', 'coordtype': 'bd09ll'};
  if (points == null || points.length < 2) {
    return {
      ...size,
      'zoom': '$zoom',
      amap ? 'location' : 'center': center,
      'markers': amap ? 'mid,0x1366E9,A:$center' : center,
    };
  }
  if (points.length > _maxPoints || !points.every(_validPair)) {
    throw const ServiceError('invalid');
  }
  final line = points.map(_formatPair).join(';');
  final start = _formatPair(points.first), end = _formatPair(points.last);
  return amap
      ? {
          ...size,
          'paths': '6,0x1366E9,1,,:$line',
          'markers': 'mid,0x168653,A:$start|mid,0xE45238,B:$end',
        }
      : {
          ...size,
          'paths': line,
          'pathStyles': '0x1366E9,6,1',
          'markers': '$start|$end',
          'bbox': _bounds(points),
        };
}

bool _image(Uint8List bytes) {
  if (bytes.length < 8) return false;
  final header = ByteData.sublistView(bytes);
  return (header.getUint32(0) == 0x89504e47 &&
          header.getUint32(4) == 0x0d0a1a0a) ||
      (header.getUint16(0) == 0xffd8 && bytes[2] == 0xff);
}

// A successful HTTP response may still be a truncated file. Decode one frame
// before allowing a profile to claim that the static-map capability works.
Future<void> _verifyMap(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width > 2048 || descriptor.height > 2048) {
          throw const ServiceError('unavailable');
        }
        final codec = await descriptor.instantiateCodec();
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  } catch (_) {
    throw const ServiceError('unavailable');
  }
}
