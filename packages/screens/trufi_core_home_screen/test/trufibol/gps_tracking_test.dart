import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';

void main() {
  test('stopped tracking discards old GPS and arrival responses on resume', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final oldGps = Completer<DataSnapshot<TrufiBolGpsSnapshot>>();
      final oldArrival = Completer<DataSnapshot<DepartureResponse>>();
      final repo = FakeTrufiBolRepository()..now = now;
      repo.onGps = (_) => repo.gpsCalls == 1
          ? oldGps.future
          : Future.value(gpsSnapshot(now(), [gps(now(), lat: -17.36)]));
      repo.onDeparture = (_) => repo.calls.length == 1
          ? oldArrival.future
          : Future.value(snapshot(departure(), at: now()));
      final cubit = VehicleTrackingCubit(
        HomeScreenTrufiBolConfig(
          repository: repo,
          gpsTrackingEnabled: true,
          clock: now,
        ),
        selection(),
      );
      cubit.setActive(true);
      time.elapse(Duration.zero);
      time.flushMicrotasks();
      cubit.setActive(false);
      oldArrival.complete(snapshot(departure(), at: now()));
      time.flushMicrotasks();
      expect(cubit.state.snapshot, isNull);
      time.elapse(const Duration(minutes: 1));
      expect(repo.gpsCalls, 1);
      expect(repo.calls, hasLength(1));
      cubit.setActive(true);
      time.elapse(Duration.zero);
      time.flushMicrotasks();
      oldGps.complete(gpsSnapshot(now(), [gps(now(), lat: -17.5)]));
      time.flushMicrotasks();
      expect(cubit.gpsPosition, isNull);
      time.elapse(Duration.zero);
      time.flushMicrotasks();
      expect(repo.gpsCalls, 2);
      expect(cubit.gpsPosition?.lat, -17.36);
      cubit.close();
      time.flushMicrotasks();
    });
  });

  test(
    'GPS correlates route, plate and direction independently of ETA',
    () async {
      final repo = FakeTrufiBolRepository();
      var now = fixtureTime;
      repo.onGps = (osm) async => snapshot(
        TrufiBolGpsSnapshot(
          generated: now,
          vehicles: [
            TrufiBolVehiclePosition(
              plate: '9120SIM',
              osmRouteId: osm,
              directionId: 0,
              lat: -17.1,
              lon: -66.1,
              timestamp: now,
              ageSeconds: 0,
            ),
            TrufiBolVehiclePosition(
              plate: '9120SIM',
              osmRouteId: osm,
              directionId: 1,
              lat: -17.2,
              lon: -66.2,
              timestamp: now,
              ageSeconds: 0,
            ),
          ],
        ),
        at: now,
      );
      final config = HomeScreenTrufiBolConfig(
        repository: repo,
        gpsTrackingEnabled: true,
        clock: () => now,
      );
      final cubit = VehicleTrackingCubit(config, selection());
      cubit.setActive(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(cubit.gpsPosition?.lat, -17.2);
      expect(cubit.lastArrival.plate, '9120SIM');
      expect(repo.gpsCalls, 1);
      now = now.add(const Duration(seconds: 91));
      expect(cubit.gpsUnavailable, true);
      await cubit.close();
    },
  );

  test(
    'GPS expires during a pending request without changing plate or ETA',
    () {
      fakeAsync((time) {
        DateTime now() => fixtureTime.add(time.elapsed);
        final pending = Completer<DataSnapshot<TrufiBolGpsSnapshot>>();
        final repo = FakeTrufiBolRepository();
        repo.onGps = (_) => repo.gpsCalls == 1
            ? Future.value(gpsSnapshot(now(), [gps(fixtureTime)]))
            : pending.future;
        final config = HomeScreenTrufiBolConfig(
          repository: repo,
          gpsTrackingEnabled: true,
          clock: now,
        );
        final cubit = VehicleTrackingCubit(config, selection());
        final emissions = <bool>[];
        final subscription = cubit.stream.listen(
          (_) => emissions.add(cubit.gpsUnavailable),
        );
        cubit.setActive(true);
        time.elapse(Duration.zero);
        time.flushMicrotasks();
        expect(cubit.gpsUnavailable, isFalse);
        expect(emissions, contains(false));
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        expect(repo.gpsCalls, 2);
        time.elapse(const Duration(seconds: 70));
        expect(cubit.gpsUnavailable, isFalse);
        time.elapse(const Duration(milliseconds: 1));
        expect(cubit.gpsUnavailable, isTrue);
        expect(emissions.last, isTrue);
        expect(cubit.selection.vehicle.plate, '9120SIM');
        expect(cubit.lastArrival.etaMin, selection().vehicle.etaMin);
        expect(repo.gpsCalls, 2);
        time.elapse(const Duration(seconds: 10));
        cubit.close();
        subscription.cancel();
        pending.complete(gpsSnapshot(now(), [gps(now(), lat: -17.36)]));
        time.flushMicrotasks();
        expect(time.pendingTimers, isEmpty);
      });
    },
  );

  test('empty, repeated, older and failed reads do not refresh GPS age', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final repo = FakeTrufiBolRepository();
      repo.onGps = (_) => switch (repo.gpsCalls) {
        1 => Future.value(gpsSnapshot(now(), [gps(fixtureTime)])),
        2 => Future.value(gpsSnapshot(now(), [gps(fixtureTime)])),
        3 => Future.value(
          gpsSnapshot(now(), [
            gps(fixtureTime.subtract(const Duration(seconds: 1))),
          ]),
        ),
        4 => Future.value(gpsSnapshot(now(), [])),
        5 => Future.error(const TrufiBolException(TrufiBolErrorKind.network)),
        6 => Future.value(gpsSnapshot(now(), [gps(fixtureTime)])),
        _ => Future.value(gpsSnapshot(now(), [gps(now(), lat: -17.36)])),
      };
      final cubit = VehicleTrackingCubit(
        HomeScreenTrufiBolConfig(
          repository: repo,
          gpsTrackingEnabled: true,
          clock: now,
        ),
        selection(),
      )..setActive(true);
      time.elapse(Duration.zero);
      time.flushMicrotasks();
      final original = cubit.gpsPosition;
      for (var i = 0; i < 4; i++) {
        time.elapse(const Duration(seconds: 20));
        time.flushMicrotasks();
        expect(cubit.gpsPosition, same(original));
        expect(cubit.gpsUnavailable, isFalse);
      }
      time.elapse(const Duration(seconds: 10, milliseconds: 1));
      expect(cubit.gpsUnavailable, isTrue);
      time.elapse(const Duration(seconds: 9, milliseconds: 999));
      time.flushMicrotasks();
      expect(cubit.gpsPosition, same(original));
      expect(cubit.gpsUnavailable, isTrue);
      time.elapse(const Duration(seconds: 20));
      time.flushMicrotasks();
      expect(cubit.gpsPosition?.lat, -17.36);
      expect(cubit.gpsUnavailable, isFalse);
      cubit.close();
      time.flushMicrotasks();
      expect(time.pendingTimers, isEmpty);
    });
  });
}
