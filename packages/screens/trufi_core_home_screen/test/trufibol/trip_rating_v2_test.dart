import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_home_screen/src/trufibol/pending_trip_rating.dart';
import 'package:trufi_core_home_screen/src/trufibol/trip_rating_panel.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'mailbox_v2_test.dart' show MailboxFake;
import 'fakes.dart';

class RatingFake extends MailboxFake {
  @override
  Future<DataSnapshot<MailboxTypes>> getMailboxTypes() async {
    typesCalls++;
    return DataSnapshot(
      fetchedAt: fixtureTime,
      expiresAt: fixtureTime.add(const Duration(hours: 1)),
      data: MailboxTypes(
        kinds: [const MailboxChoice('calificacion', 'Calificación')],
        complaintTypes: const [],
        ratingAspects: [const MailboxChoice('trato', 'Trato')],
      ),
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'pending context and uncertain state survive a new store instance',
    () async {
      final store = PendingTripRatingStore();
      await store.write(
        const PendingTripRating(osm: 42, plate: '123ABC', line: '111'),
      );
      final loaded = (await PendingTripRatingStore().read())!;
      expect(
        [loaded.osm, loaded.plate, loaded.line, loaded.uncertain],
        [42, '123ABC', '111', false],
      );
      await store.write(loaded.withUncertain(true));
      expect((await PendingTripRatingStore().read())!.uncertain, true);
      await store.clear();
      expect(await PendingTripRatingStore().read(), isNull);
    },
  );
  testWidgets(
    'rating uses selected context, protects duplicate POST and clears after receipt',
    (tester) async {
      final store = PendingTripRatingStore();
      const pending = PendingTripRating(osm: 42, plate: '123ABC', line: '111');
      await store.write(pending);
      final repo = RatingFake();
      final receipt = Completer<MailboxReceipt>();
      repo.onSubmit = () => receipt.future;
      PendingTripRating? current = pending;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TripRatingPanel(
              repository: repo,
              clock: () => fixtureTime,
              pending: pending,
              store: store,
              onChanged: (value) => current = value,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('4 estrellas').first);
      await tester.pump();
      await tester.tap(find.byTooltip('5 estrellas').last);
      await tester.pump();
      await tester.ensureVisible(find.text('Enviar calificación'));
      await tester.tap(find.text('Enviar calificación'));
      await tester.pump();
      expect((await store.read())!.uncertain, true);
      expect(repo.reports, hasLength(1));
      expect(repo.reports.single.kind, 'calificacion');
      expect(repo.reports.single.rating!.stars, 4);
      expect(repo.reports.single.rating!.aspects, {'trato': 5});
      expect(repo.reports.single.osm, 42);
      expect(repo.reports.single.plate, '123ABC');
      expect(repo.reports.single.trace, isEmpty);
      receipt.complete(
        const MailboxReceipt(
          ticket: 'TICKET123',
          kind: 'calificacion',
          level: 'placa',
          candidates: [],
          delivered: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(current, isNull);
      expect(await store.read(), isNull);
      expect(find.text('Calificación recibida · TICKET123'), findsOneWidget);
    },
  );
  testWidgets('uncertain submission remains blocked after restoring', (
    tester,
  ) async {
    final store = PendingTripRatingStore();
    const pending = PendingTripRating(
      osm: 42,
      plate: '123ABC',
      uncertain: true,
    );
    await store.write(pending);
    final repo = MailboxFake();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripRatingPanel(
            repository: repo,
            clock: () => fixtureTime,
            pending: (await store.read())!,
            store: store,
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Enviar calificación'), findsNothing);
    expect(repo.reports, isEmpty);
    expect(repo.typesCalls, 0);
  });
  testWidgets('409 shows duplicate rating and closes pending without receipt', (
    tester,
  ) async {
    final store = PendingTripRatingStore();
    const pending = PendingTripRating(osm: 42, plate: '123ABC');
    await store.write(pending);
    final repo = RatingFake();
    repo.onSubmit = () async => throw const TrufiBolException(
      TrufiBolErrorKind.invalidRequest,
      statusCode: 409,
    );
    PendingTripRating? current = pending;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripRatingPanel(
            repository: repo,
            clock: () => fixtureTime,
            pending: pending,
            store: store,
            onChanged: (value) => current = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('4 estrellas').first);
    await tester.pump();
    await tester.ensureVisible(find.text('Enviar calificación'));
    await tester.tap(find.text('Enviar calificación'));
    await tester.pumpAndSettle();
    expect(find.text('Ya calificó este vehículo hoy'), findsOneWidget);
    expect(find.text('Calificación recibida · TICKET123'), findsNothing);
    expect(find.text('Enviar calificación'), findsNothing);
    expect(repo.reports, hasLength(1));
    expect((await store.read())!.uncertain, false);
    await tester.tap(find.text('Cerrar pendiente'));
    await tester.pumpAndSettle();
    expect(current, isNull);
    expect(await store.read(), isNull);
  });
  testWidgets('413 keeps rating editable for a reduced manual submission', (
    tester,
  ) async {
    final store = PendingTripRatingStore();
    const pending = PendingTripRating(osm: 42, plate: '123ABC');
    await store.write(pending);
    final repo = RatingFake();
    repo.onSubmit = () async => throw const TrufiBolException(
      TrufiBolErrorKind.invalidRequest,
      statusCode: 413,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripRatingPanel(
            repository: repo,
            clock: () => fixtureTime,
            pending: pending,
            store: store,
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('4 estrellas').first);
    await tester.pump();
    await tester.ensureVisible(find.text('Enviar calificación'));
    await tester.tap(find.text('Enviar calificación'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('La solicitud es demasiado grande'),
      findsOneWidget,
    );
    expect(find.text('Enviar calificación'), findsOneWidget);
    expect(repo.reports, hasLength(1));
    expect((await store.read())!.uncertain, false);
  });
}
