import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_home_screen/src/trufibol/pending_trip_rating.dart';
import 'package:trufi_core_home_screen/src/trufibol/mailbox_v2_panel.dart';
import 'package:trufi_core_home_screen/src/trufibol/notices_v2_panel.dart';
import 'package:trufi_core_home_screen/src/trufibol/trip_rating_panel.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_arrivals_v2.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_panel.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import '../support/home_harness.dart';
import 'fakes.dart';
import 'notices_v2_test.dart' show response;

import 'alternatives_preparation_test.dart' show FakeId, FakeLocation;
import 'departure_v2_cubit_test.dart' show FakeRepository;
import 'departure_v2_preparation_test.dart' show Resolver;
import 'itinerary_integration_test.dart'
    show itinerary, transit, identityResolver;

void main() {
  installHomeTestDefaults();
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
    expect(find.text(l10n.trufiBolNotFound), findsNothing);
    cubit.setActiveItinerary(unknown);
    await tester.pump();
    expect(find.text(l10n.trufiBolEmpty), findsNothing);
    expect(find.text(l10n.trufiBolNotFound), findsOneWidget);
    expect(find.text('2: ${l10n.trufiBolNotFound}'), findsNothing);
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
    expect(find.text('Boarding point on the map'), findsOneWidget);
    expect(find.text('-17.39, -66.15'), findsNothing);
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
    expect(find.text('Matrícula V2-123'), findsOneWidget);
    expect(repo.sent, 0);
    await tester.ensureVisible(find.text('Omitir'));
    await tester.tap(find.text('Omitir'));
    await tester.pumpAndSettle();
    expect(await PendingTripRatingStore().read(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await planner.close();
  });
  testWidgets('independent notices and mailbox at startup without a plan', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _RatingIntegratedRepository();
    final config = HomeScreenTrufiBolConfig(
      repository: repo,
      geometryResolver: identityResolver(),
      notices: TrufiBolNoticesConfig(lat: -17, lon: -66),
    );
    final integration = ValueNotifier((
      config: config as HomeScreenTrufiBolConfig?,
      arrivalsActive: false,
    ));
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository(),
      requestService: ScriptedPlanService(),
    );
    await pumpHome(tester, planner, trufiBolState: integration);
    expect(repo.callsV2, 0);
    expect(repo.calls, isEmpty);
    expect(repo.typesCalls, 0);
    expect(repo.noticesCallsV2, 0);
    expect(repo.routesCalls, 0);
    final l10n = HomeScreenLocalizations.of(
      tester.element(find.byType(HomeScreen)),
    );
    await tester.tap(find.byTooltip(l10n.trufiBolNotices));
    await tester.pumpAndSettle();
    expect(find.byType(TrufiBolNoticesV2Panel), findsOneWidget);
    expect(repo.noticesCallsV2, 1);
    integration.value = (config: config, arrivalsActive: true);
    await tester.pumpAndSettle();
    expect(find.byType(TrufiBolNoticesV2Panel), findsOneWidget);
    expect(repo.callsV2, 0);
    expect(repo.noticesCallsV2, 1);
    await tester.tap(find.byTooltip(l10n.trufiBolClose));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Buzón del pasajero'));
    await tester.pumpAndSettle();
    expect(find.byType(MailboxV2Panel), findsOneWidget);
    expect(repo.typesCalls, 1);
    integration.value = (config: config, arrivalsActive: false);
    await tester.pumpAndSettle();
    expect(find.byType(MailboxV2Panel), findsOneWidget);
    expect(repo.callsV2, 0);
    expect(repo.calls, isEmpty);
    expect(repo.sent, 0);
    integration.value = (config: null, arrivalsActive: false);
    await tester.pumpAndSettle();
    expect(find.byType(MailboxV2Panel), findsNothing);
    expect(find.byTooltip('Buzón del pasajero'), findsNothing);
    expect(find.byTooltip(l10n.trufiBolNotices), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    integration.dispose();
    await planner.close();
  });

  testWidgets('home mailbox uses the only active route without a vehicle', (
    tester,
  ) async {
    final repo = _RatingIntegratedRepository();
    final trip = itinerary();
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository()
        ..plan = routing.Plan(itineraries: [trip])
        ..selected = trip
        ..from = homeFrom
        ..to = homeTo,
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
    expect(repo.callsV2, 1);
    await tester.tap(find.byTooltip('Buzón del pasajero'));
    await tester.pumpAndSettle();
    final mailbox = tester.widget<MailboxV2Panel>(find.byType(MailboxV2Panel));
    expect(mailbox.initialOsm, 101);
    expect(mailbox.initialLine, '10');
    expect(mailbox.initialPlate, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await planner.close();
  });

  testWidgets('changing repository closes old mailbox before opening new one', (
    tester,
  ) async {
    final first = _RatingIntegratedRepository();
    final second = _RatingIntegratedRepository();
    final integration = ValueNotifier((
      config:
          HomeScreenTrufiBolConfig(repository: first)
              as HomeScreenTrufiBolConfig?,
      arrivalsActive: false,
    ));
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository(),
      requestService: ScriptedPlanService(),
    );
    await pumpHome(tester, planner, trufiBolState: integration);
    await tester.tap(find.byTooltip('Buzón del pasajero'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MailboxV2Panel>(find.byType(MailboxV2Panel)).repository,
      same(first),
    );
    integration.value = (
      config: HomeScreenTrufiBolConfig(repository: second),
      arrivalsActive: false,
    );
    await tester.pumpAndSettle();
    expect(find.byType(MailboxV2Panel), findsNothing);
    await tester.tap(find.byTooltip('Buzón del pasajero'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MailboxV2Panel>(find.byType(MailboxV2Panel)).repository,
      same(second),
    );
    expect(first.sent, 0);
    expect(second.sent, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    integration.dispose();
    await planner.close();
  });

  testWidgets(
    'late arrivals activation with restored selection keeps notices independent',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repo = _RatingIntegratedRepository();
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
      final config = HomeScreenTrufiBolConfig(
        repository: repo,
        geometryResolver: identityResolver(),
        notices: TrufiBolNoticesConfig(lat: -17, lon: -66),
      );
      final integration = ValueNotifier((
        config: config as HomeScreenTrufiBolConfig?,
        arrivalsActive: false,
      ));
      await pumpHome(tester, planner, trufiBolState: integration);
      expect(repo.callsV2, 0);
      expect(find.byType(ItineraryArrivalsV2), findsNothing);
      final l10n = HomeScreenLocalizations.of(
        tester.element(find.byType(HomeScreen)),
      );
      await tester.tap(find.byTooltip(l10n.trufiBolNotices));
      await tester.pumpAndSettle();
      final panel = tester.element(find.byType(TrufiBolPanel));
      await planner.selectItinerary(next);
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(TrufiBolPanel)), same(panel));
      integration.value = (config: config, arrivalsActive: true);
      await tester.pumpAndSettle();
      expect(repo.callsV2, 1);
      expect(tester.element(find.byType(TrufiBolPanel)), same(panel));
      integration.value = (config: config, arrivalsActive: false);
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(TrufiBolPanel)), same(panel));
      await tester.pump(const Duration(seconds: 20));
      expect(repo.callsV2, 1);
      await tester.tap(find.byTooltip(l10n.trufiBolClose));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Buzón del pasajero'));
      await tester.pumpAndSettle();
      final mailbox = tester.element(find.byType(MailboxV2Panel));
      await planner.selectItinerary(trip);
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(MailboxV2Panel)), same(mailbox));
      expect(repo.sent, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      integration.dispose();
      await planner.close();
    },
  );

  testWidgets('late integration restores pending once without planning', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const pending = PendingTripRating(osm: 101, plate: 'PENDING');
    await PendingTripRatingStore().write(pending);
    final repo = _RatingIntegratedRepository();
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository(),
      requestService: ScriptedPlanService(),
    );
    final integration = ValueNotifier((
      config: null as HomeScreenTrufiBolConfig?,
      arrivalsActive: false,
    ));
    await pumpHome(tester, planner, trufiBolState: integration);
    expect(find.byType(TripRatingPanel), findsNothing);
    expect(repo.typesCalls, 0);
    final config = HomeScreenTrufiBolConfig(repository: repo);
    integration.value = (config: config, arrivalsActive: false);
    await tester.pumpAndSettle();
    expect(find.text('Matrícula PENDING'), findsOneWidget);
    expect(repo.typesCalls, 1);
    integration.value = (config: config, arrivalsActive: true);
    await tester.pumpAndSettle();
    expect(find.byType(TripRatingPanel), findsOneWidget);
    expect(repo.typesCalls, 1);
    await tester.tap(find.byTooltip('Calificar después'));
    await tester.pumpAndSettle();
    integration.value = (config: null, arrivalsActive: false);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Calificación pendiente'), findsNothing);
    integration.value = (config: config, arrivalsActive: false);
    await tester.pumpAndSettle();
    expect(find.byType(TripRatingPanel), findsNothing);
    expect(find.byTooltip('Calificación pendiente'), findsOneWidget);
    expect(repo.typesCalls, 1);
    await tester.tap(find.byTooltip('Calificación pendiente'));
    await tester.pumpAndSettle();
    expect(find.byType(TripRatingPanel), findsOneWidget);
    integration.value = (config: null, arrivalsActive: false);
    await tester.pumpAndSettle();
    expect(find.byType(TripRatingPanel), findsNothing);
    expect(find.byTooltip('Calificación pendiente'), findsNothing);
    expect((await PendingTripRatingStore().read())?.plate, 'PENDING');
    expect(repo.callsV2, 0);
    expect(repo.sent, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    integration.dispose();
    await planner.close();
  });
  testWidgets(
    'finishing another trip preserves a previously stored pending rating',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await PendingTripRatingStore().write(
        const PendingTripRating(osm: 999, plate: 'OLDER', uncertain: true),
      );
      final repo = _RatingIntegratedRepository();
      final trip = itinerary();
      final planner = RoutePlannerCubit(
        repository: MemoryHomeRepository()
          ..plan = routing.Plan(itineraries: [trip])
          ..selected = trip
          ..from = homeFrom
          ..to = homeTo,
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
      expect(find.text('Matrícula OLDER'), findsOneWidget);
      expect(repo.typesCalls, 0);
      await tester.tap(find.byTooltip('Calificar después'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ItineraryCard));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('View upcoming arrivals'));
      await tester.tap(find.text('View upcoming arrivals'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wait for this vehicle'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Finalicé mi viaje'));
      await tester.tap(find.text('Finalicé mi viaje'));
      await tester.pumpAndSettle();
      expect(find.text('Matrícula OLDER'), findsOneWidget);
      final saved = await PendingTripRatingStore().read();
      expect(saved?.osm, 999);
      expect(saved?.plate, 'OLDER');
      expect(saved?.uncertain, true);
      expect(repo.sent, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await planner.close();
    },
  );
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
    implements TrufiBolMailboxRepository, TrufiBolNoticesV2Repository {
  int sent = 0;
  int typesCalls = 0;
  int noticesCallsV2 = 0;

  @override
  Future<DataSnapshot<NoticesV2Response>> getNoticesV2({
    required double lat,
    required double lon,
    bool refresh = false,
  }) async {
    noticesCallsV2++;
    return snapshot(
      response('Cochabamba'),
      at: DateTime.now(),
      ttl: const Duration(seconds: 60),
    );
  }

  @override
  Future<DataSnapshot<MailboxTypes>> getMailboxTypes() async {
    typesCalls++;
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
