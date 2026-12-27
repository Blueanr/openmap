import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmap/city.dart';
import 'package:openmap/city_map.dart';

const _routes = [
  [kHome, Offset(500, 600), Offset(800, 600)],
  [kHome, Offset(800, 900), Offset(800, 600)],
];

const _car = Key('marker');

void main() {
  late CityMapController camera;
  Offset? point;
  Place? place;
  int? route;
  var panned = false;

  setUp(() {
    camera = CityMapController();
    point = null;
    place = null;
    route = null;
    panned = false;
  });
  tearDown(() => camera.dispose());

  Future<void> showMap(
    WidgetTester tester, {
    bool preview = false,
    bool following = false,
    bool dark = false,
    bool welcome = false,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        home: Scaffold(
          body: CityMap(
            controller: camera,
            routes: welcome
                ? [_routes.first]
                : preview
                ? _routes
                : const [],
            selected: 0,
            destination: preview || welcome ? places.first.point : null,
            origin: preview || welcome ? kHome : null,
            position: kHome,
            heading: 0,
            marker: const CircleAvatar(
              key: _car,
              radius: 12,
              backgroundColor: Colors.blue,
            ),
            following: following,
            insets: welcome
                ? const EdgeInsets.fromLTRB(6, 126, 6, 280)
                : const EdgeInsets.symmetric(vertical: 140),
            onPlace: (p) => place = p,
            onLongPress: (p) => point = p,
            onPan: () => panned = true,
            onRoute: (index) => route = index,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('welcome labels avoid the brand and service badge', (
    tester,
  ) async {
    camera.overview();
    await showMap(tester, welcome: true);
    expect(find.text('东风加油站'), findsNothing);
    expect(find.text('湖畔停车场'), findsOneWidget);
    expect(find.text('白鹭咖啡'), findsOneWidget);
  });

  testWidgets('POI taps and long presses use the projected point', (
    tester,
  ) async {
    await showMap(tester);
    await tester.tap(find.text('清波公园'));
    expect(place?.name, '清波公园');
    const center = Offset(195, 422);
    expect(tester.getCenter(find.byKey(_car)), center);
    await tester.longPressAt(center);
    expect(point, kHome);
    camera.center(places.first.point);
    await tester.pump();
    await tester.longPressAt(center);
    expect(point, places.first.point);
  });

  testWidgets('zoom, drag, recenter and follow on a small screen', (
    tester,
  ) async {
    const size = Size(320, 568);
    await showMap(tester, size: size, dark: true);
    final center = size.center(Offset.zero);
    camera.center(const Offset(550, 900));
    await tester.pump();
    final displacement = center.dx - tester.getCenter(find.byKey(_car)).dx;
    camera.zoom(2);
    await tester.pump();
    expect(
      center.dx - tester.getCenter(find.byKey(_car)).dx,
      closeTo(displacement * 2, .1),
    );
    await tester.dragFrom(center, const Offset(78, 45));
    await tester.pump();
    expect(panned, isTrue);
    expect(tester.getCenter(find.byKey(_car)).dy, greaterThan(center.dy));
    camera.center(kHome);
    await tester.pump();
    expect(tester.getCenter(find.byKey(_car)), center);
    await showMap(tester, size: size, following: true);
    final car = tester.getCenter(find.byKey(_car));
    expect(car.dy, greaterThan(center.dy));
    expect(car.dy, lessThan(size.height - 140));
    expect(find.byKey(_car), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overview respects insets and tapping a route identifies it', (
    tester,
  ) async {
    camera.overview();
    await showMap(tester, preview: true);
    final a = tester.getCenter(find.byKey(_car));
    final b = tester.getCenter(find.byIcon(Icons.location_on_rounded));
    expect(a.dy, lessThan(844 - 140));
    expect(b.dy, greaterThan(140));
    await tester.tapAt(Offset((a.dx + b.dx) / 2, a.dy));
    expect(route, 1);
    await tester.tapAt(Offset(a.dx, (a.dy + b.dy) / 2));
    expect(route, 0);
  });
}
