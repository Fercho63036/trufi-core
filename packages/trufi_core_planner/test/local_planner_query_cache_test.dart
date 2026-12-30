import 'dart:io';

import 'package:latlong2/latlong.dart';
import 'package:test/test.dart';
import 'package:trufi_core_planner/trufi_core_planner.dart';

// A real search looks up both endpoints. Count these without adding a
// production hook or depending on wall-clock timings.
class _CountingIndex extends GtfsSpatialIndex {
  _CountingIndex(super.stops);

  int lookups = 0;
  bool failNext = false;

  @override
  List<NearbyStop> findNearestStops(
    LatLng location, {
    int maxResults = 10,
    double maxDistance = 1000,
  }) {
    lookups++;
    if (failNext) {
      failNext = false;
      throw StateError('temporary failure');
    }
    return super.findNearestStops(
      location,
      maxResults: maxResults,
      maxDistance: maxDistance,
    );
  }
}

void main() {
  const origin = LatLng(15.29408, 44.26392);
  const destination = LatLng(15.33736, 44.19833);
  final feed = File(
    'test/fixtures/sanaa_issue2_mini.gtfs.zip',
  ).readAsBytesSync();
  final data = GtfsParser.parseFromBytes(feed);
  late LocalPlannerClient client;
  late _CountingIndex spatial;

  void load(GtfsData source, {double transferRadius = 100}) {
    spatial = _CountingIndex(source.stops);
    client.loadFromParsed(
      data: source,
      spatialIndex: spatial,
      routeIndex: GtfsRouteIndex(
        source,
        spatialIndex: spatial,
        transferRadiusMeters: transferRadius,
      ),
    );
  }

  setUp(() {
    client = LocalPlannerClient();
    load(data);
  });

  Future<List<RoutingPath>> search({
    LatLng from = origin,
    LatLng to = destination,
    double walk = 1500,
    int limit = 5,
    int candidates = 150,
    int transfers = 1,
    bool hide = true,
  }) => client.findRoutes(
    origin: from,
    destination: to,
    maxWalkDistance: walk,
    maxResults: limit,
    maxStopCandidates: candidates,
    maxTransfers: transfers,
    directsHideTransfers: hide,
  );

  test(
    'exact repeats reuse a search, each changed input runs the engine',
    () async {
      final first = await search();
      expect(first, isNotEmpty);
      expect(spatial.lookups, 2);
      await search();
      expect(spatial.lookups, 2);
      await search(from: const LatLng(15.294080001, 44.26392));
      await search(from: const LatLng(15.29408, 44.263920001));
      await search(to: const LatLng(15.337360001, 44.19833));
      await search(to: const LatLng(15.33736, 44.198330001));
      await search(walk: 1501);
      await search(limit: 4);
      await search(candidates: 151);
      await search(transfers: 2);
      await search(hide: false);
      expect(spatial.lookups, 20);
    },
  );

  test('mutating a miss or hit cannot corrupt later results', () async {
    final first = await search();
    final expected = first.map((p) => p.toJson()).toList();
    final original = first.first.segments.first;
    final ids = List.of(original.pattern.stopIds);
    final distances = List.of(original.pattern.cumDist);
    final arrivals = List.of(original.pattern.arrivalOffsets);
    final departures = List.of(original.pattern.departureOffsets);
    for (var i = 0; i < 2; i++) {
      final result = i == 0 ? first : await search();
      final segment = result.first.segments.first;
      segment.stops.clear();
      segment.shapePoints.clear();
      segment.pattern.stopIds.clear();
      segment.pattern.cumDist[0] = -1;
      segment.pattern.arrivalOffsets.clear();
      segment.pattern.departureOffsets.clear();
      result.first.segments.clear();
      result.clear();
    }
    final restored = await search();
    expect(restored.map((p) => p.toJson()), expected);
    final segment = restored.first.segments.first;
    expect(segment.pattern.stopIds, ids);
    expect(segment.pattern.cumDist, distances);
    expect(segment.pattern.arrivalOffsets, arrivals);
    expect(segment.pattern.departureOffsets, departures);
    expect(segment.fromIdx, original.fromIdx);
    expect(segment.toIdx, original.toIdx);
    expect(spatial.lookups, 2);
  });

  test('empty, unloaded and failed searches are retried', () async {
    client.clear();
    expect(await search(), isEmpty);
    load(data);
    for (var i = 0; i < 2; i++) {
      expect(await search(to: const LatLng(0, 0)), isEmpty);
    }
    expect(spatial.lookups, 4);
    spatial.failNext = true;
    await expectLater(search(), throwsStateError);
    expect(await search(), isNotEmpty);
    await expectLater(search(transfers: -1), throwsArgumentError);
    expect(spatial.lookups, 7);
  });

  test('reload A → B → A, change index settings and clear', () async {
    expect(await search(), isNotEmpty);
    load(GtfsData.empty);
    expect(await search(), isEmpty);
    load(data);
    expect(await search(), isNotEmpty);
    expect(spatial.lookups, 2);
    load(data, transferRadius: 0);
    await search();
    expect(spatial.lookups, 2);
    client.clear();
    expect(await search(), isEmpty);
    client.loadFromBytes(feed);
    expect(await search(), isNotEmpty);
    client.loadFromBytes(
      File(
        'test/fixtures/sanaa_issue2_two_transfers_mini.gtfs.zip',
      ).readAsBytesSync(),
    );
    final fresh = LocalPlannerClient()
      ..loadFromBytes(
        File(
          'test/fixtures/sanaa_issue2_two_transfers_mini.gtfs.zip',
        ).readAsBytesSync(),
      );
    final expected = await fresh.findRoutes(
      origin: origin,
      destination: destination,
      maxWalkDistance: 1500,
    );
    expect(
      (await search()).map((p) => p.toJson()),
      expected.map((p) => p.toJson()),
    );
    client.loadFromBytes(feed);
    expect(await search(), isNotEmpty);
  });

  test(
    'large geometries evict older results and oversized paths bypass the cache',
    () async {
      GtfsData line(int points) => GtfsData(
        agencies: const [],
        stops: const {
          'a': GtfsStop(id: 'a', name: 'A', lat: 0, lon: 0),
          'b': GtfsStop(id: 'b', name: 'B', lat: 0, lon: 0.1),
        },
        routes: const {
          'r': GtfsRoute(
            id: 'r',
            shortName: '1',
            longName: 'One',
            type: GtfsRouteType.bus,
          ),
        },
        trips: const {
          't': GtfsTrip(id: 't', routeId: 'r', serviceId: 's', shapeId: 'line'),
        },
        stopTimes: const [
          GtfsStopTime(tripId: 't', stopId: 'a', stopSequence: 1),
          GtfsStopTime(tripId: 't', stopId: 'b', stopSequence: 2),
        ],
        calendars: const {},
        calendarDates: const [],
        frequencies: const [],
        shapes: {
          'line': GtfsShape(
            id: 'line',
            points: [
              for (var i = 0; i < points; i++)
                GtfsShapePoint(
                  shapeId: 'line',
                  lat: 0,
                  lon: i / (points - 1) * 0.1,
                  sequence: i,
                ),
            ],
          ),
        },
      );
      Future<List<RoutingPath>> trip(int limit) => search(
        from: const LatLng(0, 0),
        to: const LatLng(0, 0.1),
        limit: limit,
      );
      load(line(30000));
      expect(
        (await trip(1)).single.segments.single.shapePoints.length,
        greaterThan(25000),
      );
      await trip(2);
      await trip(2);
      expect(spatial.lookups, 4);
      await trip(1);
      expect(spatial.lookups, 6);
      load(line(50002));
      await trip(1);
      await trip(1);
      expect(spatial.lookups, 4);
    },
  );

  test('A → B → A promotes A and evicts B after a ninth query', () async {
    final a = search();
    final b = search(from: destination, to: origin);
    final again = search();
    expect(
      (await a).map((p) => p.toJson()),
      (await again).map((p) => p.toJson()),
    );
    expect(await b, isNotEmpty);
    expect(spatial.lookups, 4);
    for (var i = 1; i <= 7; i++) {
      expect(await search(walk: 1500 + i.toDouble()), isNotEmpty);
    }
    await search();
    expect(spatial.lookups, 18);
    await search(from: destination, to: origin);
    expect(spatial.lookups, 20);
  });
}
