import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';

void main() {
  test('notices polling pauses, resumes and stops on close without duplicates', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final repo = FakeTrufiBolRepository()..now = now;
      final cubit = TrufiBolNoticesCubit(
        configFor(repo, clock: now, notices: TrufiBolNoticesConfig(municipio: 1)),
      );
      cubit.setActive(true);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(repo.noticeCalls, hasLength(1));
      time.elapse(const Duration(seconds: 179));
      expect(repo.noticeCalls, hasLength(1));
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(repo.noticeCalls, hasLength(2));
      cubit.setActive(false);
      time.elapse(const Duration(seconds: 181));
      time.flushMicrotasks();
      expect(repo.noticeCalls, hasLength(2));
      cubit.setActive(true);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(repo.noticeCalls, hasLength(3));
      time.elapse(const Duration(seconds: 179));
      expect(repo.noticeCalls, hasLength(3));
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(repo.noticeCalls, hasLength(4));
      cubit.close();
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 181));
      time.flushMicrotasks();
      expect(repo.noticeCalls, hasLength(4));
    });
  });
  for (final status in [405, 414]) {
    test('permanent HTTP $status does not resume automatically', () {
      fakeAsync((time) {
        DateTime now() => fixtureTime.add(time.elapsed);
        final repo = FakeTrufiBolRepository()..now = now;
        repo.onDeparture = (_) async => throw TrufiBolException(
          TrufiBolErrorKind.invalidRequest,
          statusCode: status,
        );
        final cubit = NearbyDeparturesCubit(configFor(repo, clock: now));
        cubit.setOrigin(0, 0);
        cubit.setActive(true);
        time.flushMicrotasks();
        time.elapse(const Duration(minutes: 1));
        cubit.setActive(false);
        cubit.setActive(true);
        time.flushMicrotasks();
        expect(repo.calls, hasLength(1));
        cubit.refresh();
        time.flushMicrotasks();
        expect(repo.calls, hasLength(2));
        cubit.close();
      });
    });
  }
  test(
    'arrivals refresh at expiry and wait for a slow response without duplicates',
    () {
      fakeAsync((time) {
        DateTime now() => fixtureTime.add(time.elapsed);
        final pending = Completer<DataSnapshot<DepartureResponse>>();
        final repo = FakeTrufiBolRepository()..now = now;
        repo.onDeparture = (_) => repo.calls.length == 1
            ? Future.value(snapshot(departure(), at: now()))
            : pending.future;
        final cubit = NearbyDeparturesCubit(configFor(repo, clock: now));
        cubit.setOrigin(0, 0);
        cubit.setActive(true);
        time.flushMicrotasks();
        time.elapse(const Duration(seconds: 14));
        expect(repo.calls, hasLength(1));
        expect(cubit.state.stale, isFalse);
        time.elapse(const Duration(seconds: 1));
        time.flushMicrotasks();
        expect(repo.calls, hasLength(2));
        expect(cubit.state.loading, isTrue);
        expect(cubit.state.stale, isTrue);
        time.elapse(const Duration(seconds: 10));
        expect(repo.calls, hasLength(2));
        pending.complete(snapshot(departure(), at: now()));
        time.flushMicrotasks();
        expect(cubit.state.stale, isFalse);
        cubit.close();
      });
    },
  );
  test('validates UI settings and explicit notice filters', () {
    final repo = FakeTrufiBolRepository();
    expect(HomeScreenTrufiBolConfig(repository: repo, radius: 49).radius, 50);
    expect(
      HomeScreenTrufiBolConfig(repository: repo, radius: 1001).radius,
      1000,
    );
    expect(
      () => HomeScreenTrufiBolConfig(
        repository: repo,
        pollingInterval: const Duration(seconds: 14),
      ),
      throwsArgumentError,
    );
    expect(() => TrufiBolNoticesConfig(), throwsArgumentError);
    expect(() => TrufiBolNoticesConfig(lat: 0), throwsArgumentError);
    expect(() => TrufiBolNoticesConfig(municipio: 0), throwsArgumentError);
    expect(() => TrufiBolNoticesConfig(lat: 91, lon: 0), throwsArgumentError);
    expect(
      () => TrufiBolNoticesConfig(municipio: 1, radiusKm: 5),
      throwsArgumentError,
    );
    expect(
      () => TrufiBolNoticesConfig(lat: 0, lon: 0, radiusKm: 101),
      throwsArgumentError,
    );
    expect(TrufiBolNoticesConfig(municipio: 1).municipio, 1);
    final v2 = TrufiBolNoticesConfig.v2();
    expect(v2.municipio, isNull);
    expect(v2.department, isNull);
    expect(v2.lat, isNull);
    expect(v2.lon, isNull);
  });

  test(
    'nearby waits for explicit valid origin and keeps catalogue independent',
    () {
      fakeAsync((time) {
        final repo = FakeTrufiBolRepository();
        final cubit = NearbyDeparturesCubit(configFor(repo));
        cubit.setActive(true);
        time.flushMicrotasks();
        expect(repo.calls, isEmpty);
        expect(() => cubit.setOrigin(double.nan, 0), throwsArgumentError);
        expect(() => cubit.setOrigin(0, 181), throwsArgumentError);
        cubit.setOrigin(-17.39, -66.15);
        time.flushMicrotasks();
        expect(repo.calls.single.radius, 300);
        expect(repo.calls.single.refresh, isFalse);
        expect(repo.routesCalls, 0);
        expect(cubit.state.snapshot!.data.lines.single.line, '010');
        cubit.close();
      });
    },
  );

  test('one-shot polling starts at expiry; manual cannot overlap', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository();
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      repo.onDeparture = (_) => pending.future;
      final cubit = NearbyDeparturesCubit(configFor(repo));
      cubit.setOrigin(0, 0);
      cubit.setActive(true);
      time.flushMicrotasks();
      cubit.refresh();
      time.elapse(const Duration(minutes: 2));
      expect(repo.calls, hasLength(1));
      pending.complete(snapshot(departure()));
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 14));
      expect(repo.calls, hasLength(1));
      time.elapse(const Duration(seconds: 1));
      time.flushMicrotasks();
      expect(repo.calls, hasLength(2));
      expect(repo.maxActive, 1);
      cubit.close();
    });
  });

  test('pause/resume keeps pending attempt and waits 20s after completion', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository();
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      repo.onDeparture = (_) => pending.future;
      final cubit = NearbyDeparturesCubit(configFor(repo));
      cubit.setOrigin(0, 0);
      cubit.setActive(true);
      time.flushMicrotasks();
      cubit.setActive(false);
      cubit.setActive(true);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(repo.calls, hasLength(1));
      pending.complete(snapshot(departure()));
      time.flushMicrotasks();
      expect(repo.calls, hasLength(1));
      expect(repo.maxActive, 1);
      time.elapse(const Duration(seconds: 20));
      time.flushMicrotasks();
      expect(repo.calls, hasLength(2));
      cubit.setActive(false);
      time.elapse(const Duration(minutes: 2));
      expect(repo.calls, hasLength(2));
      cubit.close();
    });
  });

  test(
    'close discards future, cancels timers and never disposes injected repo',
    () {
      fakeAsync((time) {
        final repo = FakeTrufiBolRepository();
        final pending = Completer<DataSnapshot<DepartureResponse>>();
        repo.onDeparture = (_) => pending.future;
        final cubit = NearbyDeparturesCubit(configFor(repo));
        cubit.setOrigin(0, 0);
        cubit.setActive(true);
        time.flushMicrotasks();
        final before = cubit.state;
        cubit.close();
        pending.complete(snapshot(departure()));
        time.flushMicrotasks();
        time.elapse(const Duration(minutes: 5));
        expect(identical(cubit.state, before), isTrue);
        expect(repo.calls, hasLength(1));
        expect(repo.disposed, isFalse);
        expect(time.nonPeriodicTimerCount, 0);
      });
    },
  );

  test('changing query invalidates older data without overlapping', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository();
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      repo.onDeparture = (call) => call.lat == 0
          ? pending.future
          : Future.value(snapshot(departure(lines: [])));
      final cubit = NearbyDeparturesCubit(configFor(repo));
      cubit.setOrigin(0, 0);
      cubit.setActive(true);
      time.flushMicrotasks();
      cubit.setOrigin(1, 2);
      pending.complete(snapshot(departure()));
      time.flushMicrotasks();
      expect(cubit.state.snapshot!.data.lines, isEmpty);
      expect(repo.calls.last.lat, 1);
      expect(repo.maxActive, 1);
      cubit.close();
    });
  });

  test('snapshot becomes stale at TTL even before next poll', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final repo = FakeTrufiBolRepository()..now = now;
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      repo.onDeparture = (_) => repo.calls.length == 1
          ? Future.value(snapshot(departure(), at: now()))
          : pending.future;
      final cubit = NearbyDeparturesCubit(configFor(repo, clock: now));
      cubit.setOrigin(0, 0);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(cubit.state.stale, isFalse);
      time.elapse(const Duration(seconds: 15));
      time.flushMicrotasks();
      expect(cubit.state.stale, isTrue);
      expect(repo.calls, hasLength(2));
      cubit.close();
    });
  });

  test('fresh cached refreshError remains visible and preserves fetchedAt', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository()
        ..onDeparture = (_) async => snapshot(
          departure(),
          cache: true,
          error: const TrufiBolException(TrufiBolErrorKind.rateLimited),
        );
      final cubit = NearbyDeparturesCubit(configFor(repo));
      cubit.setOrigin(0, 0);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(cubit.state.error!.kind, TrufiBolErrorKind.rateLimited);
      expect(cubit.state.stale, isFalse);
      expect(cubit.state.snapshot!.fetchedAt, fixtureTime);
      cubit.close();
    });
  });

  for (final kind in [
    TrufiBolErrorKind.network,
    TrufiBolErrorKind.timeout,
    TrufiBolErrorKind.server,
    TrufiBolErrorKind.invalidResponse,
  ]) {
    test('$kind retains last successful snapshot on failure', () {
      fakeAsync((time) {
        final repo = FakeTrufiBolRepository();
        final cubit = NearbyDeparturesCubit(configFor(repo));
        cubit.setOrigin(0, 0);
        cubit.setActive(true);
        time.flushMicrotasks();
        repo.onDeparture = (_) async => throw TrufiBolException(kind);
        cubit.refresh();
        time.flushMicrotasks();
        expect(cubit.state.error!.kind, kind);
        expect(cubit.state.snapshot!.fetchedAt, fixtureTime);
        cubit.close();
      });
    });
  }

  test('401 stops polling/manual across pause/resume until a new session', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository()
        ..onDeparture = (_) async =>
            throw const TrufiBolException(TrufiBolErrorKind.unauthorized);
      final cubit = NearbyDeparturesCubit(configFor(repo));
      cubit.setOrigin(0, 0);
      cubit.setActive(true);
      time.flushMicrotasks();
      time.elapse(const Duration(minutes: 10));
      cubit.refresh();
      cubit.setActive(false);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(repo.calls, hasLength(1));
      expect(cubit.state.authorizationRequired, isTrue);
      cubit.close();
    });
  });

  for (final kind in [
    TrufiBolErrorKind.rateLimited,
    TrufiBolErrorKind.server,
  ]) {
    test('$kind retryAt delays both scheduled and manual refresh', () {
      fakeAsync((time) {
        DateTime now() => fixtureTime.add(time.elapsed);
        final repo = FakeTrufiBolRepository()
          ..onDeparture = (_) async => throw TrufiBolException(
            kind,
            retryAt: fixtureTime.add(const Duration(seconds: 90)),
          );
        final cubit = NearbyDeparturesCubit(configFor(repo, clock: now));
        cubit.setOrigin(0, 0);
        cubit.setActive(true);
        time.flushMicrotasks();
        time.elapse(const Duration(seconds: 30));
        cubit.refresh();
        time.flushMicrotasks();
        time.elapse(const Duration(seconds: 59));
        expect(repo.calls, hasLength(1));
        time.elapse(const Duration(seconds: 1));
        time.flushMicrotasks();
        expect(repo.calls, hasLength(2));
        cubit.close();
      });
    });
  }

  test('tracking always queries frozen stop, OSM and no radius', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository();
      final chosen = selection();
      final cubit = VehicleTrackingCubit(configFor(repo), chosen);
      cubit.setActive(true);
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 20));
      time.flushMicrotasks();
      for (final call in repo.calls) {
        expect(call.lat, chosen.line.stop!.lat);
        expect(call.lon, chosen.line.stop!.lon);
        expect(call.osm, chosen.line.osm);
        expect(call.radius, isNull);
        expect(call.refresh, isTrue);
      }
      cubit.close();
    });
  });

  test(
    'tracking finds same plate after reordering, ignores homonymous OSM',
    () {
      fakeAsync((time) {
        final repo = FakeTrufiBolRepository()
          ..onDeparture = (_) async => snapshot(
            departure(
              lines: [
                departureLine(osm: 9, next: [arrival(eta: 99)]),
                departureLine(
                  next: [
                    arrival(plate: 'OTHER1', eta: 1),
                    arrival(eta: 6),
                  ],
                ),
              ],
            ),
          );
        final cubit = VehicleTrackingCubit(configFor(repo), selection());
        cubit.setActive(true);
        time.flushMicrotasks();
        expect(cubit.lastArrival.plate, '9120SIM');
        expect(cubit.lastArrival.etaMin, 6);
        expect(cubit.missing, isFalse);
        cubit.close();
      });
    },
  );

  test(
    'missing selected plate retains original ETA/date, never switches bus',
    () {
      fakeAsync((time) {
        final repo = FakeTrufiBolRepository()
          ..onDeparture = (_) async => snapshot(
            departure(
              lines: [
                departureLine(next: [arrival(plate: 'OTHER1', eta: 5)]),
              ],
            ),
            at: fixtureTime.add(const Duration(seconds: 10)),
          );
        final cubit = VehicleTrackingCubit(configFor(repo), selection());
        cubit.setActive(true);
        time.flushMicrotasks();
        expect(cubit.missing, isTrue);
        expect(cubit.lastArrival.plate, '9120SIM');
        expect(cubit.lastArrival.etaMin, 0);
        expect(cubit.lastSeenAt, fixtureTime);
        cubit.close();
      });
    },
  );

  test('stale fallback never renews selected vehicle observation', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository()
        ..onDeparture = (_) async => snapshot(
          departure(
            lines: [
              departureLine(next: [arrival(eta: 10)]),
            ],
          ),
          at: fixtureTime.add(const Duration(seconds: 10)),
          error: const TrufiBolException(TrufiBolErrorKind.network),
          cache: true,
        );
      final cubit = VehicleTrackingCubit(configFor(repo), selection());
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(cubit.lastArrival.etaMin, 0);
      expect(cubit.lastSeenAt, fixtureTime);
      cubit.close();
    });
  });

  test('absent boarding point requires explicit reference selection', () {
    final data = departure(lines: [departureLine(stop: false)]);
    expect(
      () => TrufiBolVehicleSelection(
        line: data.lines.single,
        vehicle: data.lines.single.next.single,
        source: snapshot(data),
        useOriginReference: false,
      ),
      throwsArgumentError,
    );
    final chosen = selection(stop: false);
    expect(chosen.lat, chosen.source.data.origin.lat);
    expect(chosen.lon, chosen.source.data.origin.lon);
  });

  test(
    'notices disabled never call repository; enabled uses independent 3min flow',
    () {
      fakeAsync((time) {
        final repo = FakeTrufiBolRepository();
        final disabled = TrufiBolNoticesCubit(configFor(repo));
        disabled.setActive(true);
        time.elapse(const Duration(minutes: 10));
        expect(repo.noticeCalls, isEmpty);
        disabled.close();
        final v2Only = TrufiBolNoticesCubit(
          configFor(repo, notices: TrufiBolNoticesConfig.v2()),
        );
        expect(v2Only.ready, isFalse);
        v2Only.setActive(true);
        time.elapse(const Duration(minutes: 3));
        expect(repo.noticeCalls, isEmpty);
        expect(() => v2Only.read(refresh: false), throwsStateError);
        v2Only.close();
        final enabled = TrufiBolNoticesCubit(
          configFor(repo, notices: TrufiBolNoticesConfig(municipio: 1)),
        );
        enabled.setActive(true);
        time.flushMicrotasks();
        expect(repo.noticeCalls.single['municipio'], 1);
        expect(enabled.state.snapshot!.data.notices, hasLength(2));
        time.elapse(const Duration(seconds: 179));
        expect(repo.noticeCalls, hasLength(1));
        time.elapse(const Duration(seconds: 1));
        time.flushMicrotasks();
        expect(repo.noticeCalls, hasLength(2));
        expect(repo.calls, isEmpty);
        enabled.close();
      });
    },
  );

  test('notices failure cannot clear arrivals', () {
    fakeAsync((time) {
      final repo = FakeTrufiBolRepository()
        ..onNotices = () async =>
            throw const TrufiBolException(TrufiBolErrorKind.network);
      final config = configFor(
        repo,
        notices: TrufiBolNoticesConfig(lat: -17.39, lon: -66.15, radiusKm: 5),
      );
      final nearby = NearbyDeparturesCubit(config)..setOrigin(0, 0);
      final notices = TrufiBolNoticesCubit(config);
      nearby.setActive(true);
      notices.setActive(true);
      time.flushMicrotasks();
      expect(nearby.state.snapshot, isNotNull);
      expect(nearby.state.error, isNull);
      expect(notices.state.error, isNotNull);
      expect(repo.noticeCalls.single['radiusKm'], 5);
      nearby.close();
      notices.close();
    });
  });
}
