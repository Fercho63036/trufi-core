import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_planner/trufi_core_planner.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

void main() {
  final provider = TrufiPlannerProvider(
    config: const TrufiPlannerConfig.local(gtfsAsset: 'assets/unused.zip'),
  );
  const from = RoutingLocation(
    position: LatLng(0, -0.001),
    description: 'Home',
  );
  const to = RoutingLocation(position: LatLng(0, 0.021), description: 'Work');
  final start = DateTime(2026, 12, 30, 8);
  const a = GtfsStop(id: 'a', name: 'A', lat: 0, lon: 0);
  const b = GtfsStop(id: 'b', name: 'B', lat: 0, lon: 0.01);
  const c = GtfsStop(id: 'c', name: 'C', lat: 0, lon: 0.02);
  const across = GtfsStop(id: 'd', name: 'D', lat: 0.0002, lon: 0.01);

  RoutingSegment segment(
    String id,
    List<GtfsStop> stops,
    List<LatLng> points,
  ) => RoutingSegment(
    route: GtfsRoute(
      id: id,
      shortName: id,
      longName: 'Line $id',
      type: GtfsRouteType.bus,
    ),
    fromStop: stops.first,
    toStop: stops.last,
    stopCount: stops.length,
    stops: stops,
    pattern: RoutePattern(
      routeId: id,
      stopIds: stops.map((s) => s.id).toList(),
    ),
    shapePoints: points,
    scheduledDuration: const Duration(minutes: 5),
  );

  RoutingPath path(List<RoutingSegment> segments) => RoutingPath(
    originWalkDistance: 111,
    originStop: segments.first.fromStop,
    segments: segments,
    destinationStop: segments.last.toStop,
    destinationWalkDistance: 111,
    score: 0,
  );

  List<Itinerary> compareWithIndividualConversion(List<RoutingPath> paths) {
    final actual = provider.convertPathsToItineraries(paths, from, to, start);
    expect(actual, hasLength(paths.length));
    for (var i = 0; i < paths.length; i++) {
      final expected = provider.convertToItinerary(paths[i], from, to, start);
      expect(actual[i].toJson(), expected.toJson());
      for (var j = 0; j < expected.legs.length; j++) {
        final leg = actual[i].legs[j];
        final reference = expected.legs[j];
        expect(leg.distance, reference.distance);
        expect(leg.encodedPoints, reference.encodedPoints);
        expect(leg.decodedPoints, orderedEquals(reference.decodedPoints));
      }
    }
    return actual;
  }

  test('identical shapes share the encoding and keep independent points', () {
    final points = [a.position, b.position, c.position];
    final results = compareWithIndividualConversion([
      path([
        segment('1', [a, b, c], points),
      ]),
      path([
        segment('2', [a, c], List.of(points)),
      ]),
    ]);
    final first = results.first.legs[1];
    final second = results.last.legs[1];
    expect(second.encodedPoints, same(first.encodedPoints));
    expect(second.decodedPoints, isNot(same(first.decodedPoints)));
    first.decodedPoints.removeAt(1);
    expect(
      second.decodedPoints,
      orderedEquals([a.position, b.position, c.position]),
    );
  });

  test('equal endpoints and counts do not hide a different interior', () {
    final results = compareWithIndividualConversion([
      path([
        segment('1', [a, c], [a.position, b.position, c.position]),
      ]),
      path([
        segment(
          '1',
          [a, c],
          [a.position, const LatLng(0.004, 0.01), c.position],
        ),
      ]),
    ]);
    expect(
      results.first.legs[1].distance,
      isNot(results.last.legs[1].distance),
    );
    expect(
      results.first.legs[1].encodedPoints,
      isNot(results.last.legs[1].encodedPoints),
    );
  });

  test('circular routes preserve direction and repeated stops', () {
    final loop = [a.position, b.position, const LatLng(0.01, 0.01), a.position];
    compareWithIndividualConversion([
      path([
        segment('1', [a, b, a], loop),
      ]),
      path([
        segment('1', [a, b, a], loop.reversed.toList()),
      ]),
    ]);
  });

  test('empty shapes use stop positions and preserve the transfer walk', () {
    final results = compareWithIndividualConversion([
      path([
        segment('1', [a, b], []),
        segment('2', [across, c], []),
      ]),
      path([
        segment('3', [a, b, c], []),
      ]),
    ]);
    final legs = results.first.legs;
    expect(legs.map((l) => l.mode), ['WALK', 'BUS', 'WALK', 'BUS', 'WALK']);
    expect(legs[2].decodedPoints, [b.position, across.position]);
    expect(results.last.legs[1].decodedPoints, [
      a.position,
      b.position,
      c.position,
    ]);
  });

  test('each conversion uses the current date and location names', () {
    final points = [a.position, b.position, c.position];
    final paths = [
      path([
        segment('1', [a, c], points),
      ]),
      path([
        segment('2', [a, c], List.of(points)),
      ]),
    ];
    final first = provider.convertPathsToItineraries(paths, from, to, start);
    final next = start.add(const Duration(days: 1));
    final second = provider.convertPathsToItineraries(
      paths,
      RoutingLocation(position: from.position, description: 'School'),
      RoutingLocation(position: to.position, description: 'Park'),
      next,
    );
    for (final itinerary in second) {
      expect(itinerary.startTime, next);
      expect(itinerary.legs.first.fromPlace?.name, 'School');
      expect(itinerary.legs.last.toPlace?.name, 'Park');
    }
    expect(first.first.startTime, start);
    expect(first.first.legs.first.fromPlace?.name, 'Home');
  });
}
