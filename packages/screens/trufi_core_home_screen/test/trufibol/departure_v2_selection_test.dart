import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_arrivals_v2.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_panel.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_approach_progress.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_v2_approach.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'alternatives_preparation_test.dart' show FakeId, FakeLocation;
import 'departure_v2_preparation_test.dart' show Resolver;
import 'fakes.dart';
import 'itinerary_integration_test.dart'
    show identityResolver, itinerary, transit, boarding, alighting;

const _origin = LatLng(-17.39, -66.15);
const _board = DepartureV2Point(lat: -17.3902, lon: -66.1502);

class _Repository extends FakeTrufiBolRepository
    implements TrufiBolDeparturesV2Repository {
  int v2Calls = 0;
  DepartureV2Point board = _board;
  List<DepartureV2Vehicle> vehicles = const [
    DepartureV2Vehicle(
      plate: 'FIRST',
      etaMin: 3,
      etaTime: '12:00',
      distanceM: 70,
    ),
    DepartureV2Vehicle(
      plate: 'SECOND',
      etaMin: 5,
      etaTime: '12:02',
      distanceM: 120,
    ),
  ];

  @override
  Future<DataSnapshot<DepartureV2Response>> getDeparturesV2({
    required double lat,
    required double lon,
    required List<int> osm,
    double? fromLat,
    double? fromLon,
    bool refresh = false,
  }) async {
    v2Calls++;
    final at = now();
    return DataSnapshot(
      fetchedAt: at,
      expiresAt: at.add(const Duration(seconds: 15)),
      data: DepartureV2Response(
        time: at,
        origin: DepartureV2Point(lat: lat, lon: lon),
        nextUpdateS: 15,
        results: [
          for (final id in osm)
            DepartureV2Result(
              osm: id,
              line: '10',
              to: 'Centro',
              board: board,
              next: vehicles,
            ),
        ],
      ),
    );
  }
}

class _Rig {
  _Rig(this.resolver) : repository = _Repository(), location = FakeLocation() {
    repository.now = () => now;
  }

  final TrufiBolItineraryResolver resolver;
  final _Repository repository;
  final FakeLocation location;
  late final AlternativesPreparation alternatives = AlternativesPreparation(
    locationService: location,
    deviceIdService: FakeId(),
    resolver: resolver,
  );
  late final DepartureV2Cubit cubit = DepartureV2Cubit(
    preparation: DepartureV2Preparation(alternatives),
    repository: repository,
    clock: () => now,
  );
  DateTime now = fixtureTime;
  List<TrufiLayer> layers = const [];
  final layerEvents = <String>[];
  bool closed = false;
  TrufiBolV2RouteDisplay? display;

  Future<void> select(routing.Itinerary trip) =>
      cubit.select(itineraries: [trip], origin: _origin);

  Future<void> showPanel(WidgetTester tester, {bool gpsEnabled = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        home: Scaffold(
          body: TrufiBolPanel(
            config: HomeScreenTrufiBolConfig(
              repository: repository,
              itineraryResolver: resolver,
              clock: () => now,
              gpsTrackingEnabled: gpsEnabled,
            ),
            locationService: location,
            itineraryDeparturesV2: cubit,
            onLayersChanged: (value) {
              layers = value;
              layerEvents.add('layers');
            },
            onV2RouteDisplayChanged: (selection, value) {
              display = value;
              layerEvents.add('route:${selection != null}:${value != null}');
            },
            onPassengerLocation: (_) {},
            onFocus: (_) {},
            onClose: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
    alternatives.dispose();
    location.dispose();
  }
}

void main() {
  testWidgets('V2 refresh keeps tracking while the boarding point moves', (
    tester,
  ) async {
    final rig = _Rig(identityResolver(withPrefix: true));
    rig.repository.onGps = (_) async => gpsSnapshot(rig.now, []);
    await rig.select(itinerary());
    await rig.showPanel(tester, gpsEnabled: true);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pumpAndSettle();
    final tracking = tester
        .widget<DepartureV2SelectedVehiclePanel>(
          find.byType(DepartureV2SelectedVehiclePanel),
        )
        .tracking;
    expect(tracking, isNotNull);
    final gpsCalls = rig.repository.gpsCalls;

    const nextBoard = DepartureV2Point(lat: -17.39, lon: -66.15);
    rig.repository.board = nextBoard;
    await rig.cubit.refresh();
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<DepartureV2SelectedVehiclePanel>(
            find.byType(DepartureV2SelectedVehiclePanel),
          )
          .tracking,
      same(tracking),
    );
    expect(rig.repository.gpsCalls, gpsCalls);
    expect(rig.cubit.state.selectedVehicle!.board, nextBoard);
    expect(rig.display!.main.first, const LatLng(-17.39, -66.15));
    expect(
      rig.layers
          .firstWhere((layer) => layer.id == 'trufibol-boarding')
          .markers
          .single
          .position,
      const LatLng(-17.39, -66.15),
    );
    await rig.dispose(tester);
  });

  testWidgets('V2 route callback precedes layers on select and clear', (
    tester,
  ) async {
    final rig = _Rig(identityResolver(withPrefix: true));
    await rig.select(itinerary());
    await rig.showPanel(tester);
    rig.layerEvents.clear();

    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pumpAndSettle();
    expect(rig.layerEvents, isNotEmpty);
    expect(rig.layerEvents.length.isEven, isTrue);
    for (var i = 0; i < rig.layerEvents.length; i += 2) {
      expect(rig.layerEvents[i], startsWith('route:'));
      expect(rig.layerEvents[i + 1], 'layers');
    }
    expect(rig.layerEvents.last, 'layers');
    expect(rig.layerEvents[rig.layerEvents.length - 2], 'route:true:true');

    rig.layerEvents.clear();
    rig.cubit.clearVehicleSelection();
    await tester.pumpAndSettle();
    expect(rig.layerEvents, isNotEmpty);
    expect(rig.layerEvents.length.isEven, isTrue);
    for (var i = 0; i < rig.layerEvents.length; i += 2) {
      expect(rig.layerEvents[i], startsWith('route:'));
      expect(rig.layerEvents[i + 1], 'layers');
    }
    expect(rig.layerEvents[rig.layerEvents.length - 2], 'route:false:false');
    expect(rig.layers, isEmpty);
    await rig.dispose(tester);
  });

  for (final entry in <String, DepartureV2Point>{
    'before': _board,
    'coincident': const DepartureV2Point(lat: -17.39, lon: -66.15),
    'after': const DepartureV2Point(lat: -17.389, lon: -66.149),
  }.entries) {
    testWidgets('V2 continuous display with board ${entry.key}', (
      tester,
    ) async {
      final rig = _Rig(identityResolver(withPrefix: true));
      rig.repository.board = entry.value;
      await rig.select(itinerary());
      await rig.showPanel(tester);
      await tester.tap(find.text('Wait for this vehicle').first);
      await tester.pumpAndSettle();
      final display = rig.display;
      expect(display, isNotNull);
      expect(display!.approach.segments.last.last, display.main.first);
      expect(display.main.first.latitude, closeTo(entry.value.lat, .000001));
      expect(display.main.last, alighting);
      final progress = TrufiBolApproachProgress(
        display.approach,
        main: display.main,
      );
      TrufiBolVehiclePosition position(double value, int seconds) =>
          TrufiBolVehiclePosition(
            plate: 'FIRST',
            osmRouteId: 101,
            directionId: 0,
            lat: value,
            lon: value + (-66.152 + 17.392),
            timestamp: fixtureTime.add(Duration(seconds: seconds)),
            ageSeconds: 0,
          );
      final first = progress.display(position(-17.3917, 1))!;
      final second = progress.display(position(-17.3913, 2))!;
      expect(
        second.segments.first.first.latitude,
        greaterThan(first.segments.first.first.latitude),
      );
      expect(second.segments.last.last, display.main.first);
      expect(rig.cubit.state.selectedVehicle!.context.leg.decodedPoints, [
        boarding,
        alighting,
      ]);
      await tester.tap(find.text('Change vehicle or point'));
      await tester.pumpAndSettle();
      expect(rig.display, isNull);
      await rig.dispose(tester);
    });
  }

  testWidgets(
    'selects either V2 vehicle with OSM, board and validated geometry',
    (tester) async {
      final rig = _Rig(identityResolver(withPrefix: true));
      await rig.select(itinerary());
      await rig.showPanel(tester);
      final buttons = find.text('Wait for this vehicle');
      expect(buttons, findsNWidgets(2));
      await tester.ensureVisible(buttons.last);
      await tester.tap(buttons.last);
      await tester.pumpAndSettle();
      final selected = rig.cubit.state.selectedVehicle!;
      expect(selected.osm, 101);
      expect(selected.vehicle.plate, 'SECOND');
      expect(selected.vehicle.etaMin, 5);
      expect(selected.board, same(_board));
      expect(selected.context.identity.geometry, isNotNull);
      expect(find.byType(DepartureV2SelectedVehiclePanel), findsOneWidget);
      expect(
        rig.layers.where((l) => l.id == 'trufibol-route-approach'),
        hasLength(1),
      );
      final marker = rig.layers
          .firstWhere((l) => l.id == 'trufibol-boarding')
          .markers
          .single;
      expect(marker.position, LatLng(_board.lat, _board.lon));
      expect(rig.repository.calls, isEmpty);
      expect(rig.repository.gpsCalls, 0);
      expect(rig.location.reads, 0);
      expect(rig.repository.v2Calls, 1);
      await tester.tap(find.text('Change vehicle or point'));
      await tester.pumpAndSettle();
      expect(rig.cubit.state.selectedVehicle, isNull);
      await tester.ensureVisible(find.text('Wait for this vehicle').first);
      await tester.tap(find.text('Wait for this vehicle').first);
      await tester.pumpAndSettle();
      expect(rig.cubit.state.selectedVehicle!.vehicle.plate, 'FIRST');
      await tester.tap(find.text('Stop waiting'));
      await tester.pumpAndSettle();
      expect(rig.closed, isTrue);
      expect(rig.cubit.state.selectedVehicle, isNull);
      await rig.dispose(tester);
    },
  );

  testWidgets('ETA counts down locally without additional requests', (
    tester,
  ) async {
    final resolver = Resolver();
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 101;
    final rig = _Rig(resolver);
    await rig.select(trip);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        home: Scaffold(body: ItineraryArrivalsV2(cubit: rig.cubit)),
      ),
    );
    expect(
      tester.widgetList<TrufiBolEta>(find.byType(TrufiBolEta)).first.etaMin,
      3,
    );
    rig.now = rig.now.add(const Duration(seconds: 61));
    await tester.pump(const Duration(seconds: 61));
    expect(
      tester.widgetList<TrufiBolEta>(find.byType(TrufiBolEta)).first.etaMin,
      2,
    );
    expect(rig.repository.v2Calls, 1);
    await rig.dispose(tester);
  });

  testWidgets('rejects expired, duplicate and previous-itinerary actions', (
    tester,
  ) async {
    final resolver = Resolver();
    final first = itinerary();
    final second = itinerary(
      legs: [
        transit(ids: ['trip-b'], shapeId: 'shape-b'),
      ],
    );
    resolver.ids[first.legs.first] = 101;
    resolver.ids[second.legs.first] = 102;
    final rig = _Rig(resolver);
    await rig.select(first);
    final route = rig.cubit.state.routes[101]!;
    final vehicle = route.result.next.first;
    expect(rig.cubit.canSelectVehicle(route, vehicle), isTrue);
    rig.now = rig.now.add(const Duration(seconds: 15));
    expect(rig.cubit.selectVehicle(route, vehicle), isFalse);
    expect(rig.cubit.state.selectedVehicle, isNull);
    rig.repository.vehicles = const [
      DepartureV2Vehicle(
        plate: 'SAME',
        etaMin: 2,
        etaTime: '12:00',
        distanceM: 10,
      ),
      DepartureV2Vehicle(
        plate: ' same ',
        etaMin: 4,
        etaTime: '12:02',
        distanceM: 20,
      ),
    ];
    await rig.select(first);
    final duplicate = rig.cubit.state.routes[101]!;
    expect(
      rig.cubit.canSelectVehicle(duplicate, duplicate.result.next.first),
      isFalse,
    );
    rig.repository.vehicles = const [
      DepartureV2Vehicle(
        plate: 'SECOND',
        etaMin: 5,
        etaTime: '12:02',
        distanceM: 120,
      ),
    ];
    await rig.select(first);
    final active = rig.cubit.state.routes[101]!;
    expect(rig.cubit.selectVehicle(active, active.result.next.single), isTrue);
    await rig.select(second);
    expect(rig.cubit.state.selectedVehicle, isNull);
    expect(
      rig.cubit.selectVehicle(duplicate, duplicate.result.next.first),
      isFalse,
    );
    expect(rig.cubit.state.routes.keys, [102]);
    rig.cubit.cancel();
    expect(rig.cubit.state.selectedVehicle, isNull);
    await rig.dispose(tester);
  });

  testWidgets('selection expires visually without GPS or validated geometry', (
    tester,
  ) async {
    final resolver = Resolver();
    final trip = itinerary();
    resolver.ids[trip.legs.first] = 101;
    final rig = _Rig(resolver);
    await rig.select(trip);
    await rig.showPanel(tester);
    await tester.ensureVisible(find.text('Wait for this vehicle').first);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pumpAndSettle();
    expect(rig.cubit.state.selectedVehicle!.vehicle.plate, 'FIRST');
    expect(rig.layers.where((l) => l.id == 'trufibol-route-approach'), isEmpty);
    expect(rig.layers.where((l) => l.id == 'trufibol-boarding'), hasLength(1));
    rig.now = rig.now.add(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('Last available estimate'), findsOneWidget);
    expect(rig.repository.v2Calls, 1);
    expect(rig.repository.gpsCalls, 0);
    expect(rig.location.reads, 0);
    await rig.dispose(tester);
  });

  testWidgets(
    'keeps selected plate across explicit refresh and marks disappearance',
    (tester) async {
      final resolver = Resolver();
      final trip = itinerary();
      resolver.ids[trip.legs.first] = 101;
      final rig = _Rig(resolver);
      await rig.select(trip);
      final route = rig.cubit.state.routes[101]!;
      expect(rig.cubit.selectVehicle(route, route.result.next.last), isTrue);
      rig.repository.vehicles = const [
        DepartureV2Vehicle(
          plate: 'SECOND',
          etaMin: 2,
          etaTime: '12:03',
          distanceM: 30,
        ),
      ];
      rig.now = rig.now.add(const Duration(seconds: 15));
      await rig.cubit.refresh();
      expect(rig.cubit.state.selectedVehicle!.vehicle.plate, 'SECOND');
      expect(rig.cubit.state.selectedVehicle!.vehicle.etaMin, 2);
      expect(rig.cubit.state.selectedVehicle!.missing, isFalse);
      rig.repository.vehicles = const [];
      rig.now = rig.now.add(const Duration(seconds: 15));
      await rig.cubit.refresh();
      expect(rig.cubit.state.selectedVehicle!.missing, isTrue);
      expect(rig.repository.v2Calls, 3);
      await tester.pump(const Duration(minutes: 1));
      expect(rig.repository.v2Calls, 3);
      await rig.dispose(tester);
    },
  );

  testWidgets('V2 approach ends at different board and shrinks with GPS', (
    tester,
  ) async {
    final rig = _Rig(identityResolver(withPrefix: true));
    var coordinate = -17.3915;
    rig.repository.onGps = (osm) async => gpsSnapshot(rig.now, [
      TrufiBolVehiclePosition(
        plate: 'FIRST',
        osmRouteId: osm,
        directionId: 0,
        lat: coordinate,
        lon: coordinate + (-66.152 + 17.392),
        timestamp: rig.now,
        ageSeconds: 0,
      ),
    ]);
    await rig.select(itinerary());
    await rig.showPanel(tester, gpsEnabled: true);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    List<LatLng> approach() => rig.layers
        .firstWhere((layer) => layer.id == 'trufibol-route-approach')
        .lines
        .single
        .position;
    final first = List<LatLng>.of(approach());
    expect(first.last.latitude, closeTo(_board.lat, .000001));
    expect(first.last.longitude, closeTo(_board.lon, .000001));
    expect(first.last, isNot(_origin));
    coordinate = -17.3908;
    rig.now = rig.now.add(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 20));
    await tester.pump();
    final second = approach();
    expect(second.first.latitude, greaterThan(first.first.latitude));
    expect(second.last.latitude, closeTo(_board.lat, .000001));
    expect(
      rig.layers.where((l) => l.id == 'trufibol-selected-vehicle'),
      hasLength(1),
    );
    await tester.ensureVisible(find.text('Change vehicle or point'));
    await tester.tap(find.text('Change vehicle or point'));
    await tester.pump();
    expect(rig.layers.where((l) => l.id == 'trufibol-route-approach'), isEmpty);
    await rig.dispose(tester);
  });

  testWidgets('V2 omits approach when board is outside validated geometry', (
    tester,
  ) async {
    final rig = _Rig(identityResolver(withPrefix: true));
    rig.repository.board = const DepartureV2Point(lat: -17.395, lon: -66.14);
    await rig.select(itinerary());
    await rig.showPanel(tester);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pumpAndSettle();
    expect(rig.layers.where((l) => l.id == 'trufibol-route-approach'), isEmpty);
    expect(rig.layers.where((l) => l.id == 'trufibol-boarding'), hasLength(1));
    expect(rig.display, isNull);
    await rig.dispose(tester);
  });

  testWidgets('V2 GPS tracks the selected OSM and plate, expires and stops', (
    tester,
  ) async {
    final rig = _Rig(identityResolver(withPrefix: true));
    TrufiBolVehiclePosition position(
      String plate,
      int osm,
      int direction,
      DateTime at, {
      double lat = -17.36,
    }) => TrufiBolVehiclePosition(
      plate: plate,
      osmRouteId: osm,
      directionId: direction,
      lat: lat,
      lon: -66.15,
      timestamp: at,
      ageSeconds: 0,
    );
    rig.repository.onGps = (osm) async => gpsSnapshot(rig.now, [
      position('FIRST', 102, 0, rig.now),
      position('OTHER', osm, 1, rig.now),
      position(' first ', osm, 1, fixtureTime),
    ]);
    await rig.select(itinerary());
    await rig.showPanel(tester, gpsEnabled: true);
    await tester.ensureVisible(find.text('Wait for this vehicle').first);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(rig.repository.gpsCalls, 1);
    expect(rig.repository.v2Calls, 1);
    expect(rig.repository.calls, isEmpty);
    expect(
      rig.layers
          .firstWhere((l) => l.id == 'trufibol-selected-vehicle')
          .markers
          .single
          .position,
      const LatLng(-17.36, -66.15),
    );
    expect(
      rig.layers
          .firstWhere((l) => l.id == 'trufibol-boarding')
          .markers
          .single
          .position,
      LatLng(_board.lat, _board.lon),
    );
    rig.now = fixtureTime.add(const Duration(seconds: 91));
    await tester.pump(const Duration(seconds: 91));
    await tester.pump();
    expect(
      rig.layers.where((l) => l.id == 'trufibol-selected-vehicle'),
      isEmpty,
    );
    await tester.ensureVisible(find.text('Change vehicle or point'));
    await tester.tap(find.text('Change vehicle or point'));
    await tester.pump();
    final calls = rig.repository.gpsCalls;
    rig.now = rig.now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(rig.repository.gpsCalls, calls);
    expect(rig.repository.v2Calls, 1);
    await rig.dispose(tester);
  });

  testWidgets(
    'V2 GPS discards late replies after selection changes and rejects conflicting directions',
    (tester) async {
      final rig = _Rig(identityResolver(withPrefix: true));
      final pending = Completer<DataSnapshot<TrufiBolGpsSnapshot>>();
      TrufiBolVehiclePosition position(String plate, int direction) =>
          TrufiBolVehiclePosition(
            plate: plate,
            osmRouteId: 101,
            directionId: direction,
            lat: -17.36,
            lon: -66.15,
            timestamp: rig.now,
            ageSeconds: 0,
          );
      rig.repository.onGps = (_) => rig.repository.gpsCalls == 1
          ? pending.future
          : Future.value(
              gpsSnapshot(rig.now, [
                position('SECOND', 0),
                position('SECOND', 1),
              ]),
            );
      await rig.select(itinerary());
      await rig.showPanel(tester, gpsEnabled: true);
      await tester.ensureVisible(find.text('Wait for this vehicle').first);
      await tester.tap(find.text('Wait for this vehicle').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(rig.repository.gpsCalls, 1);
      await tester.tap(find.text('Change vehicle or point'));
      await tester.pump();
      await tester.ensureVisible(find.text('Wait for this vehicle').last);
      await tester.tap(find.text('Wait for this vehicle').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(rig.repository.gpsCalls, 2);
      pending.complete(gpsSnapshot(rig.now, [position('FIRST', 0)]));
      await tester.pump();
      await tester.pump();
      expect(rig.cubit.state.selectedVehicle!.vehicle.plate, 'SECOND');
      expect(
        rig.layers.where((l) => l.id == 'trufibol-selected-vehicle'),
        isEmpty,
      );
      expect(rig.repository.v2Calls, 1);
      await rig.dispose(tester);
    },
  );

  testWidgets('V2 GPS respects Retry-After and suspends with the app', (
    tester,
  ) async {
    final rig = _Rig(identityResolver(withPrefix: true));
    rig.repository.onGps = (_) async {
      if (rig.repository.gpsCalls == 1) {
        throw TrufiBolException(
          TrufiBolErrorKind.rateLimited,
          retryAt: fixtureTime.add(const Duration(seconds: 60)),
        );
      }
      return gpsSnapshot(rig.now, []);
    };
    await rig.select(itinerary());
    await rig.showPanel(tester, gpsEnabled: true);
    await tester.ensureVisible(find.text('Wait for this vehicle').first);
    await tester.tap(find.text('Wait for this vehicle').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(rig.repository.gpsCalls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    rig.now = fixtureTime.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    expect(rig.repository.gpsCalls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    rig.now = fixtureTime.add(const Duration(seconds: 59));
    await tester.pump(const Duration(seconds: 29));
    expect(rig.repository.gpsCalls, 1);
    rig.now = fixtureTime.add(const Duration(seconds: 60));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(rig.repository.gpsCalls, 2);
    expect(rig.repository.v2Calls, 1);
    expect(rig.repository.calls, isEmpty);
    await rig.dispose(tester);
  });
  testWidgets(
    'shared OSM keeps each alternative context without another request',
    (tester) async {
      final resolver = Resolver();
      final first = itinerary();
      final second = itinerary();
      resolver.ids[first.legs.first] = 101;
      resolver.ids[second.legs.first] = 101;
      final rig = _Rig(resolver);
      await rig.cubit.select(
        itineraries: [first, second],
        activeItinerary: first,
        origin: _origin,
      );
      final route = rig.cubit.activeRoutes[101]!;
      expect(rig.cubit.selectVehicle(route, route.result.next.first), isTrue);
      expect(
        identical(rig.cubit.state.selectedVehicle!.context.itinerary, first),
        isTrue,
      );
      rig.cubit.setActiveItinerary(second);
      expect(rig.cubit.state.selectedVehicle, isNull);
      expect(rig.cubit.selectVehicle(route, route.result.next.last), isTrue);
      expect(
        identical(rig.cubit.state.selectedVehicle!.context.itinerary, second),
        isTrue,
      );
      expect(
        identical(
          rig.cubit.state.selectedVehicle!.context.leg,
          second.legs.first,
        ),
        isTrue,
      );
      expect(rig.repository.v2Calls, 1);
      rig.now = rig.now.add(const Duration(seconds: 16));
      rig.cubit.clearVehicleSelection();
      expect(rig.cubit.selectVehicle(route, route.result.next.first), isFalse);
      await rig.dispose(tester);
    },
  );

  testWidgets('alternative routes expose only active itinerary OSM', (
    tester,
  ) async {
    final resolver = Resolver();
    final first = itinerary();
    final second = itinerary();
    resolver.ids[first.legs.first] = 101;
    resolver.ids[second.legs.first] = 202;
    final rig = _Rig(resolver);
    await rig.cubit.select(
      itineraries: [first, second],
      activeItinerary: first,
      origin: _origin,
    );
    final previous = rig.cubit.activeRoutes[101]!;
    expect(rig.cubit.activeRoutes.keys, [101]);
    rig.cubit.setActiveItinerary(second);
    expect(rig.cubit.activeRoutes.keys, [202]);
    expect(
      rig.cubit.selectVehicle(previous, previous.result.next.first),
      isFalse,
    );
    final route = rig.cubit.activeRoutes[202]!;
    expect(rig.cubit.selectVehicle(route, route.result.next.last), isTrue);
    expect(rig.cubit.state.selectedVehicle!.osm, 202);
    expect(rig.repository.v2Calls, 1);
    await rig.dispose(tester);
  });
  testWidgets(
    'switching alternatives clears tracking and uses the new OSM geometry',
    (tester) async {
      final first = itinerary();
      final second = itinerary(
        legs: [
          transit(ids: ['trip-b'], shapeId: 'shape-b'),
        ],
      );
      final rig = _Rig(identityResolver(withPrefix: true));
      final gpsOsm = <int>[];
      rig.repository.onGps = (osm) async {
        gpsOsm.add(osm);
        return gpsSnapshot(rig.now, []);
      };
      await rig.cubit.select(
        itineraries: [first, second],
        activeItinerary: first,
        origin: _origin,
      );
      await rig.showPanel(tester, gpsEnabled: true);
      await tester.tap(find.text('Wait for this vehicle').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(gpsOsm, [101]);
      expect(
        rig.layers.where((l) => l.id == 'trufibol-route-approach'),
        hasLength(1),
      );
      rig.cubit.setActiveItinerary(second);
      await tester.pump();
      await tester.pump();
      expect(rig.cubit.state.selectedVehicle, isNull);
      expect(
        rig.layers.where((l) => l.id == 'trufibol-route-approach'),
        isEmpty,
      );
      await tester.ensureVisible(find.text('Wait for this vehicle').last);
      await tester.tap(find.text('Wait for this vehicle').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(gpsOsm, [101, 102]);
      final selection = rig.cubit.state.selectedVehicle!;
      expect(selection.osm, 102);
      expect(identical(selection.context.itinerary, second), isTrue);
      expect(selection.context.identity.geometry, isNotNull);
      expect(
        rig.layers.where((l) => l.id == 'trufibol-route-approach'),
        isEmpty,
      );
      expect(rig.repository.v2Calls, 1);
      await rig.dispose(tester);
    },
  );
}
