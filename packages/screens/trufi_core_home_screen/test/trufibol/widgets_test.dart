import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_panel.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_layers.dart';

import '../support/home_harness.dart';
import 'fakes.dart';

class WidgetNoticesV2Repository extends FakeTrufiBolRepository
    implements TrufiBolNoticesV2Repository {
  final v2Calls = <({double lat, double lon})>[];
  Future<DataSnapshot<NoticesV2Response>> Function()? onNoticesV2;
  String? validTo;

  @override
  Future<DataSnapshot<NoticesV2Response>> getNoticesV2({
    required double lat,
    required double lon,
    bool refresh = false,
  }) async {
    v2Calls.add((lat: lat, lon: lon));
    if (onNoticesV2 != null) return onNoticesV2!();
    Map<String, Object?> item(
      int id, {
      bool point = true,
      bool future = false,
    }) => {
      'id': id,
      'kind': 'obra',
      'kind_label': 'Obra',
      'title': 'Obra en la avenida',
      'place': 'Lugar original',
      'text': 'Texto original de la autoridad',
      'authority': 'Autoridad municipal',
      'from': future ? '2026-12-15' : '2026-12-13',
      'to': id == 1 ? validTo : null,
      'active': !future,
      'lat': point ? -17.39 : null,
      'lon': point ? -66.15 : null,
      'distance_m': null,
    };
    return snapshot(
      NoticesV2Response.fromJson({
        'ok': true,
        'time': '2026-12-14T14:55:00Z',
        'municipio': {'id': 1, 'name': 'Cochabamba'},
        'avisos': [
          item(1),
          item(2, point: false, future: true),
          {...item(3, future: true), 'title': 'Coordenada inválida', 'lat': 91},
        ],
      }),
      at: now(),
      ttl: const Duration(seconds: 60),
    );
  }
}

class FakeLocation extends LocationService {
  LocationPermissionStatus permission = LocationPermissionStatus.granted;
  LocationResult? fix = const LocationResult(
    latitude: -17.39,
    longitude: -66.15,
  );
  LocationResult? current;
  @override
  LocationResult? get currentLocation => current;
  int permissionRequests = 0;
  int locationRequests = 0;
  Future<LocationResult?> Function()? onCurrentLocation;
  void updateFix(LocationResult? value) {
    current = value;
    notifyListeners();
  }

  @override
  LocationPermissionStatus get lastPermissionStatus => permission;
  bool failed = false;
  bool disposed = false;
  @override
  Future<LocationPermissionStatus> checkPermission() async => permission;
  @override
  Future<LocationPermissionStatus> requestPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<LocationResult?> getCurrentLocation({
    dynamic accuracy,
    Duration? timeout,
  }) async {
    locationRequests++;
    if (onCurrentLocation != null) return onCurrentLocation!();
    if (failed) throw Exception('fixture failure');
    return fix;
  }

  @override
  Future<bool> openAppSettings() async => true;
  @override
  Future<bool> openLocationSettings() async => true;
  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

Future<void> pumpPanel(
  WidgetTester tester,
  HomeScreenTrufiBolConfig config, {
  FakeLocation? location,
  bool notices = false,
  ValueChanged<List<TrufiLayer>>? onLayers,
  Locale locale = const Locale('en'),
  double scale = 1,
  bool dark = false,
  bool settle = true,
  ValueListenable<bool>? hostAlive,
  LatLng? noticesOrigin,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
      supportedLocales: HomeScreenLocalizations.supportedLocales,
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            child: const Text('Open'),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              useRootNavigator: true,
              isScrollControlled: true,
              builder: (_) => TrufiBolPanel(
                config: config,
                hostAlive: hostAlive,
                locationService: location ?? FakeLocation(),
                initialNotices: notices,
                noticesOrigin: noticesOrigin,
                onLayersChanged: onLayers ?? (_) {},
                onPassengerLocation: (_) {},
                onFocus: (_) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> removePanel(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

void main() {
  installHomeTestDefaults();

  testWidgets('notices renew an expired stationary fix and retain intervals', (
    tester,
  ) async {
    final start = tester.binding.clock.now();
    DateTime now() =>
        fixtureTime.add(tester.binding.clock.now().difference(start));
    final repo = WidgetNoticesV2Repository()..now = now;
    final location = FakeLocation()
      ..current = LocationResult(
        latitude: -17.39,
        longitude: -66.15,
        timestamp: now(),
      );
    location.onCurrentLocation = () async =>
        LocationResult(latitude: -17.39, longitude: -66.15, timestamp: now());
    await pumpPanel(
      tester,
      configFor(
        repo,
        departures: false,
        clock: now,
        notices: TrufiBolNoticesConfig.v2(),
      ),
      location: location,
    );
    expect(repo.v2Calls, hasLength(1));
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(repo.v2Calls, hasLength(2));
    expect(location.locationRequests, 0);
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(location.locationRequests, 1);
    expect(repo.v2Calls, hasLength(3));
    expect(find.text('Cochabamba'), findsOneWidget);
    await tester.pump(const Duration(seconds: 59));
    expect(repo.v2Calls, hasLength(3));
    await removePanel(tester);
  });

  testWidgets('notices reject failed, denied and invalid location renewal', (
    tester,
  ) async {
    final repo = WidgetNoticesV2Repository();
    final location = FakeLocation()..failed = true;
    await pumpPanel(
      tester,
      configFor(repo, departures: false, notices: TrufiBolNoticesConfig.v2()),
      location: location,
    );
    expect(location.locationRequests, 1);
    expect(repo.v2Calls, isEmpty);
    expect(find.text('Location temporarily unavailable'), findsOneWidget);
    await removePanel(tester);

    final denied = FakeLocation()..permission = LocationPermissionStatus.denied;
    await pumpPanel(
      tester,
      configFor(repo, departures: false, notices: TrufiBolNoticesConfig.v2()),
      location: denied,
    );
    expect(denied.locationRequests, 0);
    expect(denied.permissionRequests, 0);
    expect(repo.v2Calls, isEmpty);
    await removePanel(tester);

    for (final fix in [
      const LocationResult(latitude: 91, longitude: 0),
      LocationResult(
        latitude: -17,
        longitude: -66,
        timestamp: fixtureTime.add(const Duration(seconds: 1)),
      ),
      LocationResult(
        latitude: -17,
        longitude: -66,
        timestamp: fixtureTime.subtract(const Duration(seconds: 120)),
      ),
      const LocationResult(latitude: -17, longitude: -66),
    ]) {
      final invalid = FakeLocation()..fix = fix;
      await pumpPanel(
        tester,
        configFor(repo, departures: false, notices: TrufiBolNoticesConfig.v2()),
        location: invalid,
      );
      expect(repo.v2Calls, isEmpty);
      expect(find.text('Location temporarily unavailable'), findsOneWidget);
      await removePanel(tester);
    }
  });

  testWidgets(
    'notices timeout, avoid duplicate fixes and discard late replies',
    (tester) async {
      final pending = Completer<LocationResult?>();
      final repo = WidgetNoticesV2Repository();
      final location = FakeLocation()..onCurrentLocation = () => pending.future;
      final alive = ValueNotifier(true);
      await pumpPanel(
        tester,
        configFor(repo, departures: false, notices: TrufiBolNoticesConfig.v2()),
        location: location,
        hostAlive: alive,
        settle: false,
      );
      expect(location.locationRequests, 1);
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(repo.v2Calls, isEmpty);
      expect(find.text('Location temporarily unavailable'), findsOneWidget);
      alive.value = false;
      await tester.pump();
      alive.value = true;
      await tester.pump();
      expect(location.locationRequests, 1);
      await removePanel(tester);
      pending.complete(
        LocationResult(latitude: -17, longitude: -66, timestamp: fixtureTime),
      );
      await tester.pump();
      expect(repo.v2Calls, isEmpty);
      alive.dispose();
    },
  );

  testWidgets(
    'notices recover after a failed fix and reject a paused response',
    (tester) async {
      final start = tester.binding.clock.now();
      DateTime now() =>
          fixtureTime.add(tester.binding.clock.now().difference(start));
      final repo = WidgetNoticesV2Repository()..now = now;
      final pending = Completer<LocationResult?>();
      final location = FakeLocation()..failed = true;
      await pumpPanel(
        tester,
        configFor(
          repo,
          departures: false,
          clock: now,
          notices: TrufiBolNoticesConfig.v2(),
        ),
        location: location,
      );
      expect(repo.v2Calls, isEmpty);
      location.onCurrentLocation = () => pending.future;
      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(location.locationRequests, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      pending.complete(
        LocationResult(latitude: -18, longitude: -65, timestamp: now()),
      );
      await tester.pump();
      expect(repo.v2Calls, isEmpty);
      location.onCurrentLocation = () async =>
          LocationResult(latitude: -17.39, longitude: -66.15, timestamp: now());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(repo.v2Calls.single.lat, -17.39);
      expect(find.text('Cochabamba'), findsOneWidget);
      await removePanel(tester);
    },
  );

  testWidgets('notices reject a location started before reactivation', (
    tester,
  ) async {
    final pending = Completer<LocationResult?>();
    final repo = WidgetNoticesV2Repository();
    final location = FakeLocation()..onCurrentLocation = () => pending.future;
    await pumpPanel(
      tester,
      configFor(repo, departures: false, notices: TrufiBolNoticesConfig.v2()),
      location: location,
      settle: false,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(location.locationRequests, 1);
    pending.complete(
      LocationResult(latitude: -18, longitude: -65, timestamp: fixtureTime),
    );
    await tester.pump();
    await tester.pump();
    expect(repo.v2Calls, isEmpty);
    await removePanel(tester);
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'arrival card uses themed contrast and compact plate ETA row $brightness',
      (tester) async {
        final scheme = ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: brightness,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(colorScheme: scheme, useMaterial3: true),
            localizationsDelegates:
                HomeScreenLocalizations.localizationsDelegates,
            supportedLocales: HomeScreenLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: NearbyDeparturesPanel(
                  state: TrufiBolLoadState(
                    snapshot: snapshot(
                      departure(
                        lines: [
                          departureLine(next: [arrival(eta: 7)]),
                        ],
                      ),
                    ),
                  ),
                  clock: () => fixtureTime,
                  onRefresh: () {},
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        );
        final plate = find.text('Plate: 9120SIM');
        final eta = find.text('Estimated arrival in 7 min');
        expect(
          tester.getTopLeft(plate).dy,
          closeTo(tester.getTopLeft(eta).dy, 8),
        );
        expect(
          tester.widget<Card>(find.byType(Card).first).color,
          scheme.surfaceContainerHigh,
        );
        final plateContainer = tester.widget<Container>(
          find.ancestor(of: plate, matching: find.byType(Container)).first,
        );
        final decoration = plateContainer.decoration! as BoxDecoration;
        expect(decoration.color, scheme.secondaryContainer);
        expect(decoration.border!.top.color, scheme.outline);
        expect(
          tester.widget<Text>(plate).style!.color,
          scheme.onSecondaryContainer,
        );
        final etaText = tester.widget<Text>(eta);
        final span = etaText.textSpan! as TextSpan;
        expect((span.children![1] as TextSpan).style!.color, scheme.primary);
        expect(
          find.widgetWithText(FilledButton, 'Wait for this vehicle'),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('nearby tap rechecks current snapshot and authorization', (
    tester,
  ) async {
    final data = snapshot(departure());
    var current = TrufiBolLoadState(snapshot: data);
    var selections = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: NearbyDeparturesPanel(
              state: current,
              currentState: () => current,
              onRefresh: () {},
              onSelect: (_) => selections++,
              clock: () => fixtureTime,
            ),
          ),
        ),
      ),
    );
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Wait for this vehicle'),
    );
    current = TrufiBolLoadState(
      snapshot: data,
      error: const TrufiBolException(TrufiBolErrorKind.unauthorized),
    );
    button.onPressed!();
    current = TrufiBolLoadState(snapshot: snapshot(departure()));
    button.onPressed!();
    current = const TrufiBolLoadState();
    button.onPressed!();
    expect(selections, 0);
  });

  test('selection permits only trusted transient failures', () {
    for (final kind in [
      TrufiBolErrorKind.network,
      TrufiBolErrorKind.timeout,
      TrufiBolErrorKind.server,
      TrufiBolErrorKind.rateLimited,
    ]) {
      expect(
        TrufiBolLoadState(error: TrufiBolException(kind)).permitsSelection,
        isTrue,
      );
    }
    for (final kind in [
      TrufiBolErrorKind.unauthorized,
      TrufiBolErrorKind.invalidResponse,
      TrufiBolErrorKind.invalidRequest,
      TrufiBolErrorKind.notFound,
      TrufiBolErrorKind.disposed,
    ]) {
      expect(
        TrufiBolLoadState(
          error: TrufiBolException(kind),
          loading: true,
        ).permitsSelection,
        isFalse,
      );
      expect(
        TrufiBolLoadState(error: TrufiBolException(kind)).permitsSelection,
        isFalse,
      );
    }
  });

  testWidgets(
    'fresh arrivals remain selectable while refreshing; expiry hides ETA',
    (tester) async {
      final data = snapshot(
        departure(
          lines: [
            departureLine(next: [arrival(eta: 7)]),
          ],
        ),
      );
      var now = fixtureTime;
      var selections = 0;
      Future<void> show(bool stale) => tester.pumpWidget(
        MaterialApp(
          localizationsDelegates:
              HomeScreenLocalizations.localizationsDelegates,
          supportedLocales: HomeScreenLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: NearbyDeparturesPanel(
                state: TrufiBolLoadState(
                  snapshot: data,
                  loading: true,
                  stale: stale,
                ),
                onRefresh: () {},
                onSelect: (_) => selections++,
                clock: () => now,
              ),
            ),
          ),
        ),
      );
      await show(false);
      expect(find.text('Plate: 9120SIM'), findsOneWidget);
      expect(find.text('Estimated arrival in 7 min'), findsOneWidget);
      expect(find.text('Simulated test vehicle (SIM).'), findsNothing);
      expect(find.textContaining('Last checked'), findsNothing);
      expect(find.text('Last available estimate'), findsNothing);
      await tester.tap(find.text('Wait for this vehicle'));
      expect(selections, 1);
      now = fixtureTime.add(const Duration(seconds: 15));
      await show(true);
      expect(find.text('Arrival temporarily unavailable'), findsWidgets);
      final unavailable = find.text('Arrival temporarily unavailable').first;
      expect(
        tester.widget<Text>(unavailable).style?.color,
        Theme.of(tester.element(unavailable)).colorScheme.onSurfaceVariant,
      );
      expect(find.text('Estimated arrival in 7 min'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Wait for this vehicle'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('map removes expired GPS marker while HTTP remains pending', (
    tester,
  ) async {
    var now = fixtureTime;
    final pending = Completer<DataSnapshot<TrufiBolGpsSnapshot>>();
    final repo = FakeTrufiBolRepository();
    repo.onGps = (_) => repo.gpsCalls == 1
        ? Future.value(gpsSnapshot(now, [gps(fixtureTime)]))
        : pending.future;
    List<TrufiLayer> layers = [];
    await pumpPanel(
      tester,
      HomeScreenTrufiBolConfig(
        repository: repo,
        gpsTrackingEnabled: true,
        clock: () => now,
      ),
      onLayers: (value) => layers = value,
    );
    await tester.ensureVisible(find.text('Wait for this vehicle').first);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pumpAndSettle();
    bool hasVehicle() =>
        layers.any((layer) => layer.id == 'trufibol-selected-vehicle');
    expect(hasVehicle(), isTrue);
    now = now.add(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
    expect(repo.gpsCalls, 2);
    now = now.add(const Duration(seconds: 70, milliseconds: 1));
    await tester.pump(const Duration(seconds: 70, milliseconds: 1));
    await tester.pump();
    expect(hasVehicle(), isFalse);
    expect(repo.gpsCalls, 2);
    await removePanel(tester);
    pending.complete(gpsSnapshot(now, [gps(now)]));
    await tester.pump();
    expect(hasVehicle(), isFalse);
  });

  test('HomeScreenTrufiScreen passes optional feature config to widget', () {
    final config = configFor(FakeTrufiBolRepository());
    final screen = HomeScreenTrufiScreen(
      config: const HomeScreenConfig(),
      trufiBol: config,
    );
    // Public constructor contract is additive; existing callers remain valid.
    expect(screen.trufiBol, same(config));
    expect(
      HomeScreenTrufiScreen(config: const HomeScreenConfig()).trufiBol,
      isNull,
    );
  });

  testWidgets('existing HomeScreen has no feature controls or requests', (
    tester,
  ) async {
    final repo = FakeTrufiBolRepository();
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository(),
      requestService: ScriptedPlanService(),
    );
    await pumpHome(tester, planner);
    expect(find.byTooltip('Upcoming arrivals'), findsNothing);
    expect(find.byTooltip('Transport notices'), findsNothing);
    expect(repo.calls, isEmpty);
    expect(repo.noticeCalls, isEmpty);
    await removePanel(tester);
    await planner.close();
  });

  testWidgets(
    'HomeScreen opens V2 notices without an itinerary or fixed area',
    (tester) async {
      final repo = WidgetNoticesV2Repository();
      final planner = RoutePlannerCubit(
        repository: MemoryHomeRepository(),
        requestService: ScriptedPlanService(),
      );
      await pumpHome(
        tester,
        planner,
        trufiBol: configFor(repo, notices: TrufiBolNoticesConfig.v2()),
      );
      final previous = planner.state;
      expect(find.byTooltip('Upcoming arrivals'), findsNothing);
      await tester.tap(find.byTooltip('Transport notices'));
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty);
      expect(repo.v2Calls, isEmpty);
      expect(find.text('Location temporarily unavailable'), findsOneWidget);
      expect(find.text('Upcoming arrivals'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(identical(planner.state, previous), isTrue);
      expect(repo.disposed, isFalse);
      await removePanel(tester);
      await planner.close();
    },
  );

  for (final status in [
    LocationPermissionStatus.denied,
    LocationPermissionStatus.deniedForever,
    LocationPermissionStatus.serviceDisabled,
  ]) {
    testWidgets('$status blocks API and offers location action', (
      tester,
    ) async {
      final repo = FakeTrufiBolRepository();
      final location = FakeLocation()..permission = status;
      await pumpPanel(tester, configFor(repo), location: location);
      expect(repo.calls, isEmpty);
      expect(find.text('Enable location or retry'), findsOneWidget);
      await removePanel(tester);
      expect(location.disposed, isFalse);
    });
  }

  for (final invalid in [
    const LocationResult(latitude: 91, longitude: 0),
    const LocationResult(latitude: double.nan, longitude: 0),
    null,
  ]) {
    testWidgets('invalid/null location $invalid never queries arrivals', (
      tester,
    ) async {
      final repo = FakeTrufiBolRepository();
      await pumpPanel(
        tester,
        configFor(repo),
        location: FakeLocation()..fix = invalid,
      );
      expect(repo.calls, isEmpty);
      expect(
        find.text('We could not get your location. Please try again.'),
        findsOneWidget,
      );
      await removePanel(tester);
    });
  }

  testWidgets('location failure is retryable without an API fallback', (
    tester,
  ) async {
    final repo = FakeTrufiBolRepository();
    final location = FakeLocation()..failed = true;
    await pumpPanel(tester, configFor(repo), location: location);
    expect(repo.calls, isEmpty);
    location.failed = false;
    await tester.tap(find.text('Enable location or retry'));
    await tester.pumpAndSettle();
    expect(repo.calls, hasLength(1));
    await removePanel(tester);
  });

  testWidgets(
    'empty is valid; fresh snapshot refreshError is still displayed',
    (tester) async {
      final repo = FakeTrufiBolRepository()
        ..onDeparture = (_) async => snapshot(
          departure(lines: []),
          cache: true,
          error: const TrufiBolException(TrufiBolErrorKind.network),
        );
      await pumpPanel(tester, configFor(repo));
      expect(find.textContaining('No nearby vehicles.'), findsOneWidget);
      expect(
        find.textContaining('We could not update arrivals.'),
        findsOneWidget,
      );
      expect(find.textContaining('Last available estimate'), findsNothing);
      await removePanel(tester);
    },
  );

  testWidgets(
    'stop absent requires explicit reference and never creates fake boarding',
    (tester) async {
      final repo = FakeTrufiBolRepository()
        ..onDeparture = (_) async =>
            snapshot(departure(lines: [departureLine(stop: false)]));
      List<TrufiLayer> layers = [];
      await pumpPanel(
        tester,
        configFor(repo),
        onLayers: (value) => layers = value,
      );
      expect(layers, isEmpty);
      await tester.ensureVisible(
        find.text('Wait using this location as a reference'),
      );
      await tester.tap(find.text('Wait using this location as a reference'));
      await tester.pumpAndSettle();
      expect(repo.calls.last.radius, isNull);
      expect(repo.calls.last.lat, -17.39207);
      expect(
        find.text('Your reference · boarding unconfirmed'),
        findsOneWidget,
      );
      expect(layers.single.markers.single.id, 'trufibol-selected-reference');
      await removePanel(tester);
    },
  );

  testWidgets('plate missing shows original ETA and no automatic replacement', (
    tester,
  ) async {
    final repo = FakeTrufiBolRepository()
      ..onDeparture = (call) async => snapshot(
        call.osm == null
            ? departure()
            : departure(
                lines: [
                  departureLine(next: [arrival(plate: 'OTHER1', eta: 5)]),
                ],
              ),
      );
    await pumpPanel(tester, configFor(repo));
    await tester.ensureVisible(find.text('Wait for this vehicle'));
    await tester.tap(find.text('Wait for this vehicle'));
    await tester.pumpAndSettle();
    expect(find.text('Arrival temporarily unavailable'), findsOneWidget);
    expect(find.text('Arriving (estimated)'), findsNothing);
    expect(find.textContaining('OTHER1'), findsNothing);
    expect(find.text('Last available estimate'), findsNothing);
    await removePanel(tester);
  });

  testWidgets('background and covered route pause requests, resume once', (
    tester,
  ) async {
    final repo = FakeTrufiBolRepository();
    await pumpPanel(tester, configFor(repo, clock: tester.binding.clock.now));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 2));
    expect(repo.calls, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(repo.calls, hasLength(2));
    final navigator = Navigator.of(tester.element(find.byType(TrufiBolPanel)));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Cover')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final count = repo.calls.length;
    await tester.pump(const Duration(minutes: 2));
    expect(repo.calls, hasLength(count));
    navigator.pop();
    await tester.pumpAndSettle();
    expect(repo.calls, hasLength(count + 1));
    await removePanel(tester);
  });

  testWidgets('closing during a pending future discards response and layers', (
    tester,
  ) async {
    final repo = FakeTrufiBolRepository();
    final pending = Completer<DataSnapshot<DepartureResponse>>();
    repo.onDeparture = (_) => pending.future;
    await pumpPanel(tester, configFor(repo), settle: false);
    expect(repo.calls, hasLength(1));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    pending.complete(snapshot(departure()));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 2));
    expect(repo.calls, hasLength(1));
    expect(tester.takeException(), isNull);
    expect(repo.disposed, isFalse);
    await removePanel(tester);
  });

  for (final scenario in [
    (
      name: 'GPS despite selected origin',
      origin: const LatLng(-16, -64),
      gps: true,
      fixedArea: false,
      expected: (lat: -18.0, lon: -65.0),
    ),
    (
      name: 'selected origin without GPS',
      origin: const LatLng(-16, -64),
      gps: false,
      fixedArea: false,
      expected: (lat: -16.0, lon: -64.0),
    ),
    (
      name: 'available GPS',
      origin: null,
      gps: true,
      fixedArea: false,
      expected: (lat: -18.0, lon: -65.0),
    ),
    (
      name: 'configured coordinates',
      origin: null,
      gps: false,
      fixedArea: true,
      expected: (lat: -17.39, lon: -66.15),
    ),
  ]) {
    testWidgets('V2 notices use ${scenario.name} in priority order', (
      tester,
    ) async {
      final repo = WidgetNoticesV2Repository();
      final location = FakeLocation()
        ..current = scenario.gps
            ? LocationResult(
                latitude: -18,
                longitude: -65,
                timestamp: fixtureTime,
              )
            : null;
      await pumpPanel(
        tester,
        configFor(
          repo,
          departures: false,
          notices: scenario.fixedArea
              ? TrufiBolNoticesConfig(lat: -17.39, lon: -66.15)
              : TrufiBolNoticesConfig.v2(),
        ),
        location: location,
        noticesOrigin: scenario.origin,
      );
      expect(repo.v2Calls.single, scenario.expected);
      await removePanel(tester);
    });
  }

  testWidgets(
    'V2 without a valid position shows unavailable and does not query',
    (tester) async {
      final repo = WidgetNoticesV2Repository();
      final location = FakeLocation()
        ..permission = LocationPermissionStatus.denied;
      await pumpPanel(
        tester,
        configFor(repo, departures: false, notices: TrufiBolNoticesConfig.v2()),
        location: location,
        notices: true,
      );
      expect(find.text('Location temporarily unavailable'), findsOneWidget);
      expect(repo.v2Calls, isEmpty);
      expect(repo.noticeCalls, isEmpty);
      expect(location.permissionRequests, 0);
      await removePanel(tester);
    },
  );

  testWidgets('interurban notices follow small and large passenger movements', (
    tester,
  ) async {
    final start = tester.binding.clock.now();
    DateTime now() =>
        fixtureTime.add(tester.binding.clock.now().difference(start));
    final repo = WidgetNoticesV2Repository()..now = now;
    final location = FakeLocation();
    List<TrufiLayer> layers = [];
    List<LatLng> noticeMarkers() => [
      for (final layer in layers)
        if (layer.id == 'trufibol-notices')
          for (final marker in layer.markers) marker.position,
    ];
    LocationResult fix(double lat) =>
        LocationResult(latitude: lat, longitude: -66.15, timestamp: now());
    location.current = fix(-17.39);
    repo.onNoticesV2 = () async {
      final lat = repo.v2Calls.last.lat;
      final municipality = lat == -17.39
          ? 'Municipio A'
          : lat == -17.395
          ? 'Municipio B'
          : 'Municipio C';
      return snapshot(
        NoticesV2Response.fromJson({
          'ok': true,
          'time': now().toIso8601String(),
          'municipio': {
            'id': lat == -17.39
                ? 1
                : lat == -17.395
                ? 2
                : 3,
            'name': municipality,
          },
          'avisos': [
            {
              'id': 1,
              'kind': 'mensaje',
              'kind_label': 'Mensaje',
              'title': 'Aviso $municipality',
              'place': null,
              'text': null,
              'from': '2026-12-14',
              'to': null,
              'active': true,
              'authority': municipality,
              'lat': lat,
              'lon': -66.15,
              'distance_m': 0,
            },
          ],
        }),
        at: now(),
        ttl: const Duration(seconds: 60),
      );
    };
    await pumpPanel(
      tester,
      configFor(
        repo,
        departures: false,
        clock: now,
        notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
      ),
      location: location,
      onLayers: (value) => layers = value,
      noticesOrigin: const LatLng(-16, -64),
    );
    expect(repo.v2Calls.single.lat, -17.39);
    expect(find.text('Aviso Municipio A'), findsOneWidget);
    expect(noticeMarkers(), [const LatLng(-17.39, -66.15)]);
    location.updateFix(fix(-17.395)); // about 556 m, crossing a boundary
    await tester.pump(const Duration(seconds: 30));
    expect(repo.v2Calls, hasLength(1));
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(repo.v2Calls.last.lat, -17.395);
    expect(find.text('Aviso Municipio A'), findsNothing);
    expect(find.text('Aviso Municipio B'), findsOneWidget);
    expect(noticeMarkers(), [const LatLng(-17.395, -66.15)]);
    location.updateFix(fix(-17.42)); // more than 1 km
    await tester.pumpAndSettle();
    expect(find.text('Aviso Municipio B'), findsNothing);
    expect(noticeMarkers(), isEmpty);
    expect(repo.v2Calls, hasLength(2));
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(repo.v2Calls.map((call) => call.lat), [-17.39, -17.395, -17.42]);
    expect(find.text('Aviso Municipio C'), findsOneWidget);
    expect(noticeMarkers(), [const LatLng(-17.42, -66.15)]);
    location.permission = LocationPermissionStatus.denied;
    location.updateFix(fix(-17.43));
    await tester.pumpAndSettle();
    expect(find.text('Aviso Municipio C'), findsNothing);
    expect(noticeMarkers(), isEmpty);
    expect(find.text('Location temporarily unavailable'), findsOneWidget);
    await tester.pump(const Duration(seconds: 60));
    expect(repo.v2Calls, hasLength(3));
    expect(location.permissionRequests, 0);
    await removePanel(tester);
  });

  testWidgets('stale GPS expires and denied GPS uses labelled reference only', (
    tester,
  ) async {
    final start = tester.binding.clock.now();
    DateTime now() =>
        fixtureTime.add(tester.binding.clock.now().difference(start));
    final repo = WidgetNoticesV2Repository()..now = now;
    final location = FakeLocation()
      ..permission = LocationPermissionStatus.denied;
    location.current = LocationResult(
      latitude: -18,
      longitude: -65,
      timestamp: now(),
    );
    await pumpPanel(
      tester,
      configFor(
        repo,
        departures: false,
        clock: now,
        notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
      ),
      location: location,
    );
    expect(repo.v2Calls.single.lat, -17.39);
    expect(find.text('Notices for the reference location'), findsOneWidget);
    location.permission = LocationPermissionStatus.granted;
    location.updateFix(
      LocationResult(
        latitude: -18,
        longitude: -65,
        timestamp: now().subtract(const Duration(seconds: 5)),
      ),
    );
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(repo.v2Calls.last.lat, -18);
    expect(find.text('Notices for the reference location'), findsNothing);
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(repo.v2Calls, hasLength(2));
    expect(find.text('Location temporarily unavailable'), findsOneWidget);
    expect(find.text('Cochabamba'), findsNothing);
    expect(location.permissionRequests, 0);
    await removePanel(tester);
  });

  testWidgets('notices pause and resume using the latest passenger position', (
    tester,
  ) async {
    final start = tester.binding.clock.now();
    DateTime now() =>
        fixtureTime.add(tester.binding.clock.now().difference(start));
    final repo = WidgetNoticesV2Repository()..now = now;
    final location = FakeLocation()
      ..current = LocationResult(
        latitude: -17.39,
        longitude: -66.15,
        timestamp: now(),
      );
    await pumpPanel(
      tester,
      configFor(
        repo,
        departures: false,
        clock: now,
        notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
      ),
      location: location,
      noticesOrigin: const LatLng(-16, -64),
    );
    expect(repo.v2Calls.single.lat, -17.39);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 30));
    location.updateFix(
      LocationResult(latitude: -17.395, longitude: -66.15, timestamp: now()),
    );
    await tester.pump(const Duration(seconds: 15));
    expect(repo.v2Calls, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Cochabamba'), findsNothing);
    expect(repo.v2Calls, hasLength(1));
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(repo.v2Calls.map((call) => call.lat), [-17.39, -17.395]);
    expect(location.permissionRequests, 0);
    await removePanel(tester);
  });

  testWidgets('V2 notice markers exclude missing and invalid coordinates', (
    tester,
  ) async {
    final repo = WidgetNoticesV2Repository();
    List<TrufiLayer> layers = [];
    await pumpPanel(
      tester,
      configFor(
        repo,
        departures: false,
        notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
      ),
      onLayers: (value) => layers = value,
    );
    expect(find.text('Obra en la avenida'), findsNWidgets(2));
    expect(find.text('Coordenada inválida'), findsOneWidget);
    final markers = layers
        .singleWhere((layer) => layer.id == 'trufibol-notices')
        .markers;
    expect(markers, hasLength(1));
    expect(markers.single.position, const LatLng(-17.39, -66.15));
    await removePanel(tester);
  });

  testWidgets(
    'notices-only works without location; retains notices without points',
    (tester) async {
      final repo = WidgetNoticesV2Repository();
      List<TrufiLayer> layers = [];
      await pumpPanel(
        tester,
        configFor(
          repo,
          departures: false,
          notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
        ),
        location: FakeLocation()..permission = LocationPermissionStatus.denied,
        onLayers: (value) => layers = value,
      );
      expect(repo.calls, isEmpty);
      expect(repo.v2Calls.single, (lat: -17.39, lon: -66.15));
      expect(find.text('Obra en la avenida'), findsNWidgets(2));
      expect(find.text('Upcoming'), findsNWidgets(2));
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('No known end date'), findsNWidgets(3));
      expect(layers.single.id, 'trufibol-notices');
      expect(layers.single.markers, hasLength(1));
      await removePanel(tester);
    },
  );

  testWidgets(
    'tab visibility pauses arrivals; notice failure preserves selection',
    (tester) async {
      final repo = WidgetNoticesV2Repository()
        ..onNoticesV2 = () async =>
            throw const TrufiBolException(TrufiBolErrorKind.network);
      await pumpPanel(
        tester,
        configFor(
          repo,
          notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
        ),
      );
      await tester.ensureVisible(find.text('Wait for this vehicle'));
      await tester.tap(find.text('Wait for this vehicle'));
      await tester.pumpAndSettle();
      final before = repo.calls.length;
      await tester.ensureVisible(
        find.widgetWithText(ChoiceChip, 'Transport notices'),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Transport notices'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 2));
      expect(repo.calls, hasLength(before));
      expect(
        find.textContaining('We could not update notices.'),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.widgetWithText(ChoiceChip, 'Upcoming arrivals'),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Upcoming arrivals'));
      await tester.pumpAndSettle();
      expect(find.text('Plate: 9120SIM'), findsOneWidget);
      expect(repo.calls.last.lat, -17.391);
      expect(repo.calls.last.osm, 10692381);
      expect(repo.calls.last.radius, isNull);
      await removePanel(tester);
    },
  );

  testWidgets(
    '401 stops both private views until host revalidates and reopens',
    (tester) async {
      final repo = FakeTrufiBolRepository()
        ..onDeparture = (_) async =>
            throw const TrufiBolException(TrufiBolErrorKind.unauthorized);
      await pumpPanel(
        tester,
        configFor(repo, notices: TrufiBolNoticesConfig(municipio: 1)),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Transport notices'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 4));
      expect(repo.calls, hasLength(1));
      expect(repo.noticeCalls, isEmpty);
      expect(
        find.textContaining('We could not access arrivals.'),
        findsWidgets,
      );
      await removePanel(tester);
    },
  );

  testWidgets(
    'explicit new location search changes radio query, not an active selection',
    (tester) async {
      final repo = FakeTrufiBolRepository();
      final location = FakeLocation();
      await pumpPanel(tester, configFor(repo), location: location);
      location.fix = const LocationResult(latitude: -17.4, longitude: -66.2);
      await tester.tap(find.text('Search from my current location'));
      await tester.pumpAndSettle();
      expect(repo.calls.last.lat, -17.4);
      expect(repo.calls.last.lon, -66.2);
      expect(repo.calls.last.radius, 300);
      await removePanel(tester);
    },
  );

  testWidgets('notice validity expires visibly without requesting again', (
    tester,
  ) async {
    final start = tester.binding.clock.now();
    DateTime now() => DateTime.utc(
      2026,
      12,
      15,
      3,
      59,
      50,
    ).add(tester.binding.clock.now().difference(start));
    final repo = WidgetNoticesV2Repository()..validTo = '2026-12-14';
    await pumpPanel(
      tester,
      configFor(
        repo,
        departures: false,
        clock: now,
        notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
      ),
    );
    expect(find.text('Active'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Validity ended'), findsOneWidget);
    expect(repo.v2Calls, hasLength(1));
    await removePanel(tester);
  });

  for (final reachable in [false, null, true]) {
    testWidgets(
      'reachable=$reachable preserves estimated ETA without technical text',
      (tester) async {
        final repo = FakeTrufiBolRepository()
          ..onDeparture = (_) async => snapshot(
            departure(
              lines: [
                departureLine(next: [arrival(reachable: reachable)]),
              ],
            ),
          );
        await pumpPanel(tester, configFor(repo));
        expect(find.textContaining('catch'), findsNothing);
        expect(find.textContaining('9120SIM'), findsOneWidget);
        expect(find.textContaining('Arriving (estimated)'), findsOneWidget);
        await removePanel(tester);
      },
    );
  }

  testWidgets(
    'rapid change of plate cannot apply the previous pending answer',
    (tester) async {
      final repo = FakeTrufiBolRepository();
      final firstTracking = Completer<DataSnapshot<DepartureResponse>>();
      var trackedCalls = 0;
      final source = departure(
        lines: [
          departureLine(
            next: [
              arrival(),
              arrival(plate: 'OTHER2', eta: 6),
            ],
          ),
        ],
      );
      repo.onDeparture = (call) async {
        if (call.osm == null) return snapshot(source);
        trackedCalls++;
        return trackedCalls == 1 ? firstTracking.future : snapshot(source);
      };
      await pumpPanel(tester, configFor(repo));
      await tester.ensureVisible(find.text('Wait for this vehicle').first);
      await tester.tap(find.text('Wait for this vehicle').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.ensureVisible(find.text('Change vehicle or point'));
      await tester.tap(find.text('Change vehicle or point'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Wait for this vehicle').last);
      await tester.tap(find.text('Wait for this vehicle').last);
      await tester.pumpAndSettle();
      firstTracking.complete(
        snapshot(
          departure(
            lines: [
              departureLine(next: [arrival(plate: 'OTHER2', eta: 99)]),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final panel = tester.widget<VehicleTrackingPanel>(
        find.byType(VehicleTrackingPanel),
      );
      expect(panel.cubit.selection.vehicle.plate, 'OTHER2');
      expect(panel.cubit.lastArrival.etaMin, 6);
      await removePanel(tester);
    },
  );

  testWidgets(
    'destroyed host stops its root modal even if navigator survives',
    (tester) async {
      final repo = FakeTrufiBolRepository();
      final hostAlive = ValueNotifier(true);
      await pumpPanel(tester, configFor(repo), hostAlive: hostAlive);
      hostAlive.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(TrufiBolPanel), findsNothing);
      await tester.pump(const Duration(minutes: 2));
      expect(repo.calls, hasLength(1));
      hostAlive.dispose();
      await removePanel(tester);
    },
  );

  testWidgets('enabled HomeScreen retains wide side panel and existing map', (
    tester,
  ) async {
    mockGeolocatorWithFix(const LatLng(-17.39, -66.15));
    final repo = WidgetNoticesV2Repository();
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository(),
      requestService: ScriptedPlanService(),
    );
    final moves = await pumpHome(
      tester,
      planner,
      trufiBol: configFor(
        repo,
        notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15),
      ),
      physicalSize: const Size(2048, 1536),
      devicePixelRatio: 2,
    );
    expect(find.byTooltip('Upcoming arrivals'), findsNothing);
    await tester.tap(find.byTooltip('Transport notices'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(moves.layers.any((layer) => layer.id == 'trufibol-notices'), isTrue);
    expect(repo.calls, isEmpty);
    expect(repo.v2Calls, hasLength(1));
    expect(tester.takeException(), isNull);
    await removePanel(tester);
    await planner.close();
  });

  for (final locale in ['en', 'es', 'de']) {
    testWidgets('$locale dark theme and 2x text fit without overflow', (
      tester,
    ) async {
      final repo = FakeTrufiBolRepository();
      await pumpPanel(
        tester,
        configFor(repo),
        locale: Locale(locale),
        scale: 2,
        dark: true,
      );
      expect(tester.takeException(), isNull);
      expect(repo.calls, hasLength(1));
      await removePanel(tester);
    });
  }

  testWidgets(
    'layers retain original planner layers and only mark real points',
    (tester) async {
      late List<TrufiLayer> layers;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates:
              HomeScreenLocalizations.localizationsDelegates,
          supportedLocales: HomeScreenLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              layers = buildTrufiBolLayers(
                context: context,
                lines: [departureLine()],
                notices: [notice(), notice(id: 2, point: false)],
              );
              return const SizedBox();
            },
          ),
        ),
      );
      expect(layers.map((l) => l.id), [
        'trufibol-boarding',
        'trufibol-notices',
      ]);
      expect(layers.expand((l) => l.markers), hasLength(2));
      expect(layers.expand((l) => l.lines), isEmpty);
      expect(
        layers.first.markers.single.position,
        const LatLng(-17.391, -66.154),
      );
      await removePanel(tester);
    },
  );
}
