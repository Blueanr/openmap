import 'dart:math' as math;

import 'package:coordtransform/coordtransform.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'web_service.dart';

/// Only the draw layer uses this approximate display conversion.
/// Route matching, search and navigation stay in the chosen API's CRS.
class VectorProjection {
  const VectorProjection(this.source);
  final Provider source;

  LatLng point(WebPlace place) {
    if (place.source != source) throw const ServiceError('mismatch');
    return display(place.lng, place.lat);
  }

  LatLng display(double lng, double lat) {
    if (!(lng.abs() <= 180 && lat.abs() <= 90)) {
      throw const ServiceError('invalid');
    }
    final value = source == Provider.baidu
        ? CoordTransform.transformBD09toWGS84(lng, lat)
        : CoordTransform.transformGCJ02toWGS84(lng, lat);
    return LatLng(value.lat, value.lon);
  }

  WebPlace pick(LatLng point) {
    final value = source == Provider.baidu
        ? CoordTransform.transformWGS84toBD09(point.longitude, point.latitude)
        : CoordTransform.transformWGS84toGCJ02(point.longitude, point.latitude);
    return WebPlace(source, '地图选点', '', value.lon, value.lat);
  }

  Map<String, dynamic> symbol(WebPlace? p, {double heading = 0}) {
    if (p == null) return empty;
    final xy = point(p);
    return _feature('Point', [xy.longitude, xy.latitude], heading);
  }

  static const empty = <String, dynamic>{
    'type': 'FeatureCollection',
    'features': <Object>[],
  };

  static Map<String, dynamic> _feature(
    String kind,
    List coordinates,
    double heading,
  ) => {
    'type': 'FeatureCollection',
    'features': [
      {
        'type': 'Feature',
        'id': 1,
        'properties': {'heading': heading.isFinite ? heading % 360 : 0},
        'geometry': {'type': kind, 'coordinates': coordinates},
      },
    ],
  };

  Map<String, dynamic> line(List<List<num>> path) {
    if (path.length < 2) return empty;
    final coordinates = <List<double>>[];
    for (final pair in path) {
      final point = display(pair.first.toDouble(), pair.last.toDouble());
      coordinates.add([point.longitude, point.latitude]);
    }
    return _feature('LineString', coordinates, 0);
  }

  LatLngBounds bounds(List<List<num>> path) {
    var north = -90.0, south = 90.0, west = 180.0, east = -180.0;
    for (final pair in path) {
      final p = display(pair.first.toDouble(), pair.last.toDouble());
      north = math.max(north, p.latitude);
      south = math.min(south, p.latitude);
      west = math.min(west, p.longitude);
      east = math.max(east, p.longitude);
    }
    return LatLngBounds(
      southwest: LatLng(south - .00005, west - .00005),
      northeast: LatLng(north + .00005, east + .00005),
    );
  }
}
