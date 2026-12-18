import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/mailbox_v2_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/mailbox_v2_panel.dart';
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
          const MailboxChoice('calificacion', 'Calificación'),
        ],
        complaintTypes: [const MailboxChoice('desvio', 'Desvío')],
      ),
      at: fixtureTime,
      ttl: const Duration(hours: 1),
    );
  }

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
          sampleLocation: () async {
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
      sampleLocation: () async => null,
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
        'Compartir mi traza GPS para identificar el vehículo',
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
}
