import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/mailbox_v2_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/mailbox_v2_panel.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';
import '../support/home_harness.dart';
import 'fakes.dart';

class MailboxFake extends FakeTrufiBolRepository
    implements TrufiBolMailboxRepository {
  final reports = <MailboxReport>[];
  int typesCalls = 0;
  Future<MailboxReceipt> Function()? onSubmit;
  @override
  Future<DataSnapshot<MailboxTypes>> getMailboxTypes() async {
    typesCalls++;
    return snapshot(
      MailboxTypes(
        kinds: [
          const MailboxChoice('reclamo', 'Reclamo'),
          const MailboxChoice('emergencia', 'Emergencia'),
          const MailboxChoice('objeto_perdido', 'Objeto perdido'),
          const MailboxChoice('calificacion', 'Calificación'),
        ],
        complaintTypes: [const MailboxChoice('desvio', 'Desvío')],
      ),
      at: fixtureTime,
      ttl: const Duration(hours: 1),
    );
  }

  @override
  Future<DataSnapshot<List<TrufiBolRoute>>> getRoutes({
    bool refresh = false,
  }) async => snapshot([
    const TrufiBolRoute(
      osmRouteId: 10716534,
      routeName: 'Centro hacia el norte',
      from: 'Centro',
      to: 'Norte',
      line: '111',
      subline: '',
      operator: 'Organización',
      municipioCode: 'CBB',
    ),
  ]);

  @override
  Future<MailboxReceipt> submitMailbox(MailboxReport report) async {
    reports.add(report);
    return onSubmit != null
        ? onSubmit!()
        : const MailboxReceipt(
            ticket: 'TICKET123',
            kind: 'reclamo',
            type: 'desvio',
            level: 'probable',
            candidates: ['123ABC'],
            delivered: false,
          );
  }

  @override
  Future<MailboxTicket> getMailboxTicket(String ticket) async =>
      MailboxTicket(ticket, 'reclamo', 'en_revision', fixtureTime);
}

class DeniedMailboxLocation extends LocationService {
  int checks = 0;
  int requests = 0;
  @override
  Future<LocationPermissionStatus> checkPermission() async {
    checks++;
    return LocationPermissionStatus.denied;
  }

  @override
  Future<LocationPermissionStatus> requestPermission() async {
    requests++;
    return LocationPermissionStatus.denied;
  }
}

class TrackingMailboxLocation extends LocationService {
  TrackingMailboxLocation(this.now);
  final DateTime Function() now;
  int freshRequests = 0;
  @override
  bool get isTracking => true;
  @override
  LocationResult? get currentLocation => LocationResult(
    latitude: -17,
    longitude: -66,
    timestamp: now().subtract(const Duration(minutes: 1)),
  );
  @override
  Future<LocationPermissionStatus> checkPermission() async =>
      LocationPermissionStatus.granted;
  @override
  Future<LocationResult?> getCurrentLocation({
    Object? accuracy,
    Duration? timeout,
  }) async {
    freshRequests++;
    return LocationResult(latitude: -17.1, longitude: -66.1, timestamp: now());
  }
}

class MutableMailboxLocation extends LocationService {
  MutableMailboxLocation(this.now);
  final DateTime Function() now;
  Future<LocationResult?> Function()? nextFix;
  int requests = 0;

  @override
  Future<LocationPermissionStatus> checkPermission() async =>
      LocationPermissionStatus.granted;

  @override
  Future<LocationResult?> getCurrentLocation({
    Object? accuracy,
    Duration? timeout,
  }) async {
    requests++;
    if (nextFix != null) return nextFix!();
    return LocationResult(
      latitude: -17 - requests / 10,
      longitude: -66,
      timestamp: now(),
    );
  }
}

Future<void> prepareMailboxReport(
  WidgetTester tester,
  MailboxFake repo,
  LocationService location,
  DateTime Function() clock, {
  required bool riding,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MailboxV2Panel(
          repository: repo,
          routes: repo,
          locationService: location,
          clock: clock,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(riding ? 'Sí' : 'No / antes'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Categoría'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Reclamo').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Tipo de reclamo'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Desvío').last);
  await tester.pumpAndSettle();
}

Future<void> tapMailboxButton(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    100,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pump();
}

void main() {
  test(
    'consented capture every 20 seconds, revocation discards late samples and timer stops',
    () {
      fakeAsync((async) {
        final repo = MailboxFake();
        DateTime clock() => fixtureTime.add(async.elapsed);
        var calls = 0;
        Completer<MailboxTracePoint?>? pending;
        final cubit = MailboxV2Cubit(
          repository: repo,
          clock: clock,
          sampleLocation: (_) async {
            calls++;
            if (pending != null) return pending.future;
            return MailboxTracePoint(clock(), -17, -66);
          },
        );
        cubit.load();
        async.flushMicrotasks();
        expect(calls, 0);
        cubit.startTrace();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 40));
        expect(cubit.trace.length, 3);
        pending = Completer();
        async.elapse(const Duration(seconds: 20));
        cubit.clearTrace();
        pending.complete(MailboxTracePoint(clock(), -17, -66));
        async.flushMicrotasks();
        expect(cubit.trace, isEmpty);
        pending = null;
        cubit.startTrace();
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 3));
        expect(cubit.state.recording, false);
        final count = calls;
        async.elapse(const Duration(minutes: 1));
        expect(calls, count);
        cubit.close();
        async.flushMicrotasks();
      });
    },
  );
  test('busy and uncertain POST disables duplicate submissions', () async {
    final repo = MailboxFake();
    final cubit = MailboxV2Cubit(
      repository: repo,
      clock: () => fixtureTime,
      sampleLocation: (_) async => null,
    );
    await cubit.load();
    final pending = Completer<MailboxReceipt>();
    repo.onSubmit = () => pending.future;
    final report = MailboxReport(kind: 'reclamo', type: 'desvio');
    final first = cubit.submit(report);
    await cubit.submit(report);
    pending.completeError(const TrufiBolException(TrufiBolErrorKind.timeout));
    await first;
    expect(cubit.state.uncertain, true);
    await cubit.submit(report);
    expect(repo.reports.length, 1);
    await cubit.close();
  });
  test('413 leaves the mailbox form ready for a manual correction', () async {
    final repo = MailboxFake();
    final cubit = MailboxV2Cubit(
      repository: repo,
      clock: () => fixtureTime,
      sampleLocation: (_) async => null,
    );
    await cubit.load();
    repo.onSubmit = () async => throw const TrufiBolException(
      TrufiBolErrorKind.invalidRequest,
      statusCode: 413,
    );
    final report = MailboxReport(kind: 'reclamo', type: 'desvio');
    await cubit.submit(report);
    expect(cubit.state.error?.statusCode, 413);
    expect(cubit.state.uncertain, false);
    expect(cubit.state.types, isNotNull);
    expect(repo.reports, hasLength(1));
    repo.onSubmit = null;
    await cubit.submit(report);
    expect(repo.reports, hasLength(2));
    expect(cubit.state.receipt, isNotNull);
    await cubit.close();
  });
  test('GPS failure keeps capture open for a later valid sample', () {
    fakeAsync((async) {
      final cubit = MailboxV2Cubit(
        repository: MailboxFake(),
        clock: () => fixtureTime.add(async.elapsed),
        sampleLocation: (_) async {
          if (async.elapsed == Duration.zero) throw StateError('no fix');
          return MailboxTracePoint(fixtureTime.add(async.elapsed), -17, -66);
        },
      );
      cubit.load();
      async.flushMicrotasks();
      cubit.startTrace();
      async.flushMicrotasks();
      expect(cubit.state.recording, true);
      expect(cubit.trace, isEmpty);
      async.elapse(const Duration(seconds: 20));
      async.flushMicrotasks();
      expect(cubit.trace.length, 1);
      cubit.close();
      async.flushMicrotasks();
    });
  });
  test(
    'renewed trace points obey session, spacing and capture window',
    () async {
      var now = fixtureTime;
      final cubit = MailboxV2Cubit(
        repository: MailboxFake(),
        clock: () => now,
        sampleLocation: (_) async => MailboxTracePoint(now, -17.1, -66),
      );
      await cubit.load();
      await cubit.startTrace();
      expect(cubit.trace.length, 1);

      now = now.add(const Duration(seconds: 31));
      expect(
        cubit.tryAppendTracePoint(
          MailboxTracePoint(
            now.subtract(const Duration(seconds: 25)),
            -17.2,
            -66,
          ),
        ),
        false,
      );
      expect(
        cubit.tryAppendTracePoint(MailboxTracePoint(now, -17.3, -66)),
        true,
      );
      expect(cubit.trace.length, 2);

      now = fixtureTime.add(const Duration(minutes: 3));
      expect(
        cubit.tryAppendTracePoint(MailboxTracePoint(now, -17.4, -66)),
        false,
      );
      cubit.clearTrace();
      expect(
        cubit.tryAppendTracePoint(MailboxTracePoint(now, -17.5, -66)),
        false,
      );
      await cubit.close();
    },
  );
  testWidgets(
    'consented report uses a fresh fix when tracking has an old one',
    (tester) async {
      final repo = MailboxFake();
      final location = TrackingMailboxLocation(() => fixtureTime);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MailboxV2Panel(
              repository: repo,
              routes: repo,
              locationService: location,
              clock: () => fixtureTime,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sí'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Categoría'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reclamo').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tipo de reclamo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desvío').last);
      await tester.pumpAndSettle();
      final consent = find.text(
        'Compartir mi ubicación para identificar el vehículo',
      );
      await tester.scrollUntilVisible(
        consent,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(consent);
      await tester.pumpAndSettle();
      await tester.tap(consent);
      await tester.pump();
      expect(location.freshRequests, 1);
      await tester.scrollUntilVisible(
        find.text('Enviar reporte'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Enviar reporte'));
      await tester.pumpAndSettle();
      final report = repo.reports.single;
      expect(report.trace.length, 1);
      expect(report.lat, -17.1);
      expect(report.lon, -66.1);
      await tester.pumpWidget(const SizedBox());
      location.dispose();
    },
  );
  testWidgets('no valid fix requires explicit GPS-free confirmation', (
    tester,
  ) async {
    final repo = MailboxFake();
    final location = DeniedMailboxLocation();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailboxV2Panel(
            repository: repo,
            routes: repo,
            locationService: location,
            clock: () => fixtureTime,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sí'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categoría'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reclamo').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tipo de reclamo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desvío').last);
    await tester.pumpAndSettle();
    final consent = find.text(
      'Compartir mi ubicación para identificar el vehículo',
    );
    await tester.scrollUntilVisible(
      consent,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(consent);
    await tester.pumpAndSettle();
    await tester.tap(consent);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Enviar reporte'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Enviar reporte'));
    await tester.pumpAndSettle();
    expect(repo.reports, isEmpty);
    await tester.tap(find.text('Esperar ubicación'));
    await tester.pumpAndSettle();
    expect(repo.reports, isEmpty);
    await tester.tap(find.text('Enviar reporte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar sin GPS'));
    await tester.pumpAndSettle();
    expect(repo.reports.single.trace, isEmpty);
    expect(repo.reports.single.lat, isNull);
    expect(repo.reports.single.lon, isNull);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });
  testWidgets('renewed vehicle position joins the consented trace', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(tester, repo, location, () => now, riding: true);
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    expect(location.requests, 1);
    now = now.add(const Duration(seconds: 31));
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    expect(location.requests, 2);
    expect(repo.reports.single.lat, -17.2);
    expect(repo.reports.single.lon, -66);
    expect(repo.reports.single.trace.map((point) => point.lat), [-17.1, -17.2]);
    expect(repo.reports.single.trace.last.ts, now);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('renewal after capture window sends location without trace', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(tester, repo, location, () => now, riding: true);
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    now = now.add(const Duration(minutes: 3, seconds: 1));
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    expect(location.requests, 2);
    expect(repo.reports.single.lat, -17.2);
    expect(repo.reports.single.trace, isEmpty);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('expired incident point is not silently replaced', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(
      tester,
      repo,
      location,
      () => now,
      riding: false,
    );
    await tapMailboxButton(
      tester,
      'Usar ubicación actual del incidente (opcional)',
    );
    expect(location.requests, 1);
    now = now.add(const Duration(seconds: 31));
    await tapMailboxButton(tester, 'Enviar reporte');
    expect(location.requests, 1);
    expect(repo.reports, isEmpty);
    expect(find.text('Esperar ubicación'), findsOneWidget);
    await tester.tap(find.text('Enviar sin GPS'));
    await tester.pumpAndSettle();
    expect(repo.reports.single.lat, isNull);
    expect(repo.reports.single.lon, isNull);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('a manually selected point works without trace consent', (
    tester,
  ) async {
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => fixtureTime);
    await prepareMailboxReport(
      tester,
      repo,
      location,
      () => fixtureTime,
      riding: true,
    );
    await tapMailboxButton(
      tester,
      'Usar ubicación actual del incidente (opcional)',
    );
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    expect(repo.reports.single.lat, -17.1);
    expect(repo.reports.single.trace, isEmpty);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('expired trace and unavailable fix require GPS-free choice', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(tester, repo, location, () => now, riding: true);
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    now = now.add(const Duration(minutes: 4));
    location.nextFix = () async => null;
    await tapMailboxButton(tester, 'Enviar reporte');
    expect(location.requests, 2);
    expect(repo.reports, isEmpty);
    await tester.tap(find.text('Enviar sin GPS'));
    await tester.pumpAndSettle();
    expect(repo.reports.single.trace, isEmpty);
    expect(repo.reports.single.lat, isNull);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('revoking consent discards a pending location refresh', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(tester, repo, location, () => now, riding: true);
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    now = now.add(const Duration(seconds: 31));
    final pending = Completer<LocationResult?>();
    location.nextFix = () => pending.future;
    await tapMailboxButton(tester, 'Enviar reporte');
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    pending.complete(
      LocationResult(latitude: -17.3, longitude: -66, timestamp: now),
    );
    await tester.pumpAndSettle();
    expect(repo.reports, isEmpty);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });
  testWidgets('leaving the app discards a pending location refresh', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(tester, repo, location, () => now, riding: true);
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    now = now.add(const Duration(seconds: 31));
    final pending = Completer<LocationResult?>();
    location.nextFix = () => pending.future;
    await tapMailboxButton(tester, 'Enviar reporte');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    pending.complete(
      LocationResult(latitude: -17.3, longitude: -66, timestamp: now),
    );
    await tester.pumpAndSettle();
    expect(repo.reports, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });
  testWidgets('changing the riding draft discards a pending GPS renewal', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(tester, repo, location, () => now, riding: true);
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    now = now.add(const Duration(seconds: 31));
    final pending = Completer<LocationResult?>();
    location.nextFix = () => pending.future;
    await tapMailboxButton(tester, 'Enviar reporte');
    await tapMailboxButton(tester, 'No / antes');
    pending.complete(
      LocationResult(latitude: -17.3, longitude: -66, timestamp: now),
    );
    await tester.pumpAndSettle();
    expect(repo.reports, isEmpty);
    expect(find.text('Esperar ubicación'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('future GPS renewal requires an explicit GPS-free choice', (
    tester,
  ) async {
    var now = fixtureTime;
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => now);
    await prepareMailboxReport(tester, repo, location, () => now, riding: true);
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    now = now.add(const Duration(seconds: 31));
    location.nextFix = () async => LocationResult(
      latitude: -17.2,
      longitude: -66,
      timestamp: now.add(const Duration(seconds: 1)),
    );
    await tapMailboxButton(tester, 'Enviar reporte');
    expect(repo.reports, isEmpty);
    expect(find.text('Esperar ubicación'), findsOneWidget);
    await tester.tap(find.text('Enviar sin GPS'));
    await tester.pumpAndSettle();
    expect(repo.reports.single.trace, isEmpty);
    expect(repo.reports.single.lat, isNull);
    expect(repo.reports.single.lon, isNull);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('uncertain submission clears private fields and allows lookup', (
    tester,
  ) async {
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => fixtureTime);
    repo.onSubmit = () async =>
        throw const TrufiBolException(TrufiBolErrorKind.timeout);
    await prepareMailboxReport(
      tester,
      repo,
      location,
      () => fixtureTime,
      riding: false,
    );
    await tester.enterText(find.byType(TextFormField).last, '123ABC');
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    expect(repo.reports, hasLength(1));
    expect(repo.reports.single.plate, '123ABC');
    expect(find.text('Enviar reporte'), findsNothing);
    expect(find.text('Consultar estado'), findsOneWidget);
    expect(find.text('123ABC'), findsNothing);
    await tester.enterText(find.byType(TextFormField).last, 'TICKET123');
    await tapMailboxButton(tester, 'Consultar estado');
    await tester.pumpAndSettle();
    expect(find.text('Ticket TICKET123\nEstado: En revisión'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });
  testWidgets(
    'HomeScreen opens mailbox, sends report without location or contact, checks ticket',
    (tester) async {
      final repo = MailboxFake();
      final planner = RoutePlannerCubit(
        repository: MemoryHomeRepository(),
        requestService: ScriptedPlanService(),
      );
      await pumpHome(
        tester,
        planner,
        trufiBol: HomeScreenTrufiBolConfig(
          repository: repo,
          clock: () => fixtureTime,
        ),
      );
      expect(repo.typesCalls, 0);
      await tester.tap(find.byTooltip('Buzón del pasajero'));
      await tester.pumpAndSettle();
      expect(find.byType(MailboxV2Panel), findsOneWidget);
      expect(repo.typesCalls, 1);
      await tester.tap(find.text('No / antes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Categoría'));
      await tester.pumpAndSettle();
      expect(find.text('Calificación'), findsNothing);
      await tester.tap(find.text('Reclamo').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tipo de reclamo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desvío').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Enviar reporte'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Teléfono'), findsNothing);
      await tester.ensureVisible(find.text('Quiero que me contacten'));
      await tester.tap(find.text('Quiero que me contacten'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Teléfono'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Teléfono'), findsOneWidget);
      await tester.ensureVisible(find.text('Quiero que me contacten'));
      await tester.tap(find.text('Quiero que me contacten'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Enviar reporte'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Enviar reporte'));
      await tester.pumpAndSettle();
      expect(repo.reports.single.trace, isEmpty);
      expect(repo.reports.single.wantsReply, false);
      expect(find.text('Reporte recibido · TICKET123'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Consultar estado'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Consultar estado'));
      await tester.pumpAndSettle();
      expect(
        find.text('Ticket TICKET123\nEstado: En revisión'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Cerrar'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await planner.close();
    },
  );
  testWidgets(
    'emergency channels and denied GPS consent leave report available',
    (tester) async {
      final repo = MailboxFake();
      final location = DeniedMailboxLocation();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MailboxV2Panel(
              repository: repo,
              routes: repo,
              locationService: location,
              clock: () => fixtureTime,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(location.checks, 0);
      await tester.tap(find.text('Sí'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Categoría'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Emergencia').last);
      await tester.pumpAndSettle();
      expect(find.text('Policía 110 · Llamar'), findsOneWidget);
      expect(find.text('Bomberos 119 · Llamar'), findsOneWidget);
      final consent = find.text(
        'Compartir mi ubicación para identificar el vehículo',
      );
      await tester.scrollUntilVisible(
        consent,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(consent);
      await tester.pumpAndSettle();
      await tester.tap(consent);
      await tester.pumpAndSettle();
      expect(location.checks, 1);
      expect(location.requests, 1);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        false,
      );
      await tester.scrollUntilVisible(
        find.text('Enviar reporte'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Enviar reporte'),
            )
            .onPressed,
        isNotNull,
      );
      expect(repo.reports, isEmpty);
      await tester.pumpWidget(const SizedBox());
      location.dispose();
    },
  );

  testWidgets('historical lost item keeps optional fields empty without GPS', (
    tester,
  ) async {
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => fixtureTime);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailboxV2Panel(
            repository: repo,
            routes: repo,
            locationService: location,
            clock: () => fixtureTime,
            initialPlate: 'PREFILLED',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('No / antes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categoría'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Objeto perdido').last);
    await tester.pumpAndSettle();
    expect(
      find.text('¿A qué hora aproximadamente bajó del trufi?'),
      findsOneWidget,
    );
    expect(find.text('¿Dónde bajó?'), findsOneWidget);
    expect(
      find.text('Usar ubicación actual del incidente (opcional)'),
      findsNothing,
    );
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    final report = repo.reports.single;
    expect(report.kind, 'objeto_perdido');
    expect(report.trace, isEmpty);
    expect(report.ts, isNull);
    expect(report.lat, isNull);
    expect(report.lon, isNull);
    expect(report.plate, isNull);
    expect(location.requests, 0);
    expect(find.text('Reporte recibido · TICKET123'), findsOneWidget);
    expect(
      find.text(
        'La organización todavía no está registrada en TrufiBol; su mensaje queda en espera',
      ),
      findsOneWidget,
    );
    expect(find.text('Posibles matrículas: 123ABC'), findsOneWidget);
    expect(repo.reports, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('lost item while riding retains consented GPS trace', (
    tester,
  ) async {
    final repo = MailboxFake();
    final location = MutableMailboxLocation(() => fixtureTime);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailboxV2Panel(
            repository: repo,
            routes: repo,
            locationService: location,
            clock: () => fixtureTime,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sí'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categoría'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Objeto perdido').last);
    await tester.pumpAndSettle();
    await tapMailboxButton(
      tester,
      'Compartir mi ubicación para identificar el vehículo',
    );
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    expect(repo.reports.single.kind, 'objeto_perdido');
    expect(repo.reports.single.trace, hasLength(1));
    expect(repo.reports.single.lat, -17.1);
    expect(location.requests, 1);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('five probable candidates stay tentative on one receipt', (
    tester,
  ) async {
    final repo = MailboxFake();
    repo.onSubmit = () async => const MailboxReceipt(
      ticket: 'LOST123',
      kind: 'objeto_perdido',
      level: 'probable',
      candidates: ['A1', 'B2', 'C3', 'D4', 'E5'],
      delivered: false,
    );
    final location = DeniedMailboxLocation();
    await prepareMailboxReport(
      tester,
      repo,
      location,
      () => fixtureTime,
      riding: false,
    );
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    expect(find.text('Reporte recibido · LOST123'), findsOneWidget);
    expect(find.text('Identificación: Vehículos posibles'), findsOneWidget);
    expect(
      find.text('Posibles matrículas: A1, B2, C3, D4, E5'),
      findsOneWidget,
    );
    expect(repo.reports, hasLength(1));
    expect(find.text('Enviar reporte'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    location.dispose();
  });

  testWidgets('destination seeds editable historical point and OSM route', (
    tester,
  ) async {
    final repo = MailboxFake();
    final planner = RoutePlannerCubit(
      repository: MemoryHomeRepository()..to = homeTo,
      requestService: ScriptedPlanService(),
    );
    await planner.initialize();
    await pumpHome(
      tester,
      planner,
      trufiBol: HomeScreenTrufiBolConfig(
        repository: repo,
        clock: () => fixtureTime,
      ),
    );
    await tester.tap(find.byTooltip('Buzón del pasajero'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No / antes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categoría'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Objeto perdido').last);
    await tester.pumpAndSettle();
    await tapMailboxButton(tester, 'Elegir línea (opcional)');
    await tester.tap(find.textContaining('Centro hacia el norte'));
    await tester.pumpAndSettle();
    await tapMailboxButton(tester, 'Seleccionar punto de bajada en el mapa');
    await tester.pumpAndSettle();
    final picker = tester.widget<ChooseOnMapScreen>(
      find.byType(ChooseOnMapScreen),
    );
    expect(picker.configuration.initialLatitude, homeTo.latitude);
    expect(picker.configuration.initialLongitude, homeTo.longitude);
    Navigator.pop(
      tester.element(find.byType(ChooseOnMapScreen)),
      const MapLocationResult(latitude: -17.3935, longitude: -66.157),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Punto de bajada: -17.39350'), findsOneWidget);
    await tapMailboxButton(
      tester,
      '¿A qué hora aproximadamente bajó del trufi?',
    );
    await tester.tap(find.text('OK').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK').last);
    await tester.pumpAndSettle();
    await tapMailboxButton(tester, 'Enviar reporte');
    await tester.pumpAndSettle();
    final report = repo.reports.single;
    expect(report.osm, 10716534);
    expect(report.ts, isNotNull);
    expect(report.lat, -17.3935);
    expect(report.lon, -66.157);
    expect(report.trace, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await planner.close();
  });
}
