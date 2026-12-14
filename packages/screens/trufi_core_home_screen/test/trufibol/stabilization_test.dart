import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_departures_cubit.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_status.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';
import 'itinerary_integration_test.dart'
    show boarding, identityResolver, itinerary;

/// Real cache, coordinator and HTTP client, with synthetic credentials/data.
class StabilityRig {
  StabilityRig(this.now, {Future<http.Response> Function(int)? respond}) {
    transport = MockClient((request) async {
      requests++;
      active++;
      if (active > maxActive) maxActive = active;
      try {
        return await (respond?.call(requests) ?? Future.value(response()));
      } finally {
        active--;
      }
    });
    client = TrufiBolApiClient(
      config: TrufiBolConfig(
        authorizationProvider: () => 'tt_synthetic_test_only',
        clock: now,
      ),
      httpClient: transport,
    );
    repository = TrufiBolRepositoryImpl(client: client);
    config = HomeScreenTrufiBolConfig(
      repository: repository,
      geometryResolver: identityResolver(),
      clock: now,
    );
    departures = ItineraryDeparturesCubit(config)..setAvailable(true);
    departures.select(itinerary());
  }

  final DateTime Function() now;
  late final MockClient transport;
  late final TrufiBolApiClient client;
  late final TrufiBolRepositoryImpl repository;
  late final HomeScreenTrufiBolConfig config;
  late final ItineraryDeparturesCubit departures;
  int requests = 0;
  int active = 0;
  int maxActive = 0;

  static http.Response response({int eta = 7, bool missing = false}) =>
      http.Response(
        jsonEncode({
          'ok': true,
          'time': fixtureTime.toIso8601String(),
          'origin': {
            'lat': boarding.latitude,
            'lon': boarding.longitude,
            'radius_m': 0,
          },
          'lines': [
            {
              'osm': 101,
              'line_id': 42,
              'line': '010',
              'line_type': 'MiniBus',
              'dest': 'Test destination',
              'direction': 'return',
              'eta_min': eta,
              'time': '10:55',
              'next': [
                if (!missing)
                  {'plate': '9120SIM', 'eta_min': eta, 'time': '10:55'},
                {'plate': 'OTHER1', 'eta_min': 9, 'time': '10:57'},
              ],
            },
          ],
        }),
        200,
      );

  TrufiBolVehicleSelection pick([int index = 0]) {
    final snapshot = departures.state.snapshot!;
    final line = snapshot.data.lines.single;
    return TrufiBolVehicleSelection(
      line: line,
      vehicle: line.next[index],
      source: snapshot,
      useOriginReference: false,
      plannedBoardingPoint: boarding,
    );
  }

  VehicleTrackingCubit track([int index = 0]) =>
      VehicleTrackingCubit.fromItinerary(config, pick(index), departures)
        ..setActive(true);

  void dispose() {
    departures.close();
    repository.dispose();
    client.dispose();
    transport.close();
  }
}

void main() {
  test('diagnosis: forced autonomous handoff produces LOCAL rate limiting', () {
    fakeAsync((time) {
      final rig = StabilityRig(() => fixtureTime.add(time.elapsed));
      time.flushMicrotasks();
      final autonomous = VehicleTrackingCubit(rig.config, rig.pick())
        ..setActive(true);
      time.flushMicrotasks();
      expect(rig.requests, 1);
      expect(autonomous.state.error?.kind, TrufiBolErrorKind.rateLimited);
      expect(autonomous.state.error?.statusCode, isNull);
      expect(autonomous.lastSeenAt, fixtureTime);
      autonomous.close();
      rig.dispose();
    });
  });

  test('shared waiting changes plates without reads or resetting polling', () {
    fakeAsync((time) {
      final rig = StabilityRig(() => fixtureTime.add(time.elapsed));
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 5));
      final first = rig.track();
      time.flushMicrotasks();
      expect(first.state.error, isNull);
      expect(first.lastArrival.etaMin, 7);
      first.close();
      final second = rig.track(1);
      time.flushMicrotasks();
      expect(rig.requests, 1);
      time.elapse(const Duration(seconds: 10));
      expect(second.state.stale, isTrue);
      expect(second.lastSeenAt, fixtureTime);
      time.elapse(const Duration(seconds: 4));
      expect(rig.requests, 1);
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(rig.requests, 2);
      expect(second.lastSeenAt, fixtureTime.add(const Duration(seconds: 20)));
      expect(second.lastArrival.plate, 'OTHER1');
      expect(second.state.stale, isFalse);
      second.close();
      time.flushMicrotasks();
      expect(rig.departures.active, isTrue);
      time.elapse(const Duration(seconds: 20));
      time.flushMicrotasks();
      expect(rig.requests, 3);
      expect(rig.maxActive, 1);
      rig.dispose();
      time.flushMicrotasks();
      expect(time.pendingTimers, isEmpty);
    });
  });

  test(
    'pause/resume before deadline waits; after deadline reads only once',
    () {
      fakeAsync((time) {
        final rig = StabilityRig(() => fixtureTime.add(time.elapsed));
        time.flushMicrotasks();
        time.elapse(const Duration(seconds: 5));
        rig.departures.setAvailable(false);
        time.elapse(const Duration(seconds: 5));
        rig.departures.setAvailable(true);
        time.flushMicrotasks();
        expect(rig.requests, 1);
        time.elapse(const Duration(seconds: 10));
        time.flushMicrotasks();
        expect(rig.requests, 2);
        rig.departures.setAvailable(false);
        time.elapse(const Duration(minutes: 2));
        expect(rig.requests, 2);
        rig.departures.setAvailable(true);
        rig.departures.setAvailable(true);
        time.flushMicrotasks();
        expect(rig.requests, 3);
        rig.dispose();
      });
    },
  );

  for (final header in [
    '90',
    'Mon, 14 Dec 2026 14:56:50 GMT',
    null,
    'invalid',
  ]) {
    test(
      'HTTP 429 Retry-After $header survives observer changes and pause',
      () {
        fakeAsync((time) {
          final rig = StabilityRig(
            () => fixtureTime.add(time.elapsed),
            respond: (count) async => count == 2
                ? http.Response('', 429, headers: {'retry-after': ?header})
                : StabilityRig.response(eta: count == 1 ? 7 : 3),
          );
          time.flushMicrotasks();
          final first = rig.track();
          time.elapse(const Duration(seconds: 20));
          time.flushMicrotasks();
          expect(first.state.error?.statusCode, 429);
          expect(first.lastSeenAt, fixtureTime);
          first.close();
          final second = rig.track();
          second.refresh();
          rig.departures.setAvailable(false);
          time.elapse(const Duration(seconds: 1));
          rig.departures.setAvailable(true);
          time.flushMicrotasks();
          final deadline = rig.departures.state.error!.retryAt!;
          time.elapse(
            deadline.difference(rig.now()) - const Duration(seconds: 1),
          );
          second.refresh();
          time.flushMicrotasks();
          expect(rig.requests, 2);
          expect(second.lastArrival.etaMin, 7);
          time.elapse(const Duration(seconds: 1));
          time.flushMicrotasks();
          expect(rig.requests, 3);
          expect(second.state.error, isNull);
          expect(second.lastArrival.etaMin, 3);
          second.close();
          rig.dispose();
        });
      },
    );
  }

  test(
    'timeout retains estimate, late reply cannot renew it, then recovers',
    () {
      fakeAsync((time) {
        final pending = Completer<http.Response>();
        final rig = StabilityRig(
          () => fixtureTime.add(time.elapsed),
          respond: (count) => count == 2
              ? pending.future
              : Future.value(StabilityRig.response(eta: count == 1 ? 7 : 2)),
        );
        time.flushMicrotasks();
        final tracking = rig.track();
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        tracking.refresh();
        time.elapse(const Duration(seconds: 15));
        time.flushMicrotasks();
        expect(tracking.state.error?.kind, TrufiBolErrorKind.timeout);
        expect(tracking.lastArrival.etaMin, 7);
        expect(tracking.lastSeenAt, fixtureTime);
        expect(tracking.state.stale, isTrue);
        time.elapse(const Duration(seconds: 5));
        pending.complete(StabilityRig.response(eta: 99));
        time.flushMicrotasks();
        expect(tracking.lastArrival.etaMin, 7);
        expect(tracking.lastSeenAt, fixtureTime);
        time.elapse(const Duration(seconds: 14));
        expect(rig.requests, 2);
        time.elapse(const Duration(seconds: 1));
        time.flushMicrotasks();
        expect(rig.requests, 3);
        expect(rig.maxActive, 1);
        expect(tracking.state.error, isNull);
        expect(tracking.lastArrival.etaMin, 2);
        expect(
          tracking.lastSeenAt,
          fixtureTime.add(const Duration(seconds: 55)),
        );
        tracking.close();
        rig.dispose();
      });
    },
  );

  test(
    'connection loss backs off and recovers without overlapping or bursts',
    () {
      fakeAsync((time) {
        final rig = StabilityRig(
          () => fixtureTime.add(time.elapsed),
          respond: (count) async {
            if (count == 2 || count == 3) throw http.ClientException('offline');
            return StabilityRig.response(eta: count == 1 ? 7 : 1);
          },
        );
        time.flushMicrotasks();
        final tracking = rig.track();
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        expect(tracking.state.error?.kind, TrufiBolErrorKind.network);
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        expect(rig.requests, 3);
        expect(
          tracking.state.error?.retryAt,
          fixtureTime.add(const Duration(seconds: 70)),
        );
        tracking.refresh();
        time.elapse(const Duration(seconds: 29));
        time.flushMicrotasks();
        expect(rig.requests, 3);
        expect(tracking.lastSeenAt, fixtureTime);
        time.elapse(const Duration(seconds: 1));
        time.flushMicrotasks();
        expect(rig.requests, 4);
        expect(tracking.state.error, isNull);
        expect(tracking.lastArrival.etaMin, 1);
        expect(rig.maxActive, 1);
        tracking.close();
        rig.dispose();
      });
    },
  );

  test('timeout keeps serialization until the old transport settles', () {
    fakeAsync((time) {
      final pending = Completer<http.Response>();
      final rig = StabilityRig(
        () => fixtureTime.add(time.elapsed),
        respond: (count) => count == 2
            ? pending.future
            : Future.value(StabilityRig.response(eta: count == 1 ? 7 : 2)),
      );
      time.flushMicrotasks();
      final tracking = rig.track();
      time.elapse(const Duration(seconds: 55));
      time.flushMicrotasks();
      expect(tracking.state.loading, isTrue);
      expect(tracking.state.error?.kind, TrufiBolErrorKind.timeout);
      expect(rig.requests, 2);
      tracking.refresh();
      time.elapse(const Duration(seconds: 5));
      expect(rig.requests, 2);
      pending.complete(StabilityRig.response(eta: 99));
      time.flushMicrotasks();
      expect(rig.requests, 3);
      expect(rig.maxActive, 1);
      expect(tracking.lastArrival.etaMin, 2);
      expect(tracking.lastSeenAt, fixtureTime.add(const Duration(seconds: 60)));
      tracking.close();
      rig.dispose();
    });
  });

  test(
    'paused pending response is retained without starting hidden polling',
    () {
      fakeAsync((time) {
        final pending = Completer<http.Response>();
        final rig = StabilityRig(
          () => fixtureTime.add(time.elapsed),
          respond: (count) => count == 2
              ? pending.future
              : Future.value(StabilityRig.response()),
        );
        time.flushMicrotasks();
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        rig.departures.setAvailable(false);
        time.elapse(const Duration(seconds: 5));
        pending.complete(StabilityRig.response(eta: 4));
        time.flushMicrotasks();
        expect(rig.departures.state.loading, isFalse);
        expect(
          rig.departures.state.snapshot!.fetchedAt,
          fixtureTime.add(const Duration(seconds: 25)),
        );
        time.elapse(const Duration(seconds: 5));
        rig.departures.setAvailable(true);
        time.flushMicrotasks();
        expect(rig.requests, 2);
        time.elapse(const Duration(seconds: 15));
        time.flushMicrotasks();
        expect(rig.requests, 3);
        rig.dispose();
      });
    },
  );

  test('401 remains latched across waiting changes and lifecycle resume', () {
    fakeAsync((time) {
      final rig = StabilityRig(
        () => fixtureTime.add(time.elapsed),
        respond: (count) async =>
            count == 1 ? StabilityRig.response() : http.Response('', 401),
      );
      time.flushMicrotasks();
      final first = rig.track();
      time.elapse(const Duration(seconds: 20));
      time.flushMicrotasks();
      expect(first.state.authorizationRequired, isTrue);
      first.close();
      final second = rig.track();
      second.refresh();
      rig.departures.setAvailable(false);
      time.elapse(const Duration(minutes: 2));
      rig.departures.setAvailable(true);
      time.flushMicrotasks();
      expect(second.state.authorizationRequired, isTrue);
      expect(rig.requests, 2);
      second.close();
      rig.dispose();
    });
  });

  test(
    'missing plate keeps observation expiry until that same plate returns',
    () {
      fakeAsync((time) {
        final rig = StabilityRig(
          () => fixtureTime.add(time.elapsed),
          respond: (count) async => StabilityRig.response(
            eta: count == 1 ? 7 : 2,
            missing: count == 2,
          ),
        );
        time.flushMicrotasks();
        final tracking = rig.track();
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        expect(tracking.missing, isTrue);
        expect(tracking.lastArrival.plate, '9120SIM');
        expect(tracking.lastSeenAt, fixtureTime);
        expect(tracking.state.stale, isTrue);
        expect(rig.departures.state.stale, isFalse);
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        expect(tracking.missing, isFalse);
        expect(tracking.lastArrival.etaMin, 2);
        expect(tracking.state.stale, isFalse);
        tracking.close();
        rig.dispose();
      });
    },
  );

  test('cancel observation and abandon itinerary while HTTP is pending', () {
    fakeAsync((time) {
      final pending = Completer<http.Response>();
      final rig = StabilityRig(
        () => fixtureTime.add(time.elapsed),
        respond: (count) =>
            count == 2 ? pending.future : Future.value(StabilityRig.response()),
      );
      time.flushMicrotasks();
      final tracking = rig.track();
      time.elapse(const Duration(seconds: 20));
      time.flushMicrotasks();
      tracking.close();
      final before = tracking.state;
      rig.departures.select(null);
      pending.complete(StabilityRig.response(eta: 99));
      time.flushMicrotasks();
      time.elapse(const Duration(minutes: 2));
      expect(rig.requests, 2);
      expect(tracking.state, same(before));
      expect(rig.departures.state.snapshot, isNull);
      rig.dispose();
      time.flushMicrotasks();
      expect(time.pendingTimers, isEmpty);
    });
  });

  testWidgets(
    'only initial loading shows progress; stale ETA remains labelled',
    (tester) async {
      Future<void> show(TrufiBolLoadState<DepartureResponse> state) =>
          tester.pumpWidget(
            MaterialApp(
              localizationsDelegates:
                  HomeScreenLocalizations.localizationsDelegates,
              supportedLocales: HomeScreenLocalizations.supportedLocales,
              home: Scaffold(
                body: TrufiBolStatus(state: state, onRefresh: () {}),
              ),
            ),
          );
      await show(const TrufiBolLoadState(loading: true));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await show(
        TrufiBolLoadState(snapshot: snapshot(departure()), loading: true),
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Last available estimate'), findsNothing);
      await show(
        TrufiBolLoadState(
          snapshot: snapshot(departure()),
          loading: true,
          stale: true,
        ),
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Last available estimate'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
