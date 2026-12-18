import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_departures_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_panel.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_utils/trufi_core_utils.dart';

import '../support/home_harness.dart';
import 'fakes.dart';
import 'itinerary_integration_test.dart'
    show boarding, alighting, identityResolver, itinerary, transit;

class _LegacyRig {
  _LegacyRig(this.repo, this.config)
    : cubit = ItineraryDeparturesCubit(config)..setAvailable(true);
  final FakeTrufiBolRepository repo;
  final HomeScreenTrufiBolConfig config;
  final ItineraryDeparturesCubit cubit;
  final LocationService locationService = LocationService();
  List<TrufiLayer> layers = const [];

  Future<void> show(
    WidgetTester tester, {
    routing.Itinerary? value,
    Locale locale = const Locale('en'),
    bool dark = false,
    double scale = 1,
  }) async {
    await cubit.select(value ?? itinerary());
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
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => TrufiBolPanel(
                  config: config,
                  locationService: locationService,
                  itineraryDepartures: cubit,
                  onLayersChanged: (value) => layers = value,
                  onPassengerLocation: (_) {},
                  onFocus: (_) {},
                ),
              ),
              child: const Text('Open legacy itinerary panel'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open legacy itinerary panel'));
    await tester.pumpAndSettle();
  }

  Future<void> track(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Wait for this vehicle').first);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pumpAndSettle();
    expect(find.byType(VehicleTrackingPanel), findsOneWidget);
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
    locationService.dispose();
  }
}

_LegacyRig _rig({
  TrufiBolGeometryResolver? geometryResolver,
  bool gps = false,
  DateTime Function()? clock,
}) {
  final repo = FakeTrufiBolRepository()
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
  return _LegacyRig(
    repo,
    HomeScreenTrufiBolConfig(
      repository: repo,
      clock: clock ?? () => fixtureTime,
      geometryResolver: geometryResolver ?? identityResolver(),
      itineraryResolver: geometryResolver is _BrokenGeometry
          ? _IdentityWithoutGeometry()
          : null,
      gpsTrackingEnabled: gps,
    ),
  );
}

class _BrokenGeometry implements TrufiBolGeometryResolver {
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
  testWidgets(
    'GPS clips the displayed approach and expiry restores it without extra requests',
    (tester) async {
      mockGeolocatorWithFix(const LatLng(-17.395, -66.16));
      var now = fixtureTime;
      final rig = _rig(
        geometryResolver: identityResolver(withPrefix: true),
        gps: true,
        clock: () => now,
      );
      final pending = Completer<DataSnapshot<TrufiBolGpsSnapshot>>();
      rig.repo.onGps = (osm) => rig.repo.gpsCalls == 1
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
      await rig.show(tester);
      await rig.track(tester);
      final clipped = rig.layers
          .firstWhere((l) => l.id == 'trufibol-route-approach')
          .lines
          .first
          .position;
      expect(clipped.first.latitude, closeTo(-17.391, .00002));
      expect(clipped.last, boarding);
      expect(rig.repo.gpsCalls, 1);
      now = fixtureTime.add(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 20));
      expect(rig.repo.gpsCalls, 2);
      now = fixtureTime.add(const Duration(seconds: 91));
      await tester.pump(const Duration(seconds: 71));
      await tester.pump();
      final restored = rig.layers
          .firstWhere((l) => l.id == 'trufibol-route-approach')
          .lines
          .first
          .position;
      expect(restored.first.latitude, closeTo(-17.392, .00002));
      expect(rig.repo.gpsCalls, 2);
      await rig.dispose(tester);
      pending.complete(gpsSnapshot(now, []));
    },
  );

  for (final (name, prefix, osm, direction, valid, broken, expected) in [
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
      final rig = _rig(
        geometryResolver: broken
            ? _BrokenGeometry()
            : identityResolver(withPrefix: prefix),
        gps: true,
      );
      rig.repo.onGeometry = (_) async => snapshot(
        TrufiBolRouteGeometries(
          attribution: '© OpenStreetMap contributors',
          routes: [
            TrufiBolRouteGeometryFeature(
              osmRouteId: osm,
              directionId: direction,
              points: valid
                  ? [(-66.153, -17.393), (-66.15, -17.39), (-66.14, -17.38)]
                  : [(-66.17, -17.42), (-66.16, -17.41)],
            ),
          ],
        ),
      );
      await rig.show(tester);
      await rig.track(tester);
      final approach = rig.layers
          .where((l) => l.id == 'trufibol-route-approach')
          .toList();
      if (expected == null) {
        expect(approach, isEmpty);
      } else {
        expect(approach, hasLength(1));
        expect(
          approach.single.lines.single.position.first.latitude,
          closeTo(expected, .00001),
        );
        expect(approach.single.lines.single.position.last, boarding);
      }
      await rig.dispose(tester);
    });
  }

  for (final (prefix, offset) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets('legacy waiting and layers prefix=$prefix offset=$offset', (
      tester,
    ) async {
      final rig = _rig(geometryResolver: identityResolver(withPrefix: prefix));
      final value = itinerary(
        legs: offset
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
      await rig.show(tester, value: value);
      expect(rig.repo.calls.single.osm, 101);
      await rig.track(tester);
      final tracking = tester.widget<VehicleTrackingPanel>(
        find.byType(VehicleTrackingPanel),
      );
      expect(tracking.cubit.selection.plannedBoardingPoint, boarding);
      expect(tracking.cubit.selection.useOriginReference, isFalse);
      expect(rig.repo.calls.last.radius, isNull);
      expect(rig.repo.calls.last.lat, boarding.latitude);
      expect(rig.layers.any((l) => l.id == 'trufibol-boarding'), isFalse);
      expect(rig.layers.any((l) => l.id == 'trufibol-route'), isFalse);
      expect(
        rig.layers.where((l) => l.id == 'trufibol-route-approach'),
        hasLength(prefix ? 1 : 0),
      );
      if (prefix) {
        final layer = rig.layers.firstWhere(
          (l) => l.id == 'trufibol-route-approach',
        );
        expect(layer.lines.single.position.last, boarding);
        expect(layer.lines.single.lineWidth, 3);
        expect(
          layer.lines.single.color,
          const Color(0xFF7E57C2).withValues(alpha: .45),
        );
        final staticPoints = layer.lines.single.position.toList();
        await tester.pump(const Duration(seconds: 16));
        expect(
          rig.layers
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
          rig.layers.where((l) => l.id == 'trufibol-route-approach'),
          isEmpty,
        );
        await rig.track(tester);
        expect(
          rig.layers.where((l) => l.id == 'trufibol-route-approach'),
          hasLength(1),
        );
        expect(rig.repo.calls, hasLength(2));
      }
      await tester.ensureVisible(find.text('Stop waiting'));
      await tester.tap(find.text('Stop waiting'));
      await tester.pumpAndSettle();
      expect(find.byType(VehicleTrackingPanel), findsNothing);
      expect(rig.repo.calls, hasLength(prefix ? 2 : 1));
      await rig.dispose(tester);
    });
  }

  testWidgets('closing legacy waiting cancels its observation and late reply', (
    tester,
  ) async {
    final rig = _rig(geometryResolver: identityResolver(withPrefix: true));
    await rig.show(tester);
    await rig.track(tester);
    final tracking = tester
        .widget<VehicleTrackingPanel>(find.byType(VehicleTrackingPanel))
        .cubit;
    final pending = Completer<DataSnapshot<DepartureResponse>>();
    final original = rig.repo.onDeparture!;
    rig.repo.onDeparture = (call) =>
        call.osm == 101 ? pending.future : original(call);
    await tester.pump(const Duration(seconds: 20));
    expect(rig.repo.calls, hasLength(2));
    await rig.dispose(tester);
    expect(tracking.isClosed, isTrue);
    final published = rig.layers;
    pending.complete(snapshot(departure()));
    await tester.pump();
    expect(rig.layers, same(published));
  });

  for (final language in ['en', 'es', 'de']) {
    for (final dark in [false, true]) {
      testWidgets(
        'legacy arrivals and waiting fit $language dark=$dark at 360px and 2x text',
        (tester) async {
          tester.view.physicalSize = const Size(720, 1280);
          tester.view.devicePixelRatio = 2;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final rig = _rig();
          await rig.show(
            tester,
            locale: Locale(language),
            dark: dark,
            scale: 2,
          );
          final l10n = HomeScreenLocalizations.of(
            tester.element(find.byType(TrufiBolPanel)),
          );
          await tester.ensureVisible(find.text(l10n.trufiBolSelect).first);
          await tester.tap(find.text(l10n.trufiBolSelect).first);
          await tester.pumpAndSettle();
          expect(find.byType(VehicleTrackingPanel), findsOneWidget);
          expect(tester.takeException(), isNull);
          await rig.dispose(tester);
        },
      );
    }
  }
}
