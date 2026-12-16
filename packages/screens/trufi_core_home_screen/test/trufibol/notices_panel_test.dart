import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/notices_panel.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_polling_cubit.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';

void main() {
  Future<void> showPanel(
    WidgetTester tester,
    TrufiBolLoadState<NoticesResponse> state,
    DateTime now,
  ) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
      supportedLocales: HomeScreenLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: TrufiBolNoticesPanel(state: state, onRefresh: () {}, now: now),
        ),
      ),
    ),
  );

  testWidgets('shows all known types and preserves unknown types', (
    tester,
  ) async {
    const kinds = [
      'bloqueo',
      'desvio',
      'feria',
      'obra',
      'evento',
      'otro',
      'nuevo',
    ];
    final response = NoticesResponse(
      ok: true,
      time: fixtureTime,
      notices: [for (final kind in kinds) notice(kind: kind)],
    );
    await showPanel(
      tester,
      TrufiBolLoadState(snapshot: snapshot(response)),
      fixtureTime,
    );
    for (final label in [
      'Road block',
      'Detour',
      'Street market',
      'Roadworks',
      'Event',
      'Other',
      'nuevo',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets(
    'uses provider active state and transitions at validity boundaries',
    (tester) async {
      final response = NoticesResponse(
        ok: true,
        time: fixtureTime,
        notices: [
          notice(active: false),
          notice(
            future: true,
            validTo: fixtureTime.add(const Duration(days: 2)),
          ),
        ],
      );
      final state = TrufiBolLoadState(snapshot: snapshot(response));
      await showPanel(tester, state, fixtureTime);
      expect(find.text('Upcoming'), findsNWidgets(2));
      await showPanel(tester, state, fixtureTime.add(const Duration(days: 1)));
      expect(find.text('Upcoming'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      await showPanel(tester, state, fixtureTime.add(const Duration(days: 2)));
      expect(find.text('Validity ended'), findsOneWidget);
    },
  );

  testWidgets('distinguishes loading, empty and stored data with error', (
    tester,
  ) async {
    await showPanel(
      tester,
      const TrufiBolLoadState(loading: true),
      fixtureTime,
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final empty = NoticesResponse(ok: true, time: fixtureTime, notices: []);
    await showPanel(
      tester,
      TrufiBolLoadState(snapshot: snapshot(empty)),
      fixtureTime,
    );
    expect(find.text('No notices reported for these filters.'), findsOneWidget);
    final data = NoticesResponse(
      ok: true,
      time: fixtureTime,
      notices: [notice()],
    );
    await showPanel(
      tester,
      TrufiBolLoadState(
        snapshot: snapshot(data),
        stale: true,
        error: const TrufiBolException(TrufiBolErrorKind.network),
      ),
      fixtureTime,
    );
    expect(find.text('Obra en la avenida'), findsOneWidget);
    expect(find.text('Last available information'), findsOneWidget);
    expect(find.textContaining('We could not update notices.'), findsOneWidget);
  });
}
