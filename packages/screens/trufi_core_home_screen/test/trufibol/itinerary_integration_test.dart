import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_base_widgets/trufi_core_base_widgets.dart';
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

class _GeometryFailure implements TrufiBolGeometryResolver {
  @override
  Future<TrufiBolRouteGeometry?> resolve(int osm) =>
      Future.error(StateError('GTFS unavailable'));
}

class _IdentityWithoutGeometry implements TrufiBolItineraryResolver {
  @override
  Future<TrufiBolItineraryIdentity?> resolveLeg(routing.Leg leg) async =>
      const TrufiBolItineraryIdentity(osm: 101);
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

  testWidgets(
    'GPS clips the displayed approach and expiry restores it without extra requests',
    (tester) async {
      mockGeolocatorWithFix(const LatLng(-17.395, -66.16));
      final repo = itineraryRepository();
      var now = fixtureTime;
      final pending = Completer<DataSnapshot<TrufiBolGpsSnapshot>>();
      repo.onGps = (osm) => repo.gpsCalls == 1
          ? Future.value(
              gpsSnapshot(now, [
                TrufiBolVehiclePosition(
                  plate: '9120SIM',
                  osmRouteId: osm,
                  directionId: 1,
                  lat: -17.391,
                  lon: -66.151,
                  timestamp: now,
                  ageSeconds: 0,
                ),
              ]),
            )
          : pending.future;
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
      final moves = await pumpHome(
        tester,
        planner,
        trufiBol: HomeScreenTrufiBolConfig(
          repository: repo,
          clock: () => now,
          geometryResolver: identityResolver(withPrefix: true),
          gpsTrackingEnabled: true,
        ),
      );
      await tester.tap(find.byType(ItineraryCard));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('View upcoming arrivals'));
      await tester.tap(find.text('View upcoming arrivals'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Wait for this vehicle'));
      await tester.tap(find.text('Wait for this vehicle'));
      await tester.pumpAndSettle();
      final clipped = moves.layers
          .firstWhere((l) => l.id == 'trufibol-route-approach')
          .lines
          .first
          .position;
      expect(clipped.first.latitude, closeTo(-17.391, .00002));
      expect(clipped.last, boarding);
      expect(repo.gpsCalls, 1);
      now = fixtureTime.add(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 20));
      expect(repo.gpsCalls, 2);
      now = fixtureTime.add(const Duration(seconds: 91));
      await tester.pump(const Duration(seconds: 71));
      await tester.pump();
      final restored = moves.layers
          .firstWhere((l) => l.id == 'trufibol-route-approach')
          .lines
          .first
          .position;
      expect(restored.first.latitude, closeTo(-17.392, .00002));
      expect(repo.gpsCalls, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      pending.complete(gpsSnapshot(now, []));
      await tester.pump();
    },
  );

  for (final (
        name,
        gtfsPrefix,
        osm,
        direction,
        validClip,
        throws,
        expectedStart,
      )
      in [
        (
          'GTFS wins over a different valid GeoJSON',
          true,
          101,
          1,
          true,
          false,
          -17.392,
        ),
        (
          'GeoJSON supplies missing GTFS approach',
          false,
          101,
          1,
          true,
          false,
          -17.393,
        ),
        (
          'GeoJSON survives GTFS resolver failure',
          false,
          101,
          1,
          true,
          true,
          -17.393,
        ),
        ('wrong OSM is rejected', false, 102, 1, true, false, null),
        ('wrong direction is rejected', false, 101, 0, true, false, null),
        ('invalid GeoJSON clip is rejected', false, 101, 1, false, false, null),
      ]) {
    testWidgets('approach priority: $name', (tester) async {
      mockGeolocatorWithFix(const LatLng(-17.395, -66.16));
      final repo = itineraryRepository();
      repo.onGeometry = (_) async => snapshot(
        TrufiBolRouteGeometries(
          attribution: '© OpenStreetMap contributors',
          routes: [
            TrufiBolRouteGeometryFeature(
              osmRouteId: osm,
              directionId: direction,
              points: validClip
                  ? [(-66.153, -17.393), (-66.15, -17.39), (-66.14, -17.38)]
                  : [(-66.17, -17.42), (-66.16, -17.41)],
            ),
          ],
        ),
      );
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
      final moves = await pumpHome(
        tester,
        planner,
        trufiBol: HomeScreenTrufiBolConfig(
          repository: repo,
          clock: () => fixtureTime,
          geometryResolver: throws
              ? _GeometryFailure()
              : identityResolver(withPrefix: gtfsPrefix),
          itineraryResolver: throws ? _IdentityWithoutGeometry() : null,
          gpsTrackingEnabled: true,
        ),
      );
      final originalLines = moves.layers
          .where((layer) => !layer.id.startsWith('trufibol'))
          .expand((layer) => layer.lines)
          .toList();
      await tester.tap(find.byType(ItineraryCard));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('View upcoming arrivals'));
      await tester.tap(find.text('View upcoming arrivals'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Wait for this vehicle'));
      await tester.tap(find.text('Wait for this vehicle'));
      await tester.pumpAndSettle();
      final approach = moves.layers
          .where((layer) => layer.id == 'trufibol-route-approach')
          .toList();
      if (expectedStart == null) {
        expect(approach, isEmpty);
      } else {
        expect(approach, hasLength(1));
        final points = approach.single.lines.single.position;
        expect(points.first.latitude, closeTo(expectedStart, .00001));
        expect(points.last, boarding);
      }
      expect(
        moves.layers
            .where((layer) => !layer.id.startsWith('trufibol'))
            .expand((layer) => layer.lines),
        originalLines,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await planner.close();
    });
  }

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

  for (final (withPrefix, offsetStart) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'selected card and detail share query; waiting returns to same detail and layers prefix=$withPrefix offset=$offsetStart',
      (tester) async {
        mockGeolocatorWithFix(const LatLng(-17.395, -66.16));
        final repo = itineraryRepository();
        final value = itinerary(
          legs: offsetStart
              ? [
                  transit().copyWith(
                    decodedPoints: [
                      LatLng(boarding.latitude + .00005, boarding.longitude),
                      alighting,
                    ],
                  ),
                ]
              : null,
        );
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
        final moves = await pumpHome(
          tester,
          planner,
          trufiBol: HomeScreenTrufiBolConfig(
            repository: repo,
            clock: () => fixtureTime,
            geometryResolver: identityResolver(withPrefix: withPrefix),
          ),
          onStartNavigation: navigated.add,
        );
        expect(find.byTooltip('Upcoming arrivals'), findsNothing);
        expect(repo.calls.single.osm, 101);
        expect(find.text('View upcoming arrivals'), findsOneWidget);
        expect(find.byType(ItineraryCard), findsOneWidget);
        final duration = planner.state.selectedItinerary!.duration;
        await tester.tap(find.text('Go'));
        expect(navigated, [same(value)]);
        await tester.tap(find.byType(ItineraryCard));
        await tester.pumpAndSettle();
        expect(find.byType(ItineraryDetailContent), findsOneWidget);
        expect(repo.calls, hasLength(1));
        final originalLines = moves.layers
            .where((l) => !l.id.startsWith('trufibol'))
            .expand((l) => l.lines)
            .toList();
        final originalMarkers = moves.layers
            .where((l) => !l.id.startsWith('trufibol'))
            .expand((l) => l.markers)
            .toList();
        await tester.ensureVisible(find.text('View upcoming arrivals'));
        await tester.tap(find.text('View upcoming arrivals'));
        await tester.pumpAndSettle();
        expect(find.byType(TrufiBolPanel), findsOneWidget);
        expect(moves.layers.any((l) => l.id == 'trufibol-boarding'), isFalse);
        expect(repo.calls, hasLength(1));
        await tester.ensureVisible(find.text('Wait for this vehicle'));
        await tester.tap(find.text('Wait for this vehicle'));
        await tester.pumpAndSettle();
        final tracking = tester.widget<VehicleTrackingPanel>(
          find.byType(VehicleTrackingPanel),
        );
        expect(repo.calls, hasLength(1));
        expect(tracking.cubit.selection.plannedBoardingPoint, boarding);
        expect(tracking.cubit.selection.useOriginReference, isFalse);
        expect(repo.calls.last.radius, isNull);
        expect(repo.calls.last.lat, boarding.latitude);
        final extensions = moves.layers
            .where((l) => l.id == 'trufibol-route-approach')
            .toList();
        expect(extensions.length, withPrefix ? 1 : 0);
        expect(moves.layers.any((l) => l.id == 'trufibol-boarding'), isFalse);
        expect(moves.layers.any((l) => l.id == 'trufibol-route'), isFalse);
        expect(
          moves.layers
              .where((l) => !l.id.startsWith('trufibol'))
              .expand((l) => l.lines),
          originalLines,
        );
        expect(
          moves.layers
              .where((l) => !l.id.startsWith('trufibol'))
              .expand((l) => l.markers),
          originalMarkers,
        );
        if (withPrefix) {
          expect(extensions.single.lines.single.position.last, boarding);
          expect(extensions.single.lines.single.lineWidth, 3);
          expect(originalLines.first.lineWidth, 6);
          expect(
            extensions.single.lines.single.color,
            const Color(0xFF7E57C2).withValues(alpha: .45),
          );
          final staticPoints = extensions.single.lines.single.position.toList();
          await tester.pump(const Duration(seconds: 16));
          expect(
            moves.layers
                .firstWhere((l) => l.id == 'trufibol-route-approach')
                .lines
                .single
                .position,
            staticPoints,
          );
          await tester.ensureVisible(find.text('Change vehicle or point'));
          await tester.tap(find.text('Change vehicle or point'));
          await tester.pumpAndSettle();
          expect(
            moves.layers
                .expand((l) => l.lines)
                .where((l) => l.id.startsWith('trufibol')),
            isEmpty,
          );
          await tester.ensureVisible(find.text('Wait for this vehicle'));
          await tester.tap(find.text('Wait for this vehicle'));
          await tester.pumpAndSettle();
          expect(
            moves.layers.any((l) => l.id == 'trufibol-route-approach'),
            isTrue,
          );
          expect(repo.calls, hasLength(2));
        }
        expect(
          moves.layers.any(
            (layer) =>
                layer.lines.isNotEmpty && !layer.id.startsWith('trufibol'),
          ),
          isTrue,
        );
        await tester.ensureVisible(find.text('Stop waiting'));
        await tester.tap(find.text('Stop waiting'));
        await tester.pumpAndSettle();
        expect(find.byType(ItineraryDetailContent), findsOneWidget);
        expect(repo.calls, hasLength(withPrefix ? 2 : 1));
        expect(planner.state.selectedItinerary, same(value));
        expect(planner.state.selectedItinerary!.duration, duration);
        expect(planner.state.fromPlace, homeFrom);
        expect(planner.state.toPlace, homeTo);
        expect(
          moves.layers.where((layer) => layer.id.startsWith('trufibol')),
          isEmpty,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await planner.close();
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'origin/destination changes cancel old plan queries until a new search completes',
    (tester) async {
      final repo = itineraryRepository();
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
      expect(repo.calls, hasLength(1));
      await planner.setFromPlace(homeTo);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 21));
      expect(repo.calls, hasLength(1));
      expect(find.text('View upcoming arrivals'), findsNothing);
      await planner.setToPlace(homeFrom);
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(1));
      await planner.fetchPlan();
      await tester.pumpAndSettle();
      expect(service.calls, 1);
      expect(repo.calls, hasLength(2));
      expect(find.text('View upcoming arrivals'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await planner.close();
    },
  );

  for (final failed in [false, true]) {
    testWidgets(
      'Go remains available with ${failed ? 'errors' : 'no arrivals'}',
      (tester) async {
        final repo = itineraryRepository();
        repo.onDeparture = (call) async {
          if (failed) throw const TrufiBolException(TrufiBolErrorKind.network);
          return snapshot(
            DepartureResponse(
              ok: true,
              time: fixtureTime,
              origin: DepartureOrigin(lat: call.lat, lon: call.lon, radiusM: 0),
              lines: [],
            ),
          );
        };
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
    'only selected variant queries; walking clears arrivals and background pauses polling',
    (tester) async {
      final repo = itineraryRepository();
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
      expect(repo.calls.map((call) => call.osm), [101]);
      await planner.selectItinerary(second);
      await tester.pumpAndSettle();
      expect(repo.calls.map((call) => call.osm), [101, 102]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 40));
      expect(repo.calls, hasLength(2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(3));
      final navigator = Navigator.of(tester.element(find.byType(HomeScreen)));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Other screen')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final count = repo.calls.length;
      await tester.pump(const Duration(seconds: 40));
      expect(repo.calls, hasLength(count));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(count + 1));
      await planner.selectItinerary(walk);
      await tester.pumpAndSettle();
      final finalCount = repo.calls.length;
      await tester.pump(const Duration(seconds: 40));
      expect(repo.calls, hasLength(finalCount));
      expect(find.text('View upcoming arrivals'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await planner.close();
    },
  );

  testWidgets(
    'changing itinerary during waiting cancels its observation and late reply',
    (tester) async {
      final repo = itineraryRepository();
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
      final moves = await pumpHome(
        tester,
        planner,
        trufiBol: HomeScreenTrufiBolConfig(
          repository: repo,
          clock: () => fixtureTime,
          geometryResolver: identityResolver(withPrefix: true),
        ),
      );
      await tester.tap(find.byType(ItineraryCard).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('View upcoming arrivals'));
      await tester.tap(find.text('View upcoming arrivals'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Wait for this vehicle'));
      await tester.tap(find.text('Wait for this vehicle'));
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(1));
      expect(
        moves.layers.any((l) => l.id == 'trufibol-route-approach'),
        isTrue,
      );
      final tracking = tester
          .widget<VehicleTrackingPanel>(find.byType(VehicleTrackingPanel))
          .cubit;
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      final original = repo.onDeparture!;
      repo.onDeparture = (call) =>
          call.osm == 101 ? pending.future : original(call);
      await tester.pump(const Duration(seconds: 20));
      expect(repo.calls, hasLength(2));
      await planner.selectItinerary(second);
      await tester.pumpAndSettle();
      expect(find.byType(VehicleTrackingPanel), findsNothing);
      expect(tracking.isClosed, isTrue);
      expect(moves.layers.where((l) => l.id.startsWith('trufibol')), isEmpty);
      expect(repo.calls, hasLength(2));
      pending.complete(snapshot(departure()));
      await tester.pumpAndSettle();
      expect(repo.calls.map((call) => call.osm), [101, 101, 102]);
      expect(repo.maxActive, 1);
      expect(moves.layers.where((l) => l.id.startsWith('trufibol')), isEmpty);
      expect(planner.state.selectedItinerary, same(second));
      await tester.pumpWidget(const SizedBox.shrink());
      final count = repo.calls.length;
      await tester.pump(const Duration(minutes: 1));
      expect(repo.calls, hasLength(count));
      await planner.close();
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['en', 'es', 'de']) {
    for (final dark in [false, true]) {
      testWidgets(
        'itinerary arrivals and waiting fit $language dark=$dark at 360px and 2x text',
        (tester) async {
          final repo = itineraryRepository();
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
          final sheet = tester.widget<TrufiBottomSheet>(
            find.descendant(
              of: find.byType(TrufiBolPanel),
              matching: find.byType(TrufiBottomSheet),
            ),
          );
          sheet.controller!.jumpTo(.85);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text(l10n.trufiBolSelect));
          await tester.pumpAndSettle();
          await tester.tap(find.text(l10n.trufiBolSelect));
          await tester.pumpAndSettle();
          expect(find.byType(VehicleTrackingPanel), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byTooltip(l10n.trufiBolClose));
          await tester.pumpAndSettle();
          expect(find.byType(ItineraryCard), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
          await planner.close();
          expect(tester.takeException(), isNull);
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
