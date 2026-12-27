import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'core.dart';

enum Provider {
  amap(
    '高德地图',
    'GCJ-02',
    'https://console.amap.com/dev/key/app',
    'https://lbs.amap.com/pages/base_service_price',
  ),
  baidu(
    '百度地图',
    'BD-09',
    'https://lbsyun.baidu.com/apiconsole/key',
    'https://lbsyun.baidu.com/cashier/quota',
  );

  const Provider(this.label, this.crs, this.console, this.pricing);
  final String label, crs, console, pricing;
}

class ServiceError implements Exception {
  const ServiceError(this.code);
  final String code;
  @override
  String toString() => switch (code) {
    'auth' => '平台鉴权失败，请检查 Web 服务密钥类型和服务器 IP 白名单',
    'token' => '连接令牌不正确，请核对个人服务配置',
    'missing' => '个人服务尚未配置此平台的 Web 服务密钥',
    'quota' => '额度或并发受限，请查看平台控制台',
    'permission' => '服务未开通，请在控制台核对接口权限',
    'timeout' => '等待超过 8 秒，请检查连接后重试',
    'network' => '网络不可用或无法连接个人服务，请检查地址与证书',
    'invalid' => '参数不正确，请检查城市或起终点',
    'mismatch' => '数据来源或坐标系不匹配，已停止处理',
    'empty' => '没有可用路线，请更换起终点',
    _ => '服务暂不可用，请核对地址或稍后重试',
  };
}

class Profile {
  Profile(this.source, this.url, this.token, this.enabled);
  final Provider source;
  final String url, token;
  final Set<String> enabled;
  static bool validUrl(String input) {
    final uri = Uri.tryParse(input);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        !input.contains(RegExp(r'\s'));
  }

  Json encode() => {
    'source': source.name,
    'url': url,
    'token': token,
    'enabled': enabled.toList(),
  };
  factory Profile.decode(Json data) => Profile(
    Provider.values.byName(data['source']),
    data['url'],
    data['token'],
    (data['enabled'] as List).cast<String>().toSet(),
  );
}

class WebPlace {
  const WebPlace(this.source, this.name, this.address, this.lng, this.lat);
  final Provider source;
  final String name, address;
  final double lng, lat;
  Json coords(Provider expected) {
    if (source != expected) throw const ServiceError('mismatch');
    return {'service': source.name, 'crs': source.crs, 'lng': lng, 'lat': lat};
  }

  factory WebPlace.parse(Provider source, Json row) => WebPlace(
    source,
    row['name'],
    row['address'] ?? '',
    (row['lng'] as num).toDouble(),
    (row['lat'] as num).toDouble(),
  );
}

class WebRoute {
  WebRoute(this.source, Json row)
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
}

// A new request has a private client. Closing it aborts stale searches and
// ensures the bearer token cannot follow a redirect to another host.
class WebService {
  WebService(this.config, {http.Client Function()? client})
    : _client = client ?? http.Client.new;
  final Profile config;
  final http.Client Function() _client;
  final _pending = <http.Client>{};
  Provider get source => config.source;
  void cancel() {
    for (final client in _pending.toList()) {
      client.close();
    }
    _pending.clear();
  }

  Future<Json> _request(String action, Json payload) async {
    if (!Profile.validUrl(config.url)) throw const ServiceError('invalid');
    final client = _client();
    _pending.add(client);
    try {
      final request =
          http.Request(
              'POST',
              Uri.parse('${config.url}/v1/${source.name}/$action'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${config.token}',
              'Content-Type': 'application/json; charset=utf-8',
            })
            ..body = jsonEncode(payload);
      Future<Json> fetch() async {
        final response = await client.send(request);
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          bytes.add(chunk);
          if (bytes.length > 4 * 1024 * 1024) {
            throw const ServiceError('unavailable');
          }
        }
        final data = jsonDecode(utf8.decode(bytes.takeBytes())) as Json;
        if (response.statusCode != 200 || data['error'] != null) {
          throw ServiceError(data['error'] ?? 'unavailable');
        }
        if (data['service'] != source.name || data['crs'] != source.crs) {
          throw const ServiceError('mismatch');
        }
        return data;
      }

      return await fetch().timeout(const Duration(seconds: 8));
    } on TimeoutException {
      throw const ServiceError('timeout');
    } on ServiceError {
      rethrow;
    } on http.ClientException {
      throw const ServiceError('network');
    } catch (_) {
      throw const ServiceError('unavailable');
    } finally {
      _pending.remove(client);
      client.close();
    }
  }

  Future<List<WebPlace>> search(String city, String query) async {
    final data = await _request('search', {'city': city, 'query': query});
    return (data['places'] as List)
        .cast<Json>()
        .map((row) => WebPlace.parse(source, row))
        .toList();
  }

  Future<List<WebRoute>> plan(WebPlace from, WebPlace to) async {
    final data = await _request('route', {
      'from': from.coords(source),
      'to': to.coords(source),
    });
    final routes = (data['routes'] as List)
        .cast<Json>()
        .take(3)
        .map((row) => WebRoute(source, row))
        .toList();
    if (routes.isEmpty) throw const ServiceError('empty');
    return routes;
  }

  Future<Uint8List> map(
    WebPlace point, {
    WebRoute? route,
    int zoom = 15,
  }) async {
    if (route != null && route.source != source) {
      throw const ServiceError('mismatch');
    }
    final data = await _request('map', {
      'point': point.coords(source),
      'zoom': zoom,
      if (route != null && route.points.length >= 2) 'points': route.points,
    });
    return base64Decode(data['image']);
  }

  // Probe public landmarks only. Never send device location or an old query.
  WebPlace get sample => source == Provider.amap
      ? WebPlace(source, '北京站', '北京', 116.427287, 39.904983)
      : WebPlace(source, '北京站', '北京', 116.433692, 39.911101);
  Future<void> probe(String feature) async {
    switch (feature) {
      case 'map':
        await map(sample);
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
