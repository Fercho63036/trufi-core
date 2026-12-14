import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_planner/trufi_core_planner.dart';

GtfsData dataWith({
  Map<String, GtfsTrip>? trips,
  Map<String, GtfsShape>? shapes,
}) => GtfsData(
  agencies: const [],
  stops: const {},
  routes: const {},
  trips:
      trips ??
      {
        'trip-a': const GtfsTrip(
          id: 'trip-a',
          routeId: 'same-name',
          serviceId: 'all',
          shapeId: 'shape-a',
        ),
        'trip-b': const GtfsTrip(
          id: 'trip-b',
          routeId: 'same-name',
          serviceId: 'all',
          shapeId: 'shape-b',
        ),
        'trip-c': const GtfsTrip(
          id: 'trip-c',
          routeId: 'same-name',
          serviceId: 'all',
          shapeId: 'shape-a',
        ),
      },
  stopTimes: const [],
  calendars: const {},
  calendarDates: const [],
  frequencies: const [],
  shapes:
      shapes ??
      {'shape-a': shape('shape-a'), 'shape-b': shape('shape-b', offset: .01)},
);

GtfsShape shape(String id, {double offset = 0}) => GtfsShape(
  id: id,
  points: [
    GtfsShapePoint(shapeId: id, lat: -17.39 + offset, lon: -66.15, sequence: 1),
    GtfsShapePoint(shapeId: id, lat: -17.38 + offset, lon: -66.14, sequence: 2),
  ],
);

void main() {
  test(
    'explicit identity follows shapeId, separating same-name variants',
    () async {
      final resolver = GtfsTrufiBolGeometryResolver(
        loadData: () async => dataWith(),
        validatedTripsByOsm: {
          101: {'trip-a'},
          102: {'trip-b'},
        },
      );
      final a = await resolver.resolve(101);
      final b = await resolver.resolve(102);
      expect(a!.points, shape('shape-a').polyline);
      expect(b!.points, isNot(a.points));
      expect(await resolver.resolve(999), isNull);
    },
  );

  test('shared shape is accepted; conflicting identities are not', () async {
    final resolver = GtfsTrufiBolGeometryResolver(
      loadData: () async => dataWith(),
      validatedTripsByOsm: {
        101: {'trip-a', 'trip-c'},
        102: {'trip-a', 'trip-b'},
        103: {'missing'},
      },
    );
    expect(await resolver.resolve(101), isNotNull);
    expect(await resolver.resolve(102), isNull);
    expect(await resolver.resolve(103), isNull);
  });

  test('missing shapes and invalid coordinates never draw a route', () async {
    for (final shapes in <Map<String, GtfsShape>>[
      {},
      {'shape-a': const GtfsShape(id: 'shape-a', points: [])},
      {
        'shape-a': const GtfsShape(
          id: 'shape-a',
          points: [
            GtfsShapePoint(shapeId: 'shape-a', lat: 95, lon: 0, sequence: 1),
            GtfsShapePoint(shapeId: 'shape-a', lat: 0, lon: 0, sequence: 2),
          ],
        ),
      },
    ]) {
      final resolver = GtfsTrufiBolGeometryResolver(
        loadData: () async => dataWith(shapes: shapes),
        validatedTripsByOsm: {
          101: {'trip-a'},
        },
      );
      expect(await resolver.resolve(101), isNull);
    }
  });

  test('concurrent lookups share data and cached results', () async {
    var loads = 0;
    final resolver = GtfsTrufiBolGeometryResolver(
      loadData: () async {
        loads++;
        return dataWith();
      },
      validatedTripsByOsm: {
        101: {'trip-a'},
        102: {'trip-b'},
      },
    );
    final results = await Future.wait([
      resolver.resolve(101),
      resolver.resolve(102),
      resolver.resolve(101),
    ]);
    expect(loads, 1);
    expect(identical(results.first, results.last), isTrue);
  });

  test('failed geometry loading remains an optional, cached absence', () async {
    var loads = 0;
    final resolver = GtfsTrufiBolGeometryResolver(
      loadData: () async {
        loads++;
        throw StateError('fixture');
      },
      validatedTripsByOsm: {
        101: {'trip-a'},
      },
    );
    expect(await resolver.resolve(101), isNull);
    expect(await resolver.resolve(101), isNull);
    expect(loads, 1);
  });

  test('Cochabamba adapter rejects a different identity table', () async {
    final resolver = GtfsTrufiBolGeometryResolver.cochabamba(
      loadData: () async => dataWith(),
    );
    expect(await resolver.resolve(10692381), isNull);
  });

  final feed = File('../../../../trufi-app/assets/routing/cochabamba.gtfs.zip');
  test(
    'validated mapping resolves actual trufi-app feed without copying its ZIP',
    () async {
      final data = GtfsParser.parseFromBytes(await feed.readAsBytes());
      final resolver = GtfsTrufiBolGeometryResolver.cochabamba(
        loadData: () async => data,
      );
      final geometry = await resolver.resolve(10692381);
      expect(
        geometry!.points,
        data.shapes[data.trips['10692381']!.shapeId]!.polyline,
      );
      expect(await resolver.resolve(9124195), isNotNull);
      expect(await resolver.resolve(9118541), isNotNull);
      expect(await resolver.resolve(99999999), isNull);
    },
    skip: !feed.existsSync()
        ? 'Read-only trufi-app feed is not available in this checkout'
        : false,
  );
}
