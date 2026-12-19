import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/notices_v2_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/notices_v2_panel.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'fakes.dart';

NoticesV2Response response(String name) => NoticesV2Response.fromJson({
  'ok': true,
  'time': '2026-12-18T12:00:00Z',
  'municipio': {'id': 1, 'name': name},
  'avisos': [
    {
      'id': 1,
      'kind': 'mensaje',
      'kind_label': 'Mensaje',
      'title': 'Aviso sin punto',
      'place': null,
      'text': null,
      'from': '2026-12-18',
      'to': '2026-12-18',
      'active': true,
      'authority': 'Municipio',
      'lat': null,
      'lon': null,
      'distance_m': null,
    },
  ],
});

class V2Repository extends FakeTrufiBolRepository
    implements TrufiBolNoticesV2Repository {
  final noticeV2Calls = <double>[];
  final pending = <Completer<DataSnapshot<NoticesV2Response>>>[];
  @override
  Future<DataSnapshot<NoticesV2Response>> getNoticesV2({
    required double lat,
    required double lon,
    bool refresh = false,
  }) {
    noticeV2Calls.add(lat);
    final result = Completer<DataSnapshot<NoticesV2Response>>();
    pending.add(result);
    return result.future;
  }
}

void main() {
  test(
    'changes of point and pause discard obsolete replies without overlap',
    () {
      fakeAsync((time) {
        final repo = V2Repository();
        final cubit = TrufiBolNoticesV2Cubit(
          configFor(repo, clock: () => fixtureTime.add(time.elapsed)),
        );
        cubit.setPoint(-17, -66);
        cubit.setActive(true);
        time.flushMicrotasks();
        cubit.setPoint(-18, -66);
        expect(repo.noticeV2Calls, [-17]);
        repo.pending.first.complete(snapshot(response('Anterior')));
        time.flushMicrotasks();
        expect(repo.noticeV2Calls, [-17]);
        expect(cubit.state.snapshot, isNull);
        time.elapse(const Duration(seconds: 59));
        expect(repo.noticeV2Calls, [-17]);
        time.elapse(const Duration(seconds: 1));
        expect(repo.noticeV2Calls, [-17, -18]);
        cubit.setActive(false);
        repo.pending.last.complete(snapshot(response('Suspendido')));
        time.flushMicrotasks();
        expect(cubit.state.snapshot, isNull);
        cubit.setActive(true);
        time.flushMicrotasks();
        expect(repo.noticeV2Calls, [-17, -18]);
        time.elapse(const Duration(seconds: 60));
        expect(repo.noticeV2Calls, [-17, -18, -18]);
        repo.pending.last.complete(snapshot(response('Actual')));
        time.flushMicrotasks();
        expect(cubit.state.snapshot!.data.municipio!.name, 'Actual');
        cubit.close();
        time.flushMicrotasks();
      });
    },
  );
  test('point changes preserve Retry-After and manual refresh interval', () {
    fakeAsync((time) {
      final repo = V2Repository();
      final cubit = TrufiBolNoticesV2Cubit(
        configFor(repo, clock: () => fixtureTime.add(time.elapsed)),
      );
      cubit.setPoint(-17, -66);
      cubit.setActive(true);
      cubit.setPoint(-18, -66);
      repo.pending.first.completeError(
        TrufiBolException(
          TrufiBolErrorKind.rateLimited,
          retryAt: fixtureTime.add(const Duration(seconds: 90)),
        ),
      );
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 60));
      cubit.refresh();
      cubit.setPoint(-19, -66);
      expect(repo.noticeV2Calls, [-17]);
      time.elapse(const Duration(seconds: 29));
      expect(repo.noticeV2Calls, [-17]);
      time.elapse(const Duration(seconds: 1));
      expect(repo.noticeV2Calls, [-17, -19]);
      repo.pending.last.complete(snapshot(response('Nuevo')));
      time.flushMicrotasks();
      expect(cubit.state.snapshot!.data.municipio!.name, 'Nuevo');
      cubit.refresh();
      expect(repo.noticeV2Calls, [-17, -19]);
      cubit.close();
      time.flushMicrotasks();
    });
  });
  testWidgets('shows a point-free notice and Bolivia inclusive end date', (
    tester,
  ) async {
    Future<void> show(DateTime now, {Locale locale = const Locale('en')}) =>
        tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates:
                HomeScreenLocalizations.localizationsDelegates,
            supportedLocales: HomeScreenLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: TrufiBolNoticesV2Panel(
                  state: TrufiBolLoadState(
                    snapshot: snapshot(response('Cochabamba')),
                  ),
                  onRefresh: null,
                  now: now,
                ),
              ),
            ),
          ),
        );
    await show(DateTime.utc(2026, 12, 19, 3, 59));
    expect(find.text('Aviso sin punto'), findsOneWidget);
    expect(find.text('Cochabamba'), findsOneWidget);
    expect(find.text('Message'), findsOneWidget);
    expect(find.text('Other'), findsNothing);
    expect(find.text('Active'), findsOneWidget);
    await show(DateTime.utc(2026, 12, 19, 4));
    expect(find.text('Validity ended'), findsOneWidget);
    await show(DateTime.utc(2026, 12, 19, 4), locale: const Locale('es'));
    await tester.pumpAndSettle();
    expect(find.text('Mensaje'), findsOneWidget);
    expect(find.text('Otro'), findsNothing);
    await show(DateTime.utc(2026, 12, 19, 4), locale: const Locale('de'));
    await tester.pumpAndSettle();
    expect(find.text('Nachricht'), findsOneWidget);
    expect(find.text('Sonstiges'), findsNothing);
  });
}
