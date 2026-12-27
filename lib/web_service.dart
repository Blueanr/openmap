import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'core.dart' show Json;
import 'route_tracker.dart';

part 'provider_codec.dart';

enum Provider {
  amap(
    '高德地图',
    'GCJ-02',
    'https://console.amap.com/dev/key/app',
    'https://lbs.amap.com/pages/base_service_price',
    'restapi.amap.com',
    'key',
  ),
  baidu(
    '百度地图',
    'BD-09',
    'https://lbsyun.baidu.com/apiconsole/key',
    'https://lbsyun.baidu.com/cashier/quota',
    'api.map.baidu.com',
    'ak',
  );

  const Provider(
    this.label,
    this.crs,
    this.console,
    this.pricing,
    this._host,
    this._keyParam,
  );
  final String label, crs, console, pricing;
  final String _host, _keyParam;
}

class ServiceError implements Exception {
  const ServiceError(this.code);
  final String code;
  @override
  String toString() => switch (code) {
    'auth' => '平台鉴权失败，请核对高德 Web 服务 Key 或百度服务端 AK 及其有效期',
    'ip' => '当前网络的出口 IP 未获授权，请核对平台 IP 白名单。切换网络可能改变出口 IP',
    'signature' => '当前密钥需要额外签名。此应用仅支持 Key 或 AK 鉴权，请勿输入签名私钥',
    'quota' => '额度或并发受限，请查看平台控制台',
    'permission' => '服务未开通，请在控制台核对接口权限',
    'timeout' => '请求超时，请检查网络后重试',
    'network' => '无法连接地图平台，请检查网络',
    'invalid' => '参数不正确，请检查城市或起终点',
    'mismatch' => '数据来源或坐标系不匹配，已停止处理',
    'empty' => '没有可用路线，请更换起终点',
    'geometry' => '路线缺少连续的路段或指引，请重新规划或选择其他路线',
    'unstable' => '连续偏离路线，已暂停自动重算，请确认定位后重试',
    'conversion' => '平台未能转换定位坐标，请检查坐标转换服务的权限',
    'cancelled' => '已取消请求',
    _ => '地图服务暂不可用，请稍后重试',
  };
}

class Profile {
  Profile(this.source, this.apiKey, Set<String> enabled)
    : enabled = Set.unmodifiable(enabled);
  final Provider source;
  final String apiKey;
  final Set<String> enabled;

  static bool validKey(String input) =>
      RegExp(r'^[a-zA-Z0-9_-]{8,128}$').hasMatch(input);
  String get maskedKey =>
      validKey(apiKey) ? '••••${apiKey.substring(apiKey.length - 4)}' : '••••';

  // Only serialize for the OS-protected credential store.
  Json encode() => {
    'source': source.name,
    'apiKey': apiKey,
    'enabled': enabled.toList(),
  };
  factory Profile.decode(Json data) {
    final provider = Provider.values
        .where((item) => item.name == data['source'])
        .firstOrNull;
    final key = data['apiKey'];
    final enabled = data['enabled'];
    if (data.containsKey('token') ||
        data.containsKey('url') ||
        provider == null ||
        key is! String ||
        !validKey(key) ||
        enabled is! List ||
        !enabled.every(const {'map', 'search', 'plan'}.contains)) {
      throw const FormatException('请重新配置地图服务密钥');
    }
    return Profile(provider, key, enabled.cast<String>().toSet());
  }
}

class WebPlace {
  const WebPlace(this.source, this.name, this.address, this.lng, this.lat);
  final Provider source;
  final String name, address;
  final double lng, lat;

  String _coordinates(Provider expected, {bool driving = false}) {
    if (source != expected) throw const ServiceError('mismatch');
    if (!_validPair([lng, lat])) throw const ServiceError('invalid');
    // Only the Baidu driving request uses lat,lng. Both providers return
    // polylines and accept static map overlays in lng,lat order.
    return _formatPair(
      driving && source == Provider.baidu ? [lat, lng] : [lng, lat],
    );
  }
}

class WebRoute {
  WebRoute(this.source, Json row, {this.legs = const []})
    : meters = (row['meters'] as num).round(),
      seconds = (row['seconds'] as num).round(),
      tolls = row['tolls'],
      steps = (row['steps'] as List).cast<String>().toList(),
      points = (row['points'] as List)
          .map((p) => (p as List).cast<num>().toList())
          .toList();
  final Provider source;
  final int meters, seconds;
  final num? tolls;
  final List<String> steps;
  final List<List<num>> points;
  // Only full, per-step geometry is suitable for live progress and speech.
  final List<RouteLeg> legs;
  late final List<List<num>> geometry = legs
      .expand((leg) => leg.points)
      .toList();
  late final bool navigable =
      meters > 0 &&
      seconds > 0 &&
      legs.every((leg) => leg.instruction.isNotEmpty) &&
      RouteTracker(legs).usable;
}

enum _Endpoint {
  search('/v3/place/text', '/place/v2/search'),
  route('/v5/direction/driving', '/directionlite/v1/driving'),
  convert('/v3/assistant/coordinate/convert', '/geoconv/v2/'),
  map('/v3/staticmap', '/staticimage/v2');

  const _Endpoint(this.amap, this.baidu);
  final String amap, baidu;
}

class WebService {
  WebService(this.config, {http.Client Function()? client})
    : _client = client ?? http.Client.new;
  final Profile config;
  final http.Client Function() _client;
  final _pending = <http.Client>{};
  Provider get source => config.source;
  bool get _amap => source == Provider.amap;

  void cancel() {
    for (final client in _pending.toList()) {
      client.close();
    }
    _pending.clear();
  }

  // Both platforms require the credential in the URL. Never return raw
  // request, parser or provider errors, even for an HTTP 200 error body.
  Future<Uint8List> _request(
    _Endpoint endpoint,
    Map<String, String> params,
  ) async {
    if (!Profile.validKey(config.apiKey)) throw const ServiceError('auth');
    final client = _client();
    _pending.add(client);
    try {
      final uri = Uri.https(
        source._host,
        _amap ? endpoint.amap : endpoint.baidu,
        {...params, source._keyParam: config.apiKey},
      );
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Cache-Control'] = 'no-store';
      Future<Uint8List> fetch() async {
        final response = await client.send(request);
        if (!_pending.contains(client)) throw const ServiceError('cancelled');
        if (response.statusCode != 200) {
          throw ServiceError(switch (response.statusCode) {
            401 => 'auth',
            403 => 'permission',
            429 => 'quota',
            408 || 504 => 'timeout',
            _ => 'unavailable',
          });
        }
        final limit = endpoint == _Endpoint.map
            ? 2 * 1024 * 1024
            : 4 * 1024 * 1024;
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (!_pending.contains(client)) throw const ServiceError('cancelled');
          if (bytes.length + chunk.length > limit) {
            throw const ServiceError('unavailable');
          }
          bytes.add(chunk);
        }
        return bytes.takeBytes();
      }

      return await fetch().timeout(const Duration(seconds: 8));
    } on TimeoutException {
      throw const ServiceError('timeout');
    } on ServiceError {
      rethrow;
    } catch (_) {
      throw ServiceError(_pending.contains(client) ? 'network' : 'cancelled');
    } finally {
      if (_pending.remove(client)) client.close();
    }
  }

  Future<List<WebPlace>> search(String city, String query) async {
    city = _searchText(city, 50);
    query = _searchText(query, 80);
    final bytes = await _request(
      _Endpoint.search,
      _amap
          ? {
              'keywords': query,
              'city': city,
              'citylimit': 'true',
              'offset': '15',
              'output': 'json',
            }
          : {
              'query': query,
              'region': city,
              'city_limit': 'true',
              'page_size': '15',
              'output': 'json',
            },
    );
    final data = _decode(bytes, source, _Endpoint.search);
    return _places(source, data[_amap ? 'pois' : 'results']);
  }

  Future<List<WebRoute>> plan(WebPlace from, WebPlace to) async {
    final origin = from._coordinates(source, driving: true);
    final destination = to._coordinates(source, driving: true);
    if (origin == destination) throw const ServiceError('invalid');
    final bytes = await _request(_Endpoint.route, {
      'origin': origin,
      'destination': destination,
      if (_amap) ...{
        'show_fields': 'cost,polyline',
        'strategy': '32',
      } else ...{
        'coord_type': 'bd09ll',
        'ret_coordtype': 'bd09ll',
        'steps_info': '1',
      },
    });
    final data = _decode(bytes, source, _Endpoint.route);
    final result = data[_amap ? 'route' : 'result'];
    if (result is! Json) throw const ServiceError('unavailable');
    return _routes(source, result[_amap ? 'paths' : 'routes']);
  }

  Future<Uint8List> map(
    WebPlace point, {
    WebRoute? route,
    int zoom = 15,
  }) async {
    if (route != null && route.source != source) {
      throw const ServiceError('mismatch');
    }
    final center = point._coordinates(source);
    final bytes = await _request(
      _Endpoint.map,
      _mapParams(source, center, zoom, route?.points),
    );
    if (_image(bytes)) return bytes;
    _decode(bytes, source, _Endpoint.map);
    throw const ServiceError('unavailable');
  }

  /// Convert a system WGS-84 fix using only the selected platform's service.
  Future<WebPlace> locate(double lng, double lat) async {
    if (!_validPair([lng, lat])) throw const ServiceError('invalid');
    final raw = _formatPair([lng, lat]);
    final response = await _request(
      _Endpoint.convert,
      _amap
          ? {'coordsys': 'gps', 'locations': raw, 'output': 'json'}
          : {'coords': raw, 'model': '2', 'output': 'json'},
    );
    final data = _decode(response, source, _Endpoint.convert);
    final rows = data['result'];
    final pair = _amap
        ? _pair(data['locations'])
        : rows is List && rows.length == 1 && rows.first is Json
        ? _pair({'lng': rows.first['x'], 'lat': rows.first['y']})
        : null;
    if (pair == null ||
        (pair.first - lng).abs() > .1 ||
        (pair.last - lat).abs() > .1) {
      throw const ServiceError('conversion');
    }
    return WebPlace(source, '我的位置', '', pair.first, pair.last);
  }

  /// One complete, attributed provider image. Never request a tile grid.
  Future<Uint8List> frame(
    WebPlace center, {
    required int zoom,
    required int width,
    required int height,
    List<List<num>> path = const [],
    WebPlace? marker,
  }) async {
    if (zoom < 4 ||
        zoom > 17 ||
        width < 1 ||
        width > 1024 ||
        height < 1 ||
        height > 1024) {
      throw const ServiceError('invalid');
    }
    final line = _visiblePath(center, path, zoom, width, height);
    final point = marker?._coordinates(source);
    final params = <String, String>{
      if (_amap)
        'size': '$width*$height'
      else ...{
        'width': '$width',
        'height': '$height',
        'coordtype': 'bd09ll',
      },
      _amap ? 'location' : 'center': center._coordinates(source),
      'zoom': '$zoom',
      if (point != null) 'markers': _amap ? 'mid,0xE45238,B:$point' : point,
      if (line != null) ...{
        'paths': _amap ? '6,0x1366E9,1,,:$line' : line,
        if (!_amap) 'pathStyles': '0x1366E9,6,1',
      },
    };
    final bytes = await _request(_Endpoint.map, params);
    if (_image(bytes)) return bytes;
    _decode(bytes, source, _Endpoint.map);
    throw const ServiceError('unavailable');
  }

  // Probe public landmarks only. Never send device location or an old query.
  WebPlace get sample => source == Provider.amap
      ? WebPlace(source, '北京站', '北京', 116.427287, 39.904983)
      : WebPlace(source, '北京站', '北京', 116.433692, 39.911101);
  Future<void> probe(String feature) async {
    switch (feature) {
      case 'map':
        await _verifyMap(await map(sample));
      case 'search':
        await search('北京', '北京站');
      case 'plan':
        final to = source == Provider.amap
            ? WebPlace(source, '天坛公园', '北京', 116.412618, 39.882936)
            : WebPlace(source, '天坛公园', '北京', 116.419068, 39.889083);
        await plan(sample, to);
      default:
        throw const ServiceError('invalid');
    }
  }
}

// A result is usable only while it belongs to the current view and query.
class RequestSequence {
  int _version = 0;
  int begin() => ++_version;
  bool current(int value) => value == _version;
  void invalidate() => _version++;
}
