import 'dart:convert';

/// OpenMapTiles schema. Native MapLibre reads and renders vector geometry;
/// the style never contains a provider key, search query or route.
class VectorStyle {
  static const source = 'https://tiles.openfreemap.org/planet';
  static const glyphs =
      'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf';
  static final day = _build(false);
  static final night = _build(true);
  static String _build(bool dark) {
    final ground = dark ? '#15232d' : '#f4f2ee';
    final street = dark ? '#405364' : '#ffffff';
    final ink = dark ? '#e0ecec' : '#334652';
    final land = dark ? '#20323f' : '#e9e6df';
    final blue = dark ? '#123e57' : '#9cd7f2';
    final green = dark ? '#21473c' : '#b7e7bf';
    final casing = dark ? '#101c28' : '#dbd7d1';

    Map<String, dynamic> layer(
      String id,
      String source,
      String type,
      Map paint, {
      int min = 0,
      int? max,
      Map? layout,
      List? filter,
    }) => {
      'id': id,
      'source': 'streets',
      'source-layer': source,
      'type': type,
      'paint': paint,
      'minzoom': min,
      'maxzoom': ?max,
      'layout': ?layout,
      'filter': ?filter,
    };
    List classes(List<String> values) => ['in', 'class', ...values];
    List width(double base, double extra) => [
      'interpolate',
      ['exponential', 1.45],
      ['zoom'],
      5,
      .2 + extra * .15,
      10,
      base * .35 + extra * .5,
      14,
      base + extra,
      18,
      base * 4.1 + extra * 1.5,
    ];
    Map road(
      String id,
      List<String> types,
      double weight,
      String color,
      int min, {
      bool edge = false,
    }) => layer(
      '$id${edge ? '-border' : ''}',
      'transportation',
      'line',
      {
        'line-color': edge ? casing : color,
        'line-width': width(weight, edge ? 2 : 0),
      },
      layout: {'line-join': 'round', 'line-cap': 'round'},
      filter: classes(types),
      min: min,
    );
    Map labels(
      String source,
      int min,
      double size,
      String color, {
      bool line = false,
      List? filter,
    }) => layer(
      'name-$source',
      source,
      'symbol',
      {
        'text-color': color,
        'text-halo-width': 1.35,
        'text-halo-color': dark ? '#142330' : '#ffffff',
      },
      layout: {
        'symbol-placement': line ? 'line' : 'point',
        'text-field': [
          'coalesce',
          ['get', 'name:zh'],
          ['get', 'name_zh'],
          ['get', 'name'],
          ['get', 'name_en'],
        ],
        'text-font': ['Noto Sans Regular'],
        'text-size': size,
        'text-max-width': 10,
        'text-padding': 5,
        if (line) 'symbol-spacing': 290,
      },
      min: min,
      filter: filter,
    );
    final roads = [
      ('links', ['service', 'track', 'path', 'pedestrian'], 1.35, street, 14),
      (
        'streets',
        ['minor', 'residential', 'unclassified', 'living_street'],
        2.4,
        street,
        12,
      ),
      (
        'avenues',
        ['tertiary', 'secondary'],
        3.9,
        dark ? '#526578' : '#fffefa',
        10,
      ),
      ('arteries', ['primary', 'trunk'], 5.0, dark ? '#8c734a' : '#ffdb8a', 7),
      ('highways', ['motorway'], 5.8, dark ? '#ab7848' : '#ffb871', 5),
    ];
    return jsonEncode({
      'version': 8,
      'name': dark ? 'Zetu Night' : 'Zetu Day',
      'glyphs': glyphs,
      'sources': {
        'streets': {'type': 'vector', 'url': source},
      },
      'layers': [
        {
          'id': 'ground',
          'type': 'background',
          'paint': {'background-color': ground},
        },
        layer('land', 'landuse', 'fill', {'fill-color': land}, min: 10),
        layer('woods', 'landcover', 'fill', {
          'fill-color': green,
          'fill-opacity': .72,
        }, filter: classes(['wood', 'grass', 'farmland', 'wetland'])),
        layer(
          'gardens',
          'landuse',
          'fill',
          {'fill-color': green},
          filter: classes([
            'park',
            'cemetery',
            'wood',
            'recreation_ground',
            'grass',
            'garden',
            'forest',
          ]),
        ),
        layer('parks', 'park', 'fill', {
          'fill-color': green,
          'fill-opacity': .72,
        }, min: 10),
        layer('water', 'water', 'fill', {'fill-color': blue}),
        layer('rivers', 'waterway', 'line', {
          'line-color': blue,
          'line-width': width(2.4, 0),
        }, min: 10),
        layer('buildings', 'building', 'fill', {
          'fill-color': dark ? '#2c414f' : '#dbd8d2',
        }, min: 14),
        layer(
          'rail',
          'transportation',
          'line',
          {
            'line-color': dark ? '#8d99aa' : '#afaab6',
            'line-width': 1.4,
            'line-dasharray': [4, 2],
          },
          filter: classes(['rail', 'transit']),
          min: 10,
        ),
        for (final edge in [true, false])
          for (final (id, types, weight, color, min) in roads)
            road(id, types, weight, color, min, edge: edge),
        labels(
          'place',
          4,
          15,
          ink,
          filter: classes([
            'city',
            'town',
            'village',
            'suburb',
            'neighbourhood',
            'quarter',
          ]),
        ),
        labels('transportation_name', 11, 12, ink, line: true),
        labels('water_name', 11, 13, dark ? '#80c2f1' : '#2477a2'),
        labels('poi', 15, 12, dark ? '#91d4bf' : '#146355'),
      ],
    });
  }
}
