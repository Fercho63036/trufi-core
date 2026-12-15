import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'fakes.dart';

void main() {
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
}
