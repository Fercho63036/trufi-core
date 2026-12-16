import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/notices_panel.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';

// Synthetic response, not a live API call. The plate also exists in the
// supplied sanitized evidence; no credential or vehicle coordinates are used.
String departureJson({String plate = '9120SIM', int eta = 0}) => jsonEncode({
  'ok': true,
  'time': '2026-12-14T10:55:00-04:00',
  'origin': {'lat': -17.391, 'lon': -66.154, 'radius_m': 0},
  'lines': [
    {
      'osm': 10692381,
      'line_id': 42,
      'line': '010',
      'line_type': 'MiniBus',
      'dest': 'Alto Valle Hermoso',
      'direction': 'return',
      'eta_min': eta,
      'time': '10:55',
      'next': [
        {'plate': plate, 'eta_min': eta, 'time': '10:55'},
      ],
    },
  ],
});

void main() {
  testWidgets(
    'notice responses distinguish empty, connection failure and stale data',
    (tester) async {
      var now = fixtureTime;
      var mode = 'failure';
      var calls = 0;
      final transport = MockClient((_) async {
        calls++;
        if (mode == 'failure') throw http.ClientException('offline');
        return http.Response(
          jsonEncode({
            'ok': true,
            'time': '2026-12-14T10:55:00-04:00',
            'notices': mode == 'empty'
                ? []
                : [
                    {
                      'id': 1,
                      'kind': 'obra',
                      'title': 'Obra de prueba',
                      'place': null,
                      'text': null,
                      'lat': null,
                      'lon': null,
                      'valid_from': '2026-12-14T08:00:00-04:00',
                      'valid_to': null,
                      'active': true,
                      'authority': 'Municipio',
                      'municipio_id': 1,
                      'municipio': 'Cochabamba',
                      'department_id': 3,
                      'department': 'Cochabamba',
                    },
                  ],
          }),
          200,
        );
      });
      final client = TrufiBolApiClient(
        config: TrufiBolConfig(
          authorizationProvider: () =>
              'tt_0123456789abcdef0123456789abcdef01234567',
          clock: () => now,
        ),
        httpClient: transport,
      );
      final repository = TrufiBolRepositoryImpl(client: client);
      final cubit = TrufiBolNoticesCubit(
        HomeScreenTrufiBolConfig(
          repository: repository,
          clock: () => now,
          notices: TrufiBolNoticesConfig(municipio: 1),
        ),
      );
      Future<void> render() => tester.pumpWidget(
        MaterialApp(
          localizationsDelegates:
              HomeScreenLocalizations.localizationsDelegates,
          supportedLocales: HomeScreenLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: TrufiBolNoticesPanel(
                state: cubit.state,
                onRefresh: () {},
                now: now,
              ),
            ),
          ),
        ),
      );

      cubit.setActive(true);
      await tester.pump();
      await render();
      expect(cubit.state.error!.kind, TrufiBolErrorKind.network);
      expect(cubit.state.snapshot, isNull);
      expect(
        find.textContaining('We could not update notices.'),
        findsOneWidget,
      );
      expect(find.text('No notices reported for these filters.'), findsNothing);

      mode = 'empty';
      now = now.add(const Duration(seconds: 61));
      await cubit.refresh();
      await render();
      expect(cubit.state.error, isNull);
      expect(cubit.state.snapshot!.data.notices, isEmpty);
      expect(
        find.text('No notices reported for these filters.'),
        findsOneWidget,
      );

      mode = 'data';
      now = now.add(const Duration(seconds: 61));
      await cubit.refresh();
      final fetchedAt = cubit.state.snapshot!.fetchedAt;
      expect(cubit.state.snapshot!.data.notices.single.title, 'Obra de prueba');

      mode = 'failure';
      now = now.add(const Duration(seconds: 61));
      await cubit.refresh();
      await render();
      expect(calls, 4);
      expect(cubit.state.error!.kind, TrufiBolErrorKind.network);
      expect(cubit.state.stale, isTrue);
      expect(cubit.state.snapshot!.fetchedAt, fetchedAt);
      expect(find.text('Obra de prueba'), findsOneWidget);
      expect(find.text('Last available information'), findsOneWidget);
      expect(
        find.textContaining('We could not update notices.'),
        findsOneWidget,
      );
      expect(find.text('No notices reported for these filters.'), findsNothing);
      await cubit.close();
      repository.dispose();
      client.dispose();
      transport.close();
    },
  );

  test('manual UI refresh and notices inherit real shared 15s/429 guards', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      var calls = 0;
      final transport = MockClient((request) async {
        calls++;
        if (calls == 2) {
          return http.Response('', 429, headers: {'retry-after': '90'});
        }
        return http.Response(departureJson(), 200);
      });
      final client = TrufiBolApiClient(
        config: TrufiBolConfig(
          authorizationProvider: () =>
              'tt_0123456789abcdef0123456789abcdef01234567',
          clock: now,
        ),
        httpClient: transport,
      );
      final repository = TrufiBolRepositoryImpl(client: client);
      final config = HomeScreenTrufiBolConfig(
        repository: repository,
        clock: now,
        notices: TrufiBolNoticesConfig(municipio: 1),
      );
      final nearby = NearbyDeparturesCubit(config)..setOrigin(0, 0);
      nearby.setActive(true);
      time.flushMicrotasks();
      expect(calls, 1);
      nearby.refresh();
      time.flushMicrotasks();
      expect(calls, 1);
      expect(nearby.state.error!.kind, TrufiBolErrorKind.rateLimited);
      expect(nearby.state.snapshot!.fetchedAt, fixtureTime);
      time.elapse(const Duration(seconds: 20));
      time.flushMicrotasks();
      expect(calls, 2);
      final notices = TrufiBolNoticesCubit(config)..setActive(true);
      time.flushMicrotasks();
      expect(notices.state.error!.kind, TrufiBolErrorKind.rateLimited);
      expect(calls, 2);
      time.elapse(const Duration(seconds: 89));
      nearby.refresh();
      time.flushMicrotasks();
      expect(calls, 2);
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(calls, 3);
      nearby.close();
      notices.close();
      repository.dispose();
      client.dispose();
      transport.close();
    });
  });

  test('401 network latch survives new UI sessions and remains host-owned', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      var calls = 0;
      final transport = MockClient((_) async {
        calls++;
        return http.Response('', 401);
      });
      final client = TrufiBolApiClient(
        config: TrufiBolConfig(
          authorizationProvider: () =>
              'tt_0123456789abcdef0123456789abcdef01234567',
          clock: now,
        ),
        httpClient: transport,
      );
      final repository = TrufiBolRepositoryImpl(client: client);
      final config = HomeScreenTrufiBolConfig(
        repository: repository,
        clock: now,
      );
      final first = NearbyDeparturesCubit(config)..setOrigin(0, 0);
      first.setActive(true);
      time.flushMicrotasks();
      expect(calls, 1);
      first.close();
      final second = NearbyDeparturesCubit(config)..setOrigin(0, 0);
      second.setActive(true);
      time.flushMicrotasks();
      expect(calls, 1);
      expect(second.state.authorizationRequired, isTrue);
      second.close();
      repository.resetAuthorization();
      time.elapse(const Duration(seconds: 15));
      final third = NearbyDeparturesCubit(config)..setOrigin(0, 0);
      third.setActive(true);
      time.flushMicrotasks();
      expect(calls, 2);
      third.close();
      repository.dispose();
      client.dispose();
      transport.close();
    });
  });

  test(
    'rapid UI sessions coalesce on the same repository and cannot overlap transport',
    () {
      fakeAsync((time) {
        var calls = 0;
        final pending = Completer<http.Response>();
        final transport = MockClient((_) {
          calls++;
          return pending.future;
        });
        final client = TrufiBolApiClient(
          config: TrufiBolConfig(
            authorizationProvider: () =>
                'tt_0123456789abcdef0123456789abcdef01234567',
          ),
          httpClient: transport,
        );
        final repository = TrufiBolRepositoryImpl(client: client);
        final config = HomeScreenTrufiBolConfig(repository: repository);
        final data = departure(
          lines: [
            departureLine(
              next: [
                arrival(),
                arrival(plate: 'OTHER2', eta: 6),
              ],
            ),
          ],
        );
        final source = snapshot(data);
        TrufiBolVehicleSelection pick(int index) => TrufiBolVehicleSelection(
          line: data.lines.single,
          vehicle: data.lines.single.next[index],
          source: source,
          useOriginReference: false,
        );
        final first = VehicleTrackingCubit(config, pick(0))..setActive(true);
        time.flushMicrotasks();
        expect(calls, 1);
        first.close();
        final second = VehicleTrackingCubit(config, pick(1))..setActive(true);
        time.flushMicrotasks();
        expect(calls, 1);
        pending.complete(
          http.Response(departureJson(plate: 'OTHER2', eta: 6), 200),
        );
        time.flushMicrotasks();
        expect(second.lastArrival.plate, 'OTHER2');
        expect(second.lastArrival.etaMin, 6);
        expect(calls, 1);
        second.close();
        repository.dispose();
        client.dispose();
        transport.close();
      });
    },
  );
}
