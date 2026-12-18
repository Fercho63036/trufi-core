import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_home_screen/src/trufibol/pending_trip_rating.dart';
import 'package:trufi_core_home_screen/src/trufibol/trip_rating_panel.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_arrivals_v2.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_panel.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import '../support/home_harness.dart';
import 'fakes.dart';

import 'alternatives_preparation_test.dart' show FakeId, FakeLocation;
import 'departure_v2_cubit_test.dart' show FakeRepository;
import 'departure_v2_preparation_test.dart' show Resolver;
import 'itinerary_integration_test.dart'
    show itinerary, transit, identityResolver;

void main() {
  testWidgets('renders V2 results and expires without another request', (
    tester,
  ) async {
    var now = DateTime.utc(2025);
    final location = FakeLocation();
    final resolver = Resolver();
    final alternatives = AlternativesPreparation(
      locationService: location,
      deviceIdService: FakeId(),
      resolver: resolver,
    );
    final repository = FakeRepository(() => now);
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 1;
    repository.overrideSnapshot = DataSnapshot(
      fetchedAt: now,
      expiresAt: now.add(const Duration(seconds: 15)),
      data: DepartureV2Response(
        time: now,
        origin: const DepartureV2Point(lat: -17, lon: -66),
        nextUpdateS: 15,
        walk: const DepartureV2Walk(distanceM: 20, walkMin: 2),
        results: [
          DepartureV2Result(
            osm: 1,
            line: '10',
            to: 'Centro',
            next: const [
              DepartureV2Vehicle(
                plate: 'ABC',
                etaMin: 2,
                etaTime: '12:00',
                distanceM: 50,
              ),
              DepartureV2Vehicle(
                plate: 'XYZ',
                etaMin: 3,
                etaTime: '12:01',
                distanceM: 70,
              ),
            ],
          ),
        ],
      ),
    );
    final cubit = DepartureV2Cubit(
      preparation: DepartureV2Preparation(alternatives),
      repository: repository,
      clock: () => now,
    );
    await cubit.select(itineraries: [trip], origin: const LatLng(-17, -66));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        home: Scaffold(
          body: ItineraryArrivalsV2(cubit: cubit, onOpen: () {}),
        ),
      ),
    );
    expect(find.textContaining('ABC'), findsOneWidget);
    expect(find.textContaining('XYZ'), findsOneWidget);
    expect(find.text('Centro'), findsOneWidget);
    expect(find.textContaining('20 m'), findsOneWidget);
    expect(repository.positions.single, isNull);
    now = now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('Arrival temporarily unavailable'), findsNWidgets(2));
    expect(repository.calls, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
    alternatives.dispose();
    location.dispose();
  });
  testWidgets('distinguishes empty route and unknown OSM', (tester) async {
    final now = DateTime.utc(2025);
    final location = FakeLocation();
    final resolver = Resolver();
    final alternatives = AlternativesPreparation(
      locationService: location,
      deviceIdService: FakeId(),
      resolver: resolver,
    );
    final repository = FakeRepository(() => now);
    final empty = itinerary();
    final unknown = itinerary();
    resolver.ids[empty.legs.first] = 3;
    resolver.ids[unknown.legs.first] = 2;
    final cubit = DepartureV2Cubit(
      preparation: DepartureV2Preparation(alternatives),
      repository: repository,
      clock: () => now,
    );
    await cubit.select(
      itineraries: [empty, unknown],
      activeItinerary: empty,
      origin: const LatLng(-17, -66),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        home: Scaffold(body: ItineraryArrivalsV2(cubit: cubit)),
      ),
    );
    final context = tester.element(find.byType(ItineraryArrivalsV2));
    final l10n = HomeScreenLocalizations.of(context);
    expect(find.text(l10n.trufiBolEmpty), findsOneWidget);
    expect(find.text('2: ${l10n.trufiBolNotFound}'), findsNothing);
    cubit.setActiveItinerary(unknown);
    await tester.pump();
    expect(find.text(l10n.trufiBolEmpty), findsNothing);
    expect(find.text('2: ${l10n.trufiBolNotFound}'), findsOneWidget);
    expect(repository.calls, [
      [3, 2],
    ]);
    expect(find.byType(FilledButton), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
    alternatives.dispose();
    location.dispose();
  });
  testWidgets('home connects selected itinerary to V2 and its panel', (
    tester,
  ) async {
    final repo = _IntegratedRepository();
    final trip = itinerary();
    final next = itinerary(
      legs: [
        transit(ids: ['trip-b'], shapeId: 'shape-b'),
      ],
    );
    final store = MemoryHomeRepository()
      ..plan = routing.Plan(itineraries: [trip, next])
      ..selected = trip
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
      trufiBol: HomeScreenTrufiBolConfig(
        repository: repo,
        geometryResolver: identityResolver(),
      ),
    );
    await tester.tap(find.byType(ItineraryCard));
    await tester.pumpAndSettle();
    expect(repo.callsV2, 1);
    expect(repo.lat, homeFrom.latitude);
    expect(repo.lon, homeFrom.longitude);
    expect(repo.ids, [101, 102]);
    expect(find.textContaining('V2-123'), findsOneWidget);
    await tester.ensureVisible(find.text('View upcoming arrivals'));
    await tester.tap(find.text('View upcoming arrivals'));
    await tester.pumpAndSettle();
    expect(find.textContaining('V2-123'), findsWidgets);
    expect(find.text('Wait for this vehicle'), findsOneWidget);
    final selectionCubit = tester
        .widget<ItineraryArrivalsV2>(find.byType(ItineraryArrivalsV2).last)
        .cubit;
    final selectionRoute = selectionCubit.activeRoutes.values.single;
    expect(
      selectionCubit.canSelectVehicle(
        selectionRoute,
        selectionRoute.result.next.single,
      ),
      isTrue,
    );
    await tester.tap(find.text('Wait for this vehicle'));
    await tester.pumpAndSettle();
    expect(find.text('Change vehicle or point'), findsOneWidget);
    expect(find.textContaining('V2-123'), findsWidgets);
    await planner.selectItinerary(next);
    await tester.pumpAndSettle();
    expect(repo.ids, [101, 102]);
    expect(repo.callsV2, 1);
    expect(selectionCubit.activeRoutes.keys, [102]);
    expect(find.byType(DepartureV2SelectedVehiclePanel), findsNothing);
    expect(find.byType(TrufiBolPanel), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await planner.close();
  });
  testWidgets(
    'explicit trip completion saves selection and offers rating later',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repo = _RatingIntegratedRepository();
      final trip = itinerary();
      final store = MemoryHomeRepository()
        ..plan = routing.Plan(itineraries: [trip])
        ..selected = trip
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
        trufiBol: HomeScreenTrufiBolConfig(
          repository: repo,
          geometryResolver: identityResolver(),
        ),
      );
      await tester.tap(find.byType(ItineraryCard));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('View upcoming arrivals'));
      await tester.tap(find.text('View upcoming arrivals'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wait for this vehicle'));
      await tester.pumpAndSettle();
      expect(await PendingTripRatingStore().read(), isNull);
      await tester.ensureVisible(find.text('Finalicé mi viaje'));
      await tester.tap(find.text('Finalicé mi viaje'));
      await tester.pumpAndSettle();
      final pending = (await PendingTripRatingStore().read())!;
      expect(pending.osm, 101);
      expect(pending.plate, 'V2-123');
      expect(find.byType(TripRatingPanel), findsOneWidget);
      await tester.ensureVisible(find.text('Calificar después'));
      await tester.tap(find.text('Calificar después'));
      await tester.pumpAndSettle();
      expect(await PendingTripRatingStore().read(), isNotNull);
      expect(find.byTooltip('Calificación pendiente'), findsOneWidget);
      await tester.tap(find.byTooltip('Calificación pendiente'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Omitir'));
      await tester.tap(find.text('Omitir'));
      await tester.pumpAndSettle();
      expect(await PendingTripRatingStore().read(), isNull);
      expect(repo.sent, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await planner.close();
    },
  );
  testWidgets('home restores a postponed rating after reopening', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await PendingTripRatingStore().write(
      const PendingTripRating(osm: 101, plate: 'V2-123'),
    );
    final repo = _RatingIntegratedRepository();
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository(),
      requestService: ScriptedPlanService(),
    );
    await pumpHome(
      tester,
      planner,
      trufiBol: HomeScreenTrufiBolConfig(repository: repo),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TripRatingPanel), findsOneWidget);
    expect(find.text('Matrícula V2-123 · OSM 101'), findsOneWidget);
    expect(repo.sent, 0);
    await tester.ensureVisible(find.text('Omitir'));
    await tester.tap(find.text('Omitir'));
    await tester.pumpAndSettle();
    expect(await PendingTripRatingStore().read(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await planner.close();
  });
}

class _IntegratedRepository extends FakeTrufiBolRepository
    implements TrufiBolDeparturesV2Repository {
  int callsV2 = 0;
  double? lat;
  double? lon;
  List<int>? ids;
  @override
  Future<DataSnapshot<DepartureV2Response>> getDeparturesV2({
    required double lat,
    required double lon,
    required List<int> osm,
    double? fromLat,
    double? fromLon,
    bool refresh = false,
  }) async {
    callsV2++;
    this.lat = lat;
    this.lon = lon;
    ids = osm;
    assert(fromLat == null && fromLon == null);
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
              line: '10',
              to: 'Centro',
              board: const DepartureV2Point(lat: -17.39, lon: -66.15),
              next: const [
                DepartureV2Vehicle(
                  plate: 'V2-123',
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
}

class _RatingIntegratedRepository extends _IntegratedRepository
    implements TrufiBolMailboxRepository {
  int sent = 0;
  @override
  Future<DataSnapshot<MailboxTypes>> getMailboxTypes() async {
    final now = DateTime.now();
    return DataSnapshot(
      fetchedAt: now,
      expiresAt: now.add(const Duration(hours: 1)),
      data: MailboxTypes(
        kinds: [const MailboxChoice('calificacion', 'Calificación')],
        complaintTypes: const [],
      ),
    );
  }

  @override
  Future<MailboxReceipt> submitMailbox(MailboxReport report) async {
    sent++;
    return const MailboxReceipt(
      ticket: 'T1',
      kind: 'calificacion',
      level: 'placa',
      candidates: [],
      delivered: true,
    );
  }

  @override
  Future<MailboxTicket> getMailboxTicket(String ticket) async =>
      MailboxTicket(ticket, 'calificacion', 'nuevo', DateTime.now());
}
