import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/src/trufibol/departure_v2_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/departure_v2_preparation.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_identity.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_geometry.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_route_approach.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_v2_approach.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

LatLng _point(double x, [double y = 0]) => LatLng(y / 111195, x / 111195);

DepartureV2VehicleSelection _selection(
  List<LatLng>? shape,
  DepartureV2Point board, {
  List<LatLng>? planned,
}) {
  final route = planned ?? [_point(100), _point(300)];
  final leg = routing.Leg(
    mode: 'BUS',
    startTime: DateTime.utc(2026),
    endTime: DateTime.utc(2026),
    duration: Duration.zero,
    distance: 0,
    transitLeg: true,
    decodedPoints: route,
    fromPlace: routing.Place(
      name: 'board',
      lat: route.first.latitude,
      lon: route.first.longitude,
    ),
    toPlace: routing.Place(
      name: 'alight',
      lat: route.last.latitude,
      lon: route.last.longitude,
    ),
    route: const routing.Route(id: 'test', color: '673AB7'),
  );
  final itinerary = routing.Itinerary(
    startTime: DateTime.utc(2026),
    endTime: DateTime.utc(2026),
    duration: Duration.zero,
    walkTime: Duration.zero,
    walkDistance: 0,
    legs: [leg],
  );
  final geometry = shape == null
      ? null
      : TrufiBolRouteGeometry(points: shape, attribution: 'source');
  final result = DepartureV2Result(osm: 101, board: board);
  final now = DateTime.utc(2026);
  return DepartureV2VehicleSelection(
    context: DepartureV2RouteContext(
      itinerary: itinerary,
      leg: leg,
      identity: TrufiBolItineraryIdentity(osm: 101, geometry: geometry),
    ),
    result: result,
    vehicle: const DepartureV2Vehicle(
      plate: 'TEST',
      etaMin: 1,
      etaTime: '12:00',
      distanceM: 0,
    ),
    snapshot: DataSnapshot(
      data: DepartureV2Response(
        time: now,
        origin: board,
        nextUpdateS: 15,
        results: [result],
      ),
      fetchedAt: now,
      expiresAt: now.add(const Duration(seconds: 15)),
    ),
  );
}

void main() {
  final shape = [_point(0), _point(100), _point(300), _point(400)];

  test('board before planned leg keeps approach and continuous main', () {
    final selection = _selection(
      shape,
      const DepartureV2Point(lat: 0, lon: 50 / 111195),
    );
    final approach = buildTrufiBolV2Approach(selection)!;
    final display = buildTrufiBolV2RouteDisplay(selection)!;
    expect(approach.color, '673AB7');
    expect(approach.attribution, 'source');
    expect(approach.segments.single.first, _point(0));
    expect(
      approach.segments.single.last.longitude,
      closeTo(_point(50).longitude, 1e-12),
    );
    expect(display.approach.segments.last.last, display.main.first);
    expect(display.main.last, _point(300));
    expect(() => display.main.clear(), throwsUnsupportedError);
  });

  test('board inside planned leg advances main without reversing it', () {
    final selection = _selection(
      shape,
      const DepartureV2Point(lat: 0, lon: 150 / 111195),
    );
    final display = buildTrufiBolV2RouteDisplay(selection)!;
    expect(display.approach.segments.last.last, display.main.first);
    expect(display.main.first.longitude, closeTo(_point(150).longitude, 1e-12));
    expect(display.main.last, _point(300));
  });

  test('adjacent vertex projections count as one candidate', () {
    final selection = _selection(
      shape,
      const DepartureV2Point(lat: 0, lon: 100 / 111195),
    );
    final approach = buildTrufiBolV2Approach(selection)!;
    expect(
      approach.segments.last.last.longitude,
      closeTo(_point(100).longitude, 1e-12),
    );
  });

  test('separate visits to one boarding point remain ambiguous', () {
    final selection = _selection(
      [
        _point(-200),
        _point(0),
        _point(200),
        _point(200, 200),
        _point(0, 200),
        _point(0),
        _point(200, -200),
        _point(400, -200),
      ],
      const DepartureV2Point(lat: 0, lon: 0),
      planned: [_point(200, -200), _point(400, -200)],
    );
    expect(
      clipTrufiBolApproach(
        selection.context.identity.geometry!,
        selection.context.leg,
      ),
      isNotNull,
    );
    expect(buildTrufiBolV2Approach(selection), isNull);
  });

  test('near and distant lateral boarding retain the 15 metre rule', () {
    final near = _selection(
      shape,
      const DepartureV2Point(lat: 14.99 / 111195, lon: 50 / 111195),
    );
    final far = _selection(
      shape,
      const DepartureV2Point(lat: 15.01 / 111195, lon: 50 / 111195),
    );
    expect(buildTrufiBolV2Approach(near), isNotNull);
    expect(buildTrufiBolV2Approach(far), isNull);
    expect(buildTrufiBolV2RouteDisplay(far), isNull);
  });

  test('invalid board and missing geometry fail closed', () {
    for (final board in [
      const DepartureV2Point(lat: double.nan, lon: 0),
      const DepartureV2Point(lat: 85, lon: 0),
      const DepartureV2Point(lat: 0, lon: 180.01),
    ]) {
      final selection = _selection(shape, board);
      expect(buildTrufiBolV2Approach(selection), isNull);
      expect(buildTrufiBolV2RouteDisplay(selection), isNull);
    }
    final missing = _selection(null, const DepartureV2Point(lat: 0, lon: 0));
    expect(buildTrufiBolV2Approach(missing), isNull);
    expect(buildTrufiBolV2RouteDisplay(missing), isNull);
  });

  test('ambiguous or incomplete geometry does not invent a display', () {
    final board = const DepartureV2Point(lat: 0, lon: 50 / 111195);
    for (final points in <List<LatLng>>[
      [],
      [_point(0)],
      [_point(0), _point(100), _point(200), _point(100), _point(300)],
    ]) {
      final selection = _selection(points, board);
      expect(buildTrufiBolV2RouteDisplay(selection), isNull);
    }
  });
}
