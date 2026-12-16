import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_base_widgets/trufi_core_base_widgets.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_panel.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';

import 'fakes.dart';
import 'widgets_test.dart' show FakeLocation;

class PendingGeometry implements TrufiBolGeometryResolver {
  final pending = <int, Completer<TrufiBolRouteGeometry?>>{};
  @override
  Future<TrufiBolRouteGeometry?> resolve(int osm) =>
      pending.putIfAbsent(osm, () => Completer()).future;
}

class SessionHarness {
  int gestures = 0;
  int recenters = 0;
  bool open = true;
  double height = 0;
  List<TrufiLayer> layers = [];
  final focused = <LatLng>[];
  final navigator = GlobalKey<NavigatorState>();

  Future<void> pump(
    WidgetTester tester,
    FakeTrufiBolRepository repo, {
    TrufiBolGeometryResolver? resolver,
    double scale = 1,
    bool dark = false,
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        locale: locale,
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleUpdate: (_) => gestures++,
                    child: const SizedBox.expand(),
                  ),
                ),
                Positioned(
                  top: 30,
                  left: 20,
                  child: IconButton(
                    tooltip: 'Map location',
                    onPressed: () => recenters++,
                    icon: const Icon(Icons.my_location),
                  ),
                ),
                if (open)
                  Positioned.fill(
                    child: TrufiBolPanel(
                      config: HomeScreenTrufiBolConfig(
                        repository: repo,
                        clock: tester.binding.clock.now,
                        geometryResolver: resolver,
                      ),
                      locationService: FakeLocation(),
                      onClose: () => setState(() {
                        open = false;
                        layers = [];
                      }),
                      onHeightChanged: (value) => height = value,
                      onLayersChanged: (value) => layers = value,
                      onPassengerLocation: (_) {},
                      onFocus: focused.add,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

TrufiBolRouteGeometry geometry(double offset) => TrufiBolRouteGeometry(
  points: [LatLng(-17.39 + offset, -66.15), LatLng(-17.38 + offset, -66.14)],
);

Future<void> select(WidgetTester tester, {bool last = false}) async {
  final action = find.text('Wait for this vehicle');
  await tester.ensureVisible(last ? action.last : action.first);
  await tester.tap(last ? action.last : action.first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('tracking starts compact after expanded arrivals', (
    tester,
  ) async {
    final harness = SessionHarness();
    await harness.pump(tester, FakeTrufiBolRepository());
    final sheet = tester.widget<TrufiBottomSheet>(
      find.byType(TrufiBottomSheet),
    );
    sheet.controller!.jumpTo(.8);
    await tester.pumpAndSettle();
    expect(harness.height, closeTo(600 * .8, 2));
    await select(tester);
    expect(harness.height, closeTo(600 * .35, 2));
    sheet.controller!.jumpTo(.7);
    await tester.pumpAndSettle();
    expect(harness.height, closeTo(600 * .7, 2));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(harness.height, closeTo(600 * .35, 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('arrivals scroll keeps controls and returns from tracking', (
    tester,
  ) async {
    final repo = FakeTrufiBolRepository()
      ..onDeparture = (_) async => snapshot(
        departure(
          lines: [
            departureLine(
              next: [
                for (var i = 0; i < 8; i++)
                  arrival(plate: 'TEST$i', eta: i + 1),
              ],
            ),
          ],
        ),
        at: tester.binding.clock.now(),
      );
    final harness = SessionHarness();
    await harness.pump(tester, repo);
    expect(harness.height, closeTo(600 * .35, 2));
    final calls = repo.calls.length;
    final scrollable = find.descendant(
      of: find.byType(TrufiBottomSheet),
      matching: find.byType(Scrollable),
    );
    await tester.drag(scrollable, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(repo.calls, hasLength(calls));
    expect(find.byTooltip('Refresh'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.ensureVisible(find.text('Plate: TEST7'));
    expect(
      tester.getRect(find.text('Plate: TEST7')).bottom,
      lessThanOrEqualTo(600),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    final offset = position.pixels;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(offset, 1));
    await select(tester, last: true);
    expect(find.text('Waiting for your trufi'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Upcoming arrivals'), findsOneWidget);
    expect(harness.open, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'persistent wait leaves map pan, pinch and controls interactive; stop cleans session',
    (tester) async {
      final repo = FakeTrufiBolRepository();
      final harness = SessionHarness();
      await harness.pump(tester, repo);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(TrufiBottomSheet), findsOneWidget);
      await select(tester);
      expect(harness.height, lessThan(600 * .5));
      await tester.dragFrom(const Offset(300, 100), const Offset(60, 10));
      final panCount = harness.gestures;
      expect(panCount, greaterThan(0));
      final a = await tester.startGesture(const Offset(250, 150), pointer: 1);
      final b = await tester.startGesture(const Offset(350, 150), pointer: 2);
      await a.moveBy(const Offset(-40, 0));
      await b.moveBy(const Offset(40, 0));
      await a.up();
      await b.up();
      expect(harness.gestures, greaterThan(panCount));
      await tester.tap(find.byTooltip('Map location'));
      expect(harness.recenters, 1);
      final count = harness.focused.length;
      await tester.tap(find.byTooltip('Recenter waiting point'));
      expect(harness.focused, hasLength(count + 1));
      final calls = repo.calls.length;
      await tester.ensureVisible(find.text('Stop waiting'));
      await tester.tap(find.text('Stop waiting'));
      await tester.pumpAndSettle();
      expect(harness.layers, isEmpty);
      expect(find.byType(TrufiBolPanel), findsNothing);
      await tester.pump(const Duration(minutes: 1));
      expect(repo.calls, hasLength(calls));
      expect(repo.disposed, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'late geometry cannot replace a new homonymous variant or survive cancellation',
    (tester) async {
      final resolver = PendingGeometry();
      final repo = FakeTrufiBolRepository()
        ..onDeparture = (_) async => snapshot(
          departure(
            lines: [
              departureLine(osm: 101),
              departureLine(osm: 102, next: [arrival(plate: 'SECOND')]),
            ],
          ),
        );
      final harness = SessionHarness();
      await harness.pump(tester, repo, resolver: resolver);
      expect(find.text('Alto Valle Hermoso'), findsNWidgets(2));
      expect(find.textContaining('OSM'), findsNothing);
      await select(tester);
      await tester.ensureVisible(find.text('Change vehicle or point'));
      await tester.tap(find.text('Change vehicle or point'));
      await tester.pumpAndSettle();
      await select(tester, last: true);
      resolver.pending[102]!.complete(geometry(.01));
      await tester.pumpAndSettle();
      // No selected planner leg: neither a full route nor a guessed prefix.
      expect(harness.layers.expand((l) => l.lines), isEmpty);
      resolver.pending[101]!.complete(geometry(0));
      await tester.pumpAndSettle();
      expect(harness.layers.expand((l) => l.lines), isEmpty);
      expect(
        harness.layers
            .expand((l) => l.markers)
            .any((m) => m.id.contains('vehicle')),
        isFalse,
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(harness.layers, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'covering persistent session pauses polling and back closes only panel',
    (tester) async {
      final repo = FakeTrufiBolRepository();
      final harness = SessionHarness();
      await harness.pump(tester, repo);
      harness.navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Covered')),
        ),
      );
      await tester.pumpAndSettle();
      final before = repo.calls.length;
      await tester.pump(const Duration(minutes: 1));
      expect(repo.calls, hasLength(before));
      expect(harness.layers, isEmpty);
      harness.navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(repo.calls.length, before + 1);
      await harness.navigator.currentState!.maybePop();
      await tester.pumpAndSettle();
      expect(harness.open, isFalse);
      expect(harness.navigator.currentState!.canPop(), isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final locale in ['es', 'en', 'de']) {
    for (final dark in [false, true]) {
      testWidgets(
        'small persistent panel $locale dark=$dark supports 2x text and close',
        (tester) async {
          tester.view.physicalSize = const Size(360, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final harness = SessionHarness();
          await harness.pump(
            tester,
            FakeTrufiBolRepository(),
            scale: 2,
            dark: dark,
            locale: Locale(locale),
          );
          expect(tester.takeException(), isNull);
          final context = tester.element(find.byType(TrufiBolPanel));
          await tester.tap(
            find.byTooltip(HomeScreenLocalizations.of(context).trufiBolClose),
          );
          await tester.pumpAndSettle();
          expect(harness.open, isFalse);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
