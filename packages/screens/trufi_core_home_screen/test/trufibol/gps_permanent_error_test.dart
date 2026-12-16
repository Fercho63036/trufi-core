import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';

void main() {
  for (final status in [400, 401, 404, 405, 414]) {
    for (final stale in [false, true]) {
      test('GPS stops on $status (stale: $stale), resumes explicitly', () {
        fakeAsync((time) {
          DateTime now() => fixtureTime.add(time.elapsed);
          final kind = status == 401
              ? TrufiBolErrorKind.unauthorized
              : status == 404
              ? TrufiBolErrorKind.notFound
              : TrufiBolErrorKind.invalidRequest;
          final error = TrufiBolException(kind, statusCode: status);
          final repo = FakeTrufiBolRepository()..now = now;
          repo.onGps = (_) async {
            if (repo.gpsCalls > 1) return gpsSnapshot(now(), []);
            if (!stale) throw error;
            return snapshot(
              TrufiBolGpsSnapshot(generated: now(), vehicles: []),
              at: now(),
              error: error,
            );
          };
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
          time.elapse(const Duration(minutes: 2));
          expect(repo.gpsCalls, 1);
          cubit.setActive(false);
          cubit.setActive(true);
          time.elapse(Duration.zero);
          expect(repo.gpsCalls, 1);
          cubit.refreshTracking();
          time.elapse(Duration.zero);
          time.flushMicrotasks();
          expect(repo.gpsCalls, 2);
          cubit.close();
          time.flushMicrotasks();
        });
      });
    }
  }
}
