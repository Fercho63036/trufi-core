import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_departures_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_arrivals.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_panel.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../support/home_harness.dart';
import 'fakes.dart';
import 'geometry_test.dart' show dataWith, shape;
import 'package:trufi_core_planner/trufi_core_planner.dart'
    show GtfsShape, GtfsShapePoint;

const boarding = LatLng(-17.39, -66.15);
const alighting = LatLng(-17.38, -66.14);

routing.Leg transit({
  List<String> ids = const ['trip-a'],
  String? shapeId = 'shape-a',
}) => routing.Leg(
  mode: 'BUS',
  startTime: fixtureTime,
  endTime: fixtureTime.add(const Duration(minutes: 10)),
  duration: const Duration(minutes: 10),
  distance: 1000,
  transitLeg: true,
  candidateTripIds: ids,
  shapeId: shapeId,
  route: const routing.Route(
    id: 'same-name',
    gtfsId: 'same-name',
    shortName: '010',
  ),
  fromPlace: const routing.Place(name: 'Board here', lat: -17.39, lon: -66.15),
  toPlace: const routing.Place(name: 'Get off here', lat: -17.38, lon: -66.14),
  decodedPoints: const [boarding, alighting],
);

routing.Itinerary itinerary({List<routing.Leg>? legs}) => routing.Itinerary(
  startTime: fixtureTime,
  endTime: fixtureTime.add(const Duration(minutes: 10)),
  duration: const Duration(minutes: 10),
  walkTime: Duration.zero,
  walkDistance: 0,
  legs: legs ?? [transit()],
);

GtfsTrufiBolGeometryResolver identityResolver({bool withPrefix = false}) =>
    GtfsTrufiBolGeometryResolver(
      loadData: () async => dataWith(
        shapes: withPrefix
            ? {
                'shape-a': GtfsShape(
                  id: 'shape-a',
                  points: [
                    const GtfsShapePoint(
                      shapeId: 'shape-a',
                      lat: -17.392,
                      lon: -66.152,
                      sequence: 0,
                    ),
                    const GtfsShapePoint(
                      shapeId: 'shape-a',
                      lat: -17.39,
                      lon: -66.15,
                      sequence: 1,
                    ),
                    const GtfsShapePoint(
                      shapeId: 'shape-a',
                      lat: -17.38,
                      lon: -66.14,
                      sequence: 2,
                    ),
                    const GtfsShapePoint(
                      shapeId: 'shape-a',
                      lat: -17.378,
                      lon: -66.138,
                      sequence: 3,
                    ),
                  ],
                ),
                'shape-b': shape('shape-b', offset: .01),
              }
            : null,
      ),
      validatedTripsByOsm: {
        101: {'trip-a', 'trip-c'},
        102: {'trip-b'},
      },
    );

HomeScreenTrufiBolConfig itineraryConfig(
  FakeTrufiBolRepository repo, {
  TrufiBolClock? clock,
}) => HomeScreenTrufiBolConfig(
  repository: repo,
  clock: clock ?? () => fixtureTime,
  geometryResolver: identityResolver(),
  notices: TrufiBolNoticesConfig(municipio: 1),
);

FakeTrufiBolRepository itineraryRepository() =>
    FakeTrufiBolRepository()
      ..onDeparture = (call) async => snapshot(
        DepartureResponse(
          ok: true,
          time: fixtureTime,
          origin: DepartureOrigin(lat: call.lat, lon: call.lon, radiusM: 0),
          lines: [
            departureLine(osm: call.osm!, stop: false, next: [arrival(eta: 7)]),
          ],
        ),
      );

class IntegratedV2Repository extends FakeTrufiBolRepository
    implements TrufiBolDeparturesV2Repository {
  final requests = <(double, double, List<int>, double?, double?)>[];
  Completer<DataSnapshot<DepartureV2Response>>? pending;
  bool fail = false;
  bool empty = false;

  @override
  Future<DataSnapshot<DepartureV2Response>> getDeparturesV2({
    required double lat,
    required double lon,
    required List<int> osm,
    double? fromLat,
    double? fromLon,
    bool refresh = false,
  }) async {
    requests.add((lat, lon, List.of(osm), fromLat, fromLon));
    if (pending case final wait?) return wait.future;
    if (fail) throw const TrufiBolException(TrufiBolErrorKind.network);
    return responseFor(osm, lat, lon, empty: empty);
  }
}

DataSnapshot<DepartureV2Response> responseFor(
  List<int> osm,
  double lat,
  double lon, {
  bool empty = false,
  String plate = 'V2-123',
}) {
  final now = DateTime.now();
  return DataSnapshot(
    fetchedAt: now,
    expiresAt: now.add(const Duration(seconds: 15)),
    data: DepartureV2Response(
      time: now,
      origin: DepartureV2Point(lat: lat, lon: lon),
      nextUpdateS: 15,
      results: [
        for (final id in osm)
          DepartureV2Result(
            osm: id,
            line: '010',
            to: 'Centro',
            board: const DepartureV2Point(lat: -17.39, lon: -66.15),
            next: empty
                ? const []
                : [
                    DepartureV2Vehicle(
                      plate: plate,
                      etaMin: 3,
                      etaTime: '12:00',
                      distanceM: 50,
                    ),
                  ],
          ),
      ],
    ),
  );
}

void main() {
  testWidgets('itinerary wait section uses a themed surface', (tester) async {
    final cubit = ItineraryDeparturesCubit(
      itineraryConfig(itineraryRepository()),
    );
    cubit.setAvailable(true);
    await cubit.select(itinerary());
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        home: Scaffold(
          body: ItineraryArrivals(cubit: cubit, onOpen: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = find.text('Vehicle wait');
    final container = tester.widget<Container>(
      find
          .ancestor(
            of: title,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration! as BoxDecoration).color ==
                      Theme.of(
                        tester.element(title),
                      ).colorScheme.surfaceContainerHigh,
            ),
          )
          .first,
    );
    expect(container.decoration, isA<BoxDecoration>());
    expect(find.text('View upcoming arrivals'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });

  testWidgets(
    'global selection lock and itinerary invalidation block selection',
    (tester) async {
      final cubit = ItineraryDeparturesCubit(
        itineraryConfig(itineraryRepository()),
      );
      cubit.setAvailable(true);
      await cubit.select(itinerary());
      var selections = 0;
      Future<void> show(bool enabled) => tester.pumpWidget(
        MaterialApp(
          localizationsDelegates:
              HomeScreenLocalizations.localizationsDelegates,
          supportedLocales: HomeScreenLocalizations.supportedLocales,
          home: Scaffold(
            body: ItineraryArrivals(
              cubit: cubit,
              selectionEnabled: enabled,
              onSelect: (_) => selections++,
            ),
          ),
        ),
      );
      await show(false);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Wait for this vehicle'),
            )
            .onPressed,
        isNull,
      );
      await show(true);
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Wait for this vehicle'),
      );
      await cubit.select(null);
      button.onPressed!();
      expect(selections, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await cubit.close();
    },
  );

  test('Leg identity survives JSON and copy; old JSON carries no identity', () {
    final leg = transit().copyWith(tripId: 'trip-a');
    final restored = routing.Leg.fromJson(leg.toJson());
    expect(restored.tripId, 'trip-a');
    expect(restored.shapeId, 'shape-a');
    expect(restored.candidateTripIds, ['trip-a']);
    expect(restored.copyWith().candidateTripIds, ['trip-a']);
    final old = leg.toJson()
      ..remove('candidateTripIds')
      ..remove('tripId')
      ..remove('shapeId');
    expect(routing.Leg.fromJson(old).candidateTripIds, isEmpty);
    expect(leg, isNot(leg.copyWith(candidateTripIds: ['trip-b'])));
  });

  test(
    'resolver accepts one OSM across all candidates; rejects ambiguities and unknowns',
    () async {
      final resolver = identityResolver();
      expect(
        (await resolver.resolveLeg(transit(ids: ['trip-a', 'trip-c'])))?.osm,
        101,
      );
      expect(
        await resolver.resolveLeg(transit(ids: ['trip-a', 'trip-b'])),
        isNull,
      );
      expect(
        await resolver.resolveLeg(transit(ids: ['trip-a', 'missing'])),
        isNull,
      );
      expect(await resolver.resolveLeg(transit(ids: [])), isNull);
      expect(
        await resolver.resolveLeg(transit().copyWith(shapeId: 'shape-b')),
        isNull,
      );
      expect(
        await resolver.resolveLeg(transit().copyWith(directionId: 1)),
        isNull,
      );
      expect(
        await resolver.resolveLeg(
          transit().copyWith(route: const routing.Route(id: 'wrong')),
        ),
        isNull,
      );
      final ambiguous = GtfsTrufiBolGeometryResolver(
        loadData: () async => dataWith(),
        validatedTripsByOsm: {
          101: {'trip-a'},
          102: {'trip-a'},
        },
      );
      expect(await ambiguous.resolveLeg(transit()), isNull);
    },
  );

  test('first transit leg only, exact boarding point and no radius', () async {
    final repo = itineraryRepository();
    final cubit = ItineraryDeparturesCubit(itineraryConfig(repo));
    cubit.setAvailable(true);
    await cubit.select(
      itinerary(
        legs: [
          transit().copyWith(transitLeg: false, mode: 'WALK'),
          transit(),
          transit(ids: ['trip-b'], shapeId: 'shape-b'),
        ],
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(cubit.legIndex, 1);
    expect(repo.calls.single.osm, 101);
    expect(repo.calls.single.radius, isNull);
    expect(repo.calls.single.lat, boarding.latitude);
    expect(repo.routesCalls, 0);
    expect(cubit.state.snapshot!.data.lines.single.osm, 101);
    await cubit.close();
  });

  test(
    'walking, missing identity, missing configuration and off-route boarding never query',
    () async {
      final repo = itineraryRepository();
      for (final value in [
        itinerary(legs: [transit().copyWith(transitLeg: false, mode: 'WALK')]),
        itinerary(legs: [transit(ids: [])]),
        itinerary(
          legs: [
            transit().copyWith(
              fromPlace: const routing.Place(name: 'Far', lat: 0, lon: 0),
            ),
          ],
        ),
      ]) {
        final cubit = ItineraryDeparturesCubit(itineraryConfig(repo))
          ..setAvailable(true);
        await cubit.select(value);
        expect(cubit.ready, isFalse);
        await cubit.close();
      }
      final unconfigured = ItineraryDeparturesCubit(configFor(repo))
        ..setAvailable(true);
      await unconfigured.select(itinerary());
      await unconfigured.close();
      expect(repo.calls, isEmpty);
    },
  );

  test(
    'changing selection discards pending HTTP and never overlaps queries',
    () {
      fakeAsync((time) {
        final repo = itineraryRepository();
        final pending = Completer<DataSnapshot<DepartureResponse>>();
        repo.onDeparture = (_) => pending.future;
        final cubit = ItineraryDeparturesCubit(itineraryConfig(repo))
          ..setAvailable(true);
        cubit.select(itinerary());
        time.flushMicrotasks();
        expect(repo.calls, hasLength(1));
        cubit.select(
          itinerary(
            legs: [
              transit(ids: ['trip-b'], shapeId: 'shape-b').copyWith(
                fromPlace: const routing.Place(
                  name: 'Other',
                  lat: -17.38,
                  lon: -66.15,
                ),
              ),
            ],
          ),
        );
        time.flushMicrotasks();
        pending.complete(snapshot(departure()));
        time.flushMicrotasks();
        expect(repo.maxActive, 1);
        expect(cubit.identity?.osm, 102);
        expect(cubit.state.snapshot, isNull);
        expect(
          cubit.state.error,
          isNotNull,
        ); // old-origin payload is rejected for the new query
        cubit.close();
      });
    },
  );

  test('late identity cannot restore an abandoned itinerary', () async {
    final repo = itineraryRepository();
    final pending = Completer<TrufiBolItineraryIdentity?>();
    final cubit = ItineraryDeparturesCubit(
      HomeScreenTrufiBolConfig(
        repository: repo,
        itineraryResolver: PendingIdentity(pending),
      ),
    )..setAvailable(true);
    final resolving = cubit.select(itinerary());
    await cubit.select(null);
    pending.complete(
      TrufiBolItineraryIdentity(
        osm: 101,
        geometry: TrufiBolRouteGeometry(points: [boarding, alighting]),
      ),
    );
    await resolving;
    expect(cubit.ready, isFalse);
    expect(repo.calls, isEmpty);
    await cubit.close();
  });

  test('refresh at expiry, pause and stale arrival timestamps', () {
    fakeAsync((time) {
      final repo = itineraryRepository();
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      repo.onDeparture = (_) => pending.future;
      final cubit = ItineraryDeparturesCubit(itineraryConfig(repo))
        ..setAvailable(true);
      cubit.select(itinerary());
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 60));
      expect(repo.calls, hasLength(1));
      final call = repo.calls.single;
      pending.complete(
        snapshot(
          DepartureResponse(
            ok: true,
            time: fixtureTime,
            origin: DepartureOrigin(lat: call.lat, lon: call.lon, radiusM: 0),
            lines: [],
          ),
        ),
      );
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 14));
      expect(repo.calls, hasLength(1));
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(repo.calls, hasLength(2));
      cubit.setAvailable(false);
      time.elapse(const Duration(minutes: 1));
      expect(repo.calls, hasLength(2));
      cubit.close();
    });
  });

  test(
    'wrong origin, displaced API stop and ambiguous directions are rejected',
    () async {
      final repo = itineraryRepository();
      for (final response in [
        departure(),
        DepartureResponse(
          ok: true,
          time: fixtureTime,
          origin: DepartureOrigin(
            lat: boarding.latitude,
            lon: boarding.longitude,
            radiusM: 0,
          ),
          lines: [departureLine(osm: 101)],
        ),
        DepartureResponse(
          ok: true,
          time: fixtureTime,
          origin: DepartureOrigin(
            lat: boarding.latitude,
            lon: boarding.longitude,
            radiusM: 0,
          ),
          lines: [
            departureLine(osm: 101, stop: false),
            departureLine(osm: 101, stop: false, direction: 'outbound'),
          ],
        ),
      ]) {
        repo.onDeparture = (_) async => snapshot(response);
        final cubit = ItineraryDeparturesCubit(itineraryConfig(repo))
          ..setAvailable(true);
        await cubit.select(itinerary());
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.snapshot, isNull);
        expect(cubit.state.error?.kind, TrufiBolErrorKind.invalidResponse);
        await cubit.close();
      }
    },
  );

  testWidgets(
    'origin/destination changes cancel old plan queries until a new search completes',
    (tester) async {
      var permissionRequests = 0;
      var positionRequests = 0;
      const geolocator = MethodChannel('flutter.baseflow.com/geolocator');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(geolocator, (call) async {
        if (call.method == 'requestPermission') permissionRequests++;
        if (call.method == 'getCurrentPosition') positionRequests++;
        return false;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(geolocator, null));
      final repo = IntegratedV2Repository();
      final value = itinerary();
      final store = MemoryHomeRepository()
        ..plan = routing.Plan(itineraries: [value])
        ..selected = value
        ..from = homeFrom
        ..to = homeTo;
      final service = ScriptedPlanService(
        plan: routing.Plan(itineraries: [itinerary()]),
      );
      final planner = RoutePlannerCubit(
        repository: store,
        requestService: service,
      );
      await planner.initialize();
      await pumpHome(tester, planner, trufiBol: itineraryConfig(repo));
      expect(repo.requests, hasLength(1));
      expect(repo.requests.single.$1, homeFrom.latitude);
      expect(repo.requests.single.$2, homeFrom.longitude);
      expect(repo.requests.single.$3, [101]);
      expect(repo.requests.single.$4, isNull);
      expect(repo.requests.single.$5, isNull);
      expect(permissionRequests, 0);
      expect(positionRequests, 0);
      await planner.setFromPlace(homeTo);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 21));
      expect(repo.requests, hasLength(1));
      expect(find.text('View upcoming arrivals'), findsNothing);
      await planner.setToPlace(homeFrom);
      await tester.pumpAndSettle();
      expect(repo.requests, hasLength(1));
      await planner.fetchPlan();
      await tester.pumpAndSettle();
      expect(service.calls, 1);
      expect(repo.requests, hasLength(2));
      expect(repo.requests.last.$1, homeTo.latitude);
      expect(repo.requests.last.$3, [101]);
      expect(permissionRequests, 0);
      expect(positionRequests, 0);
      expect(find.text('View upcoming arrivals'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await planner.close();
    },
  );

  for (final failed in [false, true]) {
    testWidgets(
      'Go remains available with ${failed ? 'errors' : 'no arrivals'}',
      (tester) async {
        final repo = IntegratedV2Repository()
          ..fail = failed
          ..empty = !failed;
        final value = itinerary();
        final store = MemoryHomeRepository()
          ..plan = routing.Plan(itineraries: [value])
          ..selected = value
          ..from = homeFrom
          ..to = homeTo;
        final planner = RoutePlannerCubit(
          repository: store,
          requestService: ScriptedPlanService(),
        );
        await planner.initialize();
        final navigated = <routing.Itinerary>[];
        await pumpHome(
          tester,
          planner,
          trufiBol: itineraryConfig(repo),
          onStartNavigation: navigated.add,
        );
        expect(repo.requests, hasLength(1));
        final l10n = HomeScreenLocalizations.of(
          tester.element(find.byType(HomeScreen)),
        );
        expect(
          find.text(failed ? l10n.trufiBolError : l10n.trufiBolEmpty),
          findsWidgets,
        );
        await tester.tap(find.text('Go'));
        expect(navigated, [same(value)]);
        expect(
          planner.state.selectedItinerary!.duration,
          const Duration(minutes: 10),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await planner.close();
      },
    );
  }

  testWidgets(
    'only selected variant queries; walking clears arrivals and does not poll',
    (tester) async {
      final repo = IntegratedV2Repository();
      final first = itinerary();
      final second = itinerary(
        legs: [
          transit(ids: ['trip-b'], shapeId: 'shape-b').copyWith(
            fromPlace: const routing.Place(
              name: 'Other',
              lat: -17.38,
              lon: -66.15,
            ),
          ),
        ],
      );
      final walk = itinerary(
        legs: [transit().copyWith(mode: 'WALK', transitLeg: false)],
      );
      final store = MemoryHomeRepository()
        ..plan = routing.Plan(itineraries: [first, second, walk])
        ..selected = first
        ..from = homeFrom
        ..to = homeTo;
      final planner = RoutePlannerCubit(
        repository: store,
        requestService: ScriptedPlanService(),
      );
      await planner.initialize();
      await pumpHome(
        tester,
        planner,
        trufiBol: itineraryConfig(repo, clock: tester.binding.clock.now),
      );
      expect(repo.requests.map((call) => call.$3), [
        [101],
      ]);
      await planner.selectItinerary(second);
      await tester.pumpAndSettle();
      expect(repo.requests.map((call) => call.$3), [
        [101],
        [102],
      ]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 40));
      expect(repo.requests, hasLength(2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(repo.requests, hasLength(2));
      final navigator = Navigator.of(tester.element(find.byType(HomeScreen)));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Other screen')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final count = repo.requests.length;
      await tester.pump(const Duration(seconds: 40));
      expect(repo.requests, hasLength(count));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(repo.requests, hasLength(count));
      await planner.selectItinerary(walk);
      await tester.pumpAndSettle();
      final finalCount = repo.requests.length;
      await tester.pump(const Duration(seconds: 40));
      expect(repo.requests, hasLength(finalCount));
      expect(find.text('View upcoming arrivals'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await planner.close();
    },
  );

  testWidgets('grouped alternatives reuse arrivals when switching itinerary', (
    tester,
  ) async {
    final repo = IntegratedV2Repository();
    final first = itinerary();
    final second = itinerary(
      legs: [
        transit(ids: ['trip-b'], shapeId: 'shape-b'),
      ],
    );
    final store = MemoryHomeRepository()
      ..plan = routing.Plan(itineraries: [first, second])
      ..selected = first
      ..from = homeFrom
      ..to = homeTo;
    final planner = RoutePlannerCubit(
      repository: store,
      requestService: ScriptedPlanService(),
    );
    await planner.initialize();
    await pumpHome(tester, planner, trufiBol: itineraryConfig(repo));
    expect(repo.requests.map((r) => r.$3), [
      [101, 102],
    ]);
    expect(find.textContaining('V2-123'), findsWidgets);
    await planner.selectItinerary(second);
    await tester.pumpAndSettle();
    expect(repo.requests, hasLength(1));
    expect(find.textContaining('V2-123'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await planner.close();
  });

  testWidgets('changing itinerary discards a late V2 response', (tester) async {
    final repo = IntegratedV2Repository();
    final first = itinerary();
    final second = itinerary(
      legs: [
        transit(ids: ['trip-b'], shapeId: 'shape-b'),
        transit(ids: ['trip-c'], shapeId: 'shape-c'),
      ],
    );
    final store = MemoryHomeRepository()
      ..plan = routing.Plan(itineraries: [first, second])
      ..selected = first
      ..from = homeFrom
      ..to = homeTo;
    final planner = RoutePlannerCubit(
      repository: store,
      requestService: ScriptedPlanService(),
    );
    await planner.initialize();
    await pumpHome(tester, planner, trufiBol: itineraryConfig(repo));
    expect(repo.requests.map((r) => r.$3), [
      [101],
    ]);
    final pending = Completer<DataSnapshot<DepartureV2Response>>();
    repo.pending = pending;
    final l10n = HomeScreenLocalizations.of(
      tester.element(find.byType(HomeScreen)),
    );
    await tester.tap(find.byTooltip(l10n.trufiBolRefresh).first);
    await tester.pump();
    expect(repo.requests, hasLength(2));
    repo.pending = null;
    await planner.selectItinerary(second);
    await tester.pumpAndSettle();
    expect(repo.requests.map((r) => r.$3), [
      [101],
      [101],
      [102],
    ]);
    expect(find.textContaining('V2-123'), findsWidgets);
    pending.complete(
      responseFor(
        [101],
        homeFrom.latitude,
        homeFrom.longitude,
        plate: 'OLD-PLATE',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('V2-123'), findsWidgets);
    expect(find.textContaining('OLD-PLATE'), findsNothing);
    await tester.ensureVisible(find.byType(ItineraryCard).last);
    await tester.tap(find.byType(ItineraryCard).last);
    await tester.pumpAndSettle();
    expect(find.text('View upcoming arrivals'), findsOneWidget);
    expect(repo.requests, hasLength(3));
    await tester.pumpWidget(const SizedBox.shrink());
    await planner.close();
  });

  for (final language in ['en', 'es', 'de']) {
    for (final dark in [false, true]) {
      testWidgets(
        'V2 itinerary arrivals fit $language dark=$dark at 360px and 2x text',
        (tester) async {
          final repo = IntegratedV2Repository();
          final value = itinerary();
          final store = MemoryHomeRepository()
            ..plan = routing.Plan(itineraries: [value])
            ..selected = value
            ..from = homeFrom
            ..to = homeTo;
          final planner = RoutePlannerCubit(
            repository: store,
            requestService: ScriptedPlanService(),
          );
          await planner.initialize();
          await pumpHome(
            tester,
            planner,
            trufiBol: itineraryConfig(repo),
            locale: Locale(language),
            dark: dark,
            textScale: 2,
            physicalSize: const Size(720, 1280),
            devicePixelRatio: 2,
          );
          final l10n = HomeScreenLocalizations.of(
            tester.element(find.byType(HomeScreen)),
          );
          await tester.ensureVisible(find.text(l10n.trufiBolViewArrivals));
          await tester.tap(find.text(l10n.trufiBolViewArrivals));
          await tester.pumpAndSettle();
          expect(find.byType(TrufiBolPanel), findsOneWidget);
          expect(find.textContaining('V2-123'), findsWidgets);
          expect(find.text(l10n.trufiBolSelect), findsOneWidget);
          await tester.ensureVisible(find.text(l10n.trufiBolSelect));
          await tester.pumpAndSettle();
          await tester.tap(find.text(l10n.trufiBolSelect));
          await tester.pumpAndSettle();
          expect(find.text(l10n.trufiBolChange), findsOneWidget);
          expect(find.textContaining('V2-123'), findsWidgets);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byTooltip(l10n.trufiBolClose));
          await tester.pumpAndSettle();
          expect(find.byType(ItineraryCard), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
          await planner.close();
        },
      );
    }
  }
}

class PendingIdentity implements TrufiBolItineraryResolver {
  PendingIdentity(this.pending);
  final Completer<TrufiBolItineraryIdentity?> pending;
  @override
  Future<TrufiBolItineraryIdentity?> resolveLeg(routing.Leg leg) =>
      pending.future;
}
