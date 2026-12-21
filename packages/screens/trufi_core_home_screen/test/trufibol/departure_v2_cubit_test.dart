import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/src/trufibol/alternatives_preparation.dart';
import 'package:trufi_core_home_screen/src/trufibol/departure_v2_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/departure_v2_preparation.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'alternatives_preparation_test.dart' show FakeId, FakeLocation;
import 'departure_v2_preparation_test.dart' show Resolver;
import 'itinerary_integration_test.dart' show itinerary;

class FakeRepository implements TrufiBolDeparturesV2Repository {
  FakeRepository(this.now);
  DateTime Function() now;
  final calls = <List<int>>[];
  final positions = <LatLng?>[];
  Completer<DataSnapshot<DepartureV2Response>>? pending;
  TrufiBolException? failure;
  DataSnapshot<DepartureV2Response>? overrideSnapshot;

  @override
  Future<DataSnapshot<DepartureV2Response>> getDeparturesV2({
    required double lat,
    required double lon,
    required List<int> osm,
    double? fromLat,
    double? fromLon,
    bool refresh = false,
  }) async {
    calls.add(List.of(osm));
    positions.add(fromLat == null ? null : LatLng(fromLat, fromLon!));
    if (pending != null) return pending!.future;
    if (failure != null) throw failure!;
    if (overrideSnapshot != null) return overrideSnapshot!;
    return response(osm, now());
  }
}

DataSnapshot<DepartureV2Response> response(List<int> ids, DateTime now) =>
    DataSnapshot(
      fetchedAt: now,
      expiresAt: now.add(const Duration(seconds: 15)),
      data: DepartureV2Response(
        time: now,
        origin: const DepartureV2Point(lat: -17, lon: -66),
        nextUpdateS: 15,
        walk: const DepartureV2Walk(distanceM: 20, walkMin: 2),
        results: [
          for (final id in ids)
            DepartureV2Result(
              osm: id,
              error: id == 2 ? 'unknown_osm' : null,
              board: const DepartureV2Point(lat: -17, lon: -66),
              next: id == 1
                  ? [
                      const DepartureV2Vehicle(
                        plate: 'ABC',
                        etaMin: 2,
                        etaTime: '12:00',
                        distanceM: 50,
                        leaveInMin: 1,
                        reachable: true,
                      ),
                    ]
                  : [],
            ),
        ],
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeLocation location;
  late Resolver resolver;
  late AlternativesPreparation alternatives;
  late FakeRepository repository;
  late DepartureV2Cubit cubit;
  var now = DateTime.utc(2025);
  const origin = LatLng(-17, -66);

  setUp(() {
    now = DateTime.utc(2025);
    location = FakeLocation();
    resolver = Resolver();
    alternatives = AlternativesPreparation(
      locationService: location,
      deviceIdService: FakeId(),
      resolver: resolver,
    );
    repository = FakeRepository(() => now);
    cubit = DepartureV2Cubit(
      preparation: DepartureV2Preparation(alternatives),
      repository: repository,
      clock: () => now,
    );
  });
  tearDown(() async {
    await cubit.close();
    alternatives.dispose();
    location.dispose();
  });

  testWidgets(
    'processes batches once, preserves V2 data and expiry without GPS',
    (tester) async {
      final trips = List.generate(22, (_) => itinerary());
      for (var i = 0; i < trips.length; i++) {
        resolver.ids[trips[i].legs.first] = i < 21 ? i + 1 : 1;
      }
      final operation = cubit.select(itineraries: trips, origin: origin);
      await tester.pump();
      expect(repository.calls, hasLength(1));
      expect(repository.calls.first, hasLength(20));
      expect(repository.positions.single, isNull);
      expect(location.reads, 0);
      expect(cubit.state.routes[1]!.result.next.single.plate, 'ABC');
      expect(cubit.state.routes[1]!.result.next.single.reachable, isTrue);
      expect(cubit.state.routes[1]!.snapshot.data.walk!.walkMin, 2);
      expect(cubit.state.routes[2]!.result.error, 'unknown_osm');
      expect(cubit.state.routes[3]!.hasNoVehicles, isTrue);
      now = now.add(const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 15));
      await operation;
      expect(repository.calls, hasLength(2));
      expect(repository.calls.last, [21]);
      expect(cubit.state.routes[1]!.isStaleAt(now), isTrue);
      expect(cubit.state.routes[21]!.isStaleAt(now), isFalse);
      await tester.pump(const Duration(minutes: 1));
      expect(repository.calls, hasLength(2));
    },
  );

  testWidgets('reports pending batches without replacing earlier routes', (
    tester,
  ) async {
    final trips = List.generate(21, (_) => itinerary());
    for (var i = 0; i < trips.length; i++) {
      resolver.ids[trips[i].legs.first] = i + 1;
    }
    final operation = cubit.select(itineraries: trips, origin: origin);
    await tester.pump();
    expect(cubit.state.routes, hasLength(20));
    expect(cubit.state.loading, isTrue);
    expect(cubit.state.pendingBatches, 1);
    final firstRoute = cubit.state.routes[1];
    expect(repository.calls, hasLength(1));
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    expect(repository.calls, hasLength(2));
    await tester.pump();
    expect(cubit.state.routes, hasLength(21));
    await operation;
    expect(cubit.state.loading, isFalse);
    expect(cubit.state.pendingBatches, 0);
    expect(identical(cubit.state.routes[1], firstRoute), isTrue);
    expect(repository.calls.last, [21]);
  });

  testWidgets('cancel and replacement discard previous pending responses', (
    tester,
  ) async {
    final old = itinerary();
    final next = itinerary();
    resolver.ids[old.legs.first] = 1;
    resolver.ids[next.legs.first] = 3;
    final pending = Completer<DataSnapshot<DepartureV2Response>>();
    repository.pending = pending;
    final first = cubit.select(itineraries: [old], origin: origin);
    await tester.pump();
    repository.pending = null;
    await cubit.select(
      itineraries: [next],
      origin: origin,
      userLocation: const LatLng(-17.1, -66.1),
    );
    pending.complete(response([1], now));
    await first;
    expect(cubit.state.routes.keys, [3]);
    expect(repository.positions.last, const LatLng(-17.1, -66.1));
    cubit.cancel();
    expect(cubit.state.routes, isEmpty);
  });

  testWidgets('cancellation stops waiting for the next batch', (tester) async {
    final trips = List.generate(21, (_) => itinerary());
    for (var i = 0; i < trips.length; i++) {
      resolver.ids[trips[i].legs.first] = i + 1;
    }
    final operation = cubit.select(itineraries: trips, origin: origin);
    await tester.pump();
    cubit.cancel();
    await operation;
    await tester.pump(const Duration(seconds: 30));
    expect(repository.calls, hasLength(1));
    expect(cubit.state.routes, isEmpty);
  });

  testWidgets('HTTP errors stop and preserve earlier batch', (tester) async {
    final trips = List.generate(21, (_) => itinerary());
    for (var i = 0; i < trips.length; i++) {
      resolver.ids[trips[i].legs.first] = i + 1;
    }
    final operation = cubit.select(itineraries: trips, origin: origin);
    await tester.pump();
    repository.failure = TrufiBolException(
      TrufiBolErrorKind.rateLimited,
      statusCode: 429,
      retryAt: now.add(const Duration(seconds: 30)),
    );
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    await operation;
    expect(cubit.state.routes, hasLength(20));
    expect(cubit.state.error!.statusCode, 429);
    expect(cubit.state.errorBatch, [21]);
    await tester.pump(const Duration(minutes: 1));
    expect(repository.calls, hasLength(2));
  });

  testWidgets('local coordinator deadline waits before completing the batch', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    repository.failure = TrufiBolException(
      TrufiBolErrorKind.rateLimited,
      retryAt: now.add(const Duration(seconds: 15)),
    );
    final operation = cubit.select(itineraries: [trip], origin: origin);
    await tester.pump();
    expect(cubit.state.loading, isTrue);
    expect(repository.calls, hasLength(1));
    repository.failure = null;
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    await operation;
    expect(repository.calls, hasLength(2));
    expect(cubit.state.routes.keys, [1]);
  });

  testWidgets('cancel resolves a pending local coordinator wait', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    repository.failure = TrufiBolException(
      TrufiBolErrorKind.rateLimited,
      retryAt: now.add(const Duration(seconds: 15)),
    );
    final operation = cubit.select(itineraries: [trip], origin: origin);
    await tester.pump();
    expect(repository.calls, hasLength(1));
    cubit.cancel();
    await operation;
    now = now.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    expect(repository.calls, hasLength(1));
    expect(cubit.state.routes, isEmpty);
    expect(cubit.state.loading, isFalse);
  });

  testWidgets('invalidates a pending itinerary resolution', (tester) async {
    final trip = itinerary();
    resolver.delayed = Completer();
    final operation = cubit.select(itineraries: [trip], origin: origin);
    await tester.pump();
    cubit.cancel();
    resolver.delayed!.complete(null);
    await operation;
    expect(repository.calls, isEmpty);
    expect(cubit.state.loading, isFalse);
  });

  testWidgets('retains cached data and reports refresh failure', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    await cubit.select(itineraries: [trip], origin: origin);
    final previous = cubit.state.routes[1]!.snapshot;
    now = now.add(const Duration(seconds: 20));
    repository.overrideSnapshot = previous.cached(
      error: const TrufiBolException(TrufiBolErrorKind.network),
    );
    await cubit.refresh();
    expect(cubit.state.routes[1]!.isStaleAt(now), isTrue);
    expect(
      cubit.state.routes[1]!.snapshot.refreshError!.kind,
      TrufiBolErrorKind.network,
    );
    expect(cubit.state.error!.kind, TrufiBolErrorKind.network);
  });
  testWidgets('automatic refresh respects deadlines and activity', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    await cubit.select(itineraries: [trip], origin: origin);
    cubit.setActivity(panelOpen: true, foreground: true);
    now = now.add(const Duration(seconds: 14));
    await tester.pump(const Duration(seconds: 14));
    expect(repository.calls, hasLength(1));
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(repository.calls, hasLength(2));
    cubit.setActivity(panelOpen: false, foreground: true);
    now = now.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    expect(repository.calls, hasLength(2));
    cubit.setActivity(panelOpen: true, foreground: true);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.calls, hasLength(3));
    cubit.setActivity(panelOpen: true, foreground: false);
    now = now.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    expect(repository.calls, hasLength(3));
    cubit.cancel();
    cubit.setActivity(panelOpen: true, foreground: true);
    await tester.pump(const Duration(minutes: 1));
    expect(repository.calls, hasLength(3));
  });

  testWidgets('automatic retry honors Retry-After and keeps selection', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    await cubit.select(itineraries: [trip], origin: origin);
    final route = cubit.state.routes[1]!;
    expect(cubit.selectVehicle(route, route.result.next.single), isTrue);
    cubit.setActivity(panelOpen: true, foreground: true);
    repository.failure = TrufiBolException(
      TrufiBolErrorKind.rateLimited,
      statusCode: 429,
      retryAt: now.add(const Duration(seconds: 45)),
    );
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(cubit.state.error?.statusCode, 429);
    expect(cubit.state.selectedVehicle?.vehicle.plate, 'ABC');
    repository.failure = null;
    now = now.add(const Duration(seconds: 29));
    await tester.pump(const Duration(seconds: 29));
    expect(repository.calls, hasLength(2));
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(repository.calls, hasLength(3));
    expect(cubit.state.selectedVehicle?.vehicle.plate, 'ABC');
    expect(cubit.state.selectedVehicle?.missing, isFalse);
    cubit.setActivity(panelOpen: false, foreground: true);
  });

  testWidgets('closing panel discards pending automatic response', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    await cubit.select(itineraries: [trip], origin: origin);
    final previous = cubit.state.routes[1];
    final pending = Completer<DataSnapshot<DepartureV2Response>>();
    repository.pending = pending;
    cubit.setActivity(panelOpen: true, foreground: true);
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    expect(repository.calls, hasLength(2));
    cubit.setActivity(panelOpen: false, foreground: true);
    pending.complete(response([1], now));
    await tester.pump();
    expect(identical(cubit.state.routes[1], previous), isTrue);
    expect(cubit.state.loading, isFalse);
  });
  testWidgets('server update interval and empty result retain identity', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    final first = response([1], now);
    repository.overrideSnapshot = DataSnapshot(
      fetchedAt: now,
      expiresAt: now.add(const Duration(seconds: 40)),
      data: DepartureV2Response(
        time: now,
        origin: first.data.origin,
        nextUpdateS: 40,
        results: first.data.results,
      ),
    );
    await cubit.select(itineraries: [trip], origin: origin);
    final route = cubit.state.routes[1]!;
    cubit.selectVehicle(route, route.result.next.single);
    cubit.setActivity(panelOpen: true, foreground: true);
    now = now.add(const Duration(seconds: 39));
    await tester.pump(const Duration(seconds: 39));
    expect(repository.calls, hasLength(1));
    final empty = response([3], now);
    repository.overrideSnapshot = DataSnapshot(
      fetchedAt: now,
      expiresAt: now.add(const Duration(seconds: 15)),
      data: DepartureV2Response(
        time: now,
        origin: empty.data.origin,
        nextUpdateS: 15,
        results: [
          DepartureV2Result(
            osm: 1,
            board: const DepartureV2Point(lat: -17, lon: -66),
            next: const [],
          ),
        ],
      ),
    );
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(repository.calls, hasLength(2));
    expect(cubit.state.routes[1]!.hasNoVehicles, isTrue);
    expect(cubit.state.selectedVehicle!.vehicle.plate, 'ABC');
    expect(cubit.state.selectedVehicle!.missing, isTrue);
    cubit.setActivity(panelOpen: false, foreground: true);
  });

  testWidgets('background invalidates an initial reply and resumes safely', (
    tester,
  ) async {
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    final pending = Completer<DataSnapshot<DepartureV2Response>>();
    repository.pending = pending;
    final operation = cubit.select(itineraries: [trip], origin: origin);
    await tester.pump();
    cubit.setActivity(panelOpen: false, foreground: false);
    pending.complete(response([1], now));
    await operation;
    expect(cubit.state.routes, isEmpty);
    repository.pending = null;
    cubit.setActivity(panelOpen: false, foreground: true);
    await tester.pump();
    expect(cubit.state.routes.keys, [1]);
  });

  testWidgets('background releases a batch wait and resumes from first batch', (
    tester,
  ) async {
    final trips = List.generate(21, (_) => itinerary());
    for (var i = 0; i < trips.length; i++) {
      resolver.ids[trips[i].legs.first] = i + 1;
    }
    final operation = cubit.select(itineraries: trips, origin: origin);
    await tester.pump();
    expect(repository.calls, hasLength(1));
    cubit.setActivity(panelOpen: false, foreground: false);
    await operation;
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    expect(repository.calls, hasLength(1));
    cubit.setActivity(panelOpen: false, foreground: true);
    await tester.pump();
    expect(repository.calls, hasLength(2));
    expect(repository.calls.last, hasLength(20));
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    expect(repository.calls, hasLength(3));
    expect(repository.calls.last, [21]);
    expect(cubit.state.routes, hasLength(21));
  });
}
