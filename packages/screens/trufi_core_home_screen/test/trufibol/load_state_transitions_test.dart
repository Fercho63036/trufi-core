import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/notices_v2_cubit.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';

void expectCopiedFields<T>(
  TrufiBolLoadState<T> actual,
  TrufiBolLoadState<T> previous, {
  bool? loading,
  bool? stale,
  bool? attempted,
}) {
  expect(actual, isNot(same(previous)));
  expect(actual.snapshot, same(previous.snapshot));
  expect(actual.error, same(previous.error));
  expect(actual.loading, loading ?? previous.loading);
  expect(actual.stale, stale ?? previous.stale);
  expect(actual.attempted, attempted ?? previous.attempted);
}

class CharacterizationV2Repository extends FakeTrufiBolRepository
    implements TrufiBolNoticesV2Repository {
  int noticesV2Calls = 0;
  Future<DataSnapshot<NoticesV2Response>>? nextResponse;

  @override
  Future<DataSnapshot<NoticesV2Response>> getNoticesV2({
    required double lat,
    required double lon,
    bool refresh = false,
  }) async {
    noticesV2Calls++;
    final pending = nextResponse;
    if (pending != null) return pending;
    return snapshot(
      NoticesV2Response.fromJson({
        'ok': true,
        'time': '2026-12-14T14:55:00Z',
        'municipio': {'id': 1, 'name': 'Cochabamba'},
        'avisos': [
          {
            'id': 1,
            'kind': 'mensaje',
            'kind_label': 'Mensaje',
            'title': 'Aviso',
            'place': null,
            'text': null,
            'from': '2026-12-14',
            'to': '2026-12-14',
            'active': true,
            'authority': 'Municipio',
            'lat': null,
            'lon': null,
            'distance_m': null,
          },
        ],
      }),
      ttl: const Duration(days: 2),
      error: TrufiBolException(
        TrufiBolErrorKind.rateLimited,
        retryAt: fixtureTime.add(const Duration(days: 2)),
      ),
    );
  }
}

void main() {
  test(
    'load, success, error and query reset preserve the emission sequence',
    () {
      fakeAsync((time) {
        final repo = FakeTrufiBolRepository();
        final cubit = NearbyDeparturesCubit(configFor(repo));
        cubit.setOrigin(0, 0);
        final emissions = <TrufiBolLoadState<DepartureResponse>>[];
        final subscription = cubit.stream.listen(emissions.add);

        cubit.setActive(true);
        time.flushMicrotasks();
        expect(emissions, hasLength(2));
        expect(emissions[0].snapshot, isNull);
        expect(emissions[0].error, isNull);
        expect(emissions[0].loading, isTrue);
        expect(emissions[0].stale, isFalse);
        expect(emissions[0].attempted, isTrue);
        expect(emissions[1].snapshot, isNotNull);
        expect(emissions[1].error, isNull);
        expect(emissions[1].loading, isFalse);
        expect(emissions[1].stale, isFalse);
        expect(emissions[1].attempted, isTrue);

        repo.onDeparture = (_) async =>
            throw const TrufiBolException(TrufiBolErrorKind.network);
        cubit.refresh();
        time.flushMicrotasks();
        expect(emissions, hasLength(4));
        expectCopiedFields(emissions[2], emissions[1], loading: true);
        expect(emissions[3].snapshot, same(emissions[1].snapshot));
        expect(emissions[3].error?.kind, TrufiBolErrorKind.network);
        expect(emissions[3].loading, isFalse);
        expect(emissions[3].stale, isFalse);
        expect(emissions[3].attempted, isTrue);

        cubit.clearOrigin();
        time.flushMicrotasks();
        expect(emissions, hasLength(5));
        expect(emissions[4].snapshot, isNull);
        expect(emissions[4].error, isNull);
        expect(emissions[4].loading, isFalse);
        expect(emissions[4].stale, isFalse);
        expect(emissions[4].attempted, isFalse);
        cubit.close();
        subscription.cancel();
      });
    },
  );

  test('expiry republishes stale fields before the next arrival request', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      final repo = FakeTrufiBolRepository()..now = now;
      repo.onDeparture = (_) => repo.calls.length == 1
          ? Future.value(snapshot(departure(), at: now()))
          : pending.future;
      final cubit = NearbyDeparturesCubit(configFor(repo, clock: now));
      cubit.setOrigin(0, 0);
      final emissions = <TrufiBolLoadState<DepartureResponse>>[];
      final subscription = cubit.stream.listen(emissions.add);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(emissions, hasLength(2));

      time.elapse(const Duration(seconds: 15));
      time.flushMicrotasks();
      expect(emissions, hasLength(4));
      expectCopiedFields(emissions[2], emissions[1], stale: true);
      expectCopiedFields(emissions[3], emissions[2], loading: true);
      expect(repo.calls, hasLength(2));
      cubit.close();
      subscription.cancel();
      pending.complete(snapshot(departure(), at: now()));
      time.flushMicrotasks();
    });
  });

  test('tracking republishes identical state fields when GPS changes', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final pending = Completer<DataSnapshot<DepartureResponse>>();
      final repo = FakeTrufiBolRepository()..now = now;
      repo.onDeparture = (_) => pending.future;
      repo.onGps = (_) => Future.value(gpsSnapshot(now(), [gps(now())]));
      final cubit = VehicleTrackingCubit(
        HomeScreenTrufiBolConfig(
          repository: repo,
          gpsTrackingEnabled: true,
          clock: now,
        ),
        selection(),
      );
      final emissions = <TrufiBolLoadState<DepartureResponse>>[];
      final subscription = cubit.stream.listen(emissions.add);
      cubit.setActive(true);
      time.elapse(Duration.zero);
      time.flushMicrotasks();
      expect(emissions, hasLength(2));
      expect(emissions[0].loading, isTrue);
      expectCopiedFields(emissions[1], emissions[0]);
      expect(cubit.gpsUnavailable, isFalse);

      cubit.setActive(false);
      time.flushMicrotasks();
      expect(emissions, hasLength(3));
      expectCopiedFields(emissions[2], emissions[1]);
      expect(cubit.active, isFalse);
      pending.complete(snapshot(departure(), at: now()));
      time.flushMicrotasks();
      expect(emissions, hasLength(3));
      cubit.close();
      subscription.cancel();
    });
  });

  test('pausing a pending V2 request clears only the loading flag', () {
    fakeAsync((time) {
      final pending = Completer<DataSnapshot<NoticesV2Response>>();
      final repo = CharacterizationV2Repository()
        ..nextResponse = pending.future;
      final cubit = TrufiBolNoticesV2Cubit(configFor(repo));
      cubit.setPoint(-17, -66);
      final emissions = <TrufiBolLoadState<NoticesV2Response>>[];
      final subscription = cubit.stream.listen(emissions.add);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(emissions, hasLength(1));
      expect(emissions.single.loading, isTrue);
      cubit.setActive(false);
      time.flushMicrotasks();
      expect(emissions, hasLength(2));
      expectCopiedFields(emissions[1], emissions[0], loading: false);
      cubit.close();
      subscription.cancel();
    });
  });

  test('V1 notice validity republishes all fields without a second read', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final repo = FakeTrufiBolRepository()..now = now;
      repo.onNotices = () async => snapshot(
        NoticesResponse(ok: true, time: now(), notices: [notice(future: true)]),
        at: now(),
        ttl: const Duration(days: 2),
        error: TrufiBolException(
          TrufiBolErrorKind.rateLimited,
          retryAt: fixtureTime.add(const Duration(days: 2)),
        ),
      );
      final cubit = TrufiBolNoticesCubit(
        configFor(
          repo,
          clock: now,
          notices: TrufiBolNoticesConfig(municipio: 1),
        ),
      );
      final emissions = <TrufiBolLoadState<NoticesResponse>>[];
      final subscription = cubit.stream.listen(emissions.add);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(emissions, hasLength(2));
      time.elapse(const Duration(days: 1));
      time.flushMicrotasks();
      expect(emissions, hasLength(3));
      expectCopiedFields(emissions[2], emissions[1]);
      expect(repo.noticeCalls, hasLength(1));
      cubit.close();
      subscription.cancel();
    });
  });

  test('V2 notice validity republishes all fields without a second read', () {
    fakeAsync((time) {
      DateTime now() => fixtureTime.add(time.elapsed);
      final repo = CharacterizationV2Repository();
      final cubit = TrufiBolNoticesV2Cubit(configFor(repo, clock: now));
      cubit.setPoint(-17, -66);
      final emissions = <TrufiBolLoadState<NoticesV2Response>>[];
      final subscription = cubit.stream.listen(emissions.add);
      cubit.setActive(true);
      time.flushMicrotasks();
      expect(emissions, hasLength(2));
      time.elapse(const Duration(days: 1));
      time.flushMicrotasks();
      expect(emissions, hasLength(3));
      expectCopiedFields(emissions[2], emissions[1]);
      expect(repo.noticesV2Calls, 1);
      cubit.close();
      subscription.cancel();
    });
  });
}
