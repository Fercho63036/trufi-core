import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_planner/trufi_core_planner.dart';
import 'package:trufi_core_routing/src/providers/trufi_planner/planner_index_loader.dart';
import 'package:trufi_core_routing/src/providers/trufi_planner/planner_route_worker.dart';

import 'planner_route_test_support.dart';

const from = LatLng(15.29408, 44.26392);
const to = LatLng(15.33736, 44.19833);

LocalRouteQuery query({int maxTransfers = 1}) => LocalRouteQuery(
  origin: from,
  destination: to,
  maxWalkDistance: 1500,
  maxResults: 5,
  maxStopCandidates: 150,
  maxTransfers: maxTransfers,
  directsHideTransfers: true,
);

PlannerRouteWorker workerFor(Uint8List bytes) => PlannerRouteWorker(
  createLoadRequest: () async => PlannerGtfsLoadRequest(
    bytes: bytes,
    transferRadiusMeters: 100,
    sameNameRouteLimit: 3,
    snapshotPath: null,
  ),
  fallbackVehicleSpeedKmh: 20,
);

void main() {
  final bytes = File(
    '../trufi_core_planner/test/fixtures/sanaa_issue2_mini.gtfs.zip',
  ).readAsBytesSync();

  test(
    'worker is initialized once, returns complete direct and transfer paths',
    () async {
      final worker = workerFor(bytes);
      addTearDown(worker.close);
      final loaded = await worker.start();
      expect(worker.isRunning, isTrue);
      expect(worker.workerStarts, 1);
      expect(identical((await worker.start()).bundle, loaded.bundle), isTrue);
      final local = LocalPlannerClient()
        ..loadFromParsed(
          data: loaded.bundle.data,
          spatialIndex: loaded.bundle.spatialIndex,
          routeIndex: loaded.bundle.routeIndex,
        );
      for (final (a, b) in [(from, to), (to, from)]) {
        final expected = await local.findRoutes(
          origin: a,
          destination: b,
          maxWalkDistance: 1500,
        );
        local.setRouteExecutor(worker);
        final actual = await local.findRoutes(
          origin: a,
          destination: b,
          maxWalkDistance: 1500,
        );
        local.setRouteExecutor(null);
        expect(
          actual.map(pathFields).toList(),
          expected.map(pathFields).toList(),
        );
      }
      expect(worker.workerStarts, 1);
      expect(worker.pendingCount, 0);
    },
  );

  test('overlapping requests keep their own IDs and results', () async {
    final worker = workerFor(bytes);
    addTearDown(worker.close);
    await worker.start();
    final a = worker.findRoutes(query());
    final b = worker.findRoutes(
      LocalRouteQuery(
        origin: to,
        destination: from,
        maxWalkDistance: 1500,
        maxResults: 5,
        maxStopCandidates: 150,
        maxTransfers: 1,
        directsHideTransfers: true,
      ),
    );
    final results = await Future.wait([a, b]);
    expect(results[0], isNotEmpty);
    expect(results[1], isNotEmpty);
    expect(
      results[0].first.originStop.id,
      isNot(results[1].first.originStop.id),
    );
    expect(worker.pendingCount, 0);
    expect(worker.workerStarts, 1);
  });

  test(
    'query error does not terminate worker; no-result query succeeds',
    () async {
      final worker = workerFor(bytes);
      addTearDown(worker.close);
      await worker.start();
      await expectLater(
        worker.findRoutes(query(maxTransfers: -1)),
        throwsStateError,
      );
      final none = await worker.findRoutes(
        LocalRouteQuery(
          origin: const LatLng(0, 0),
          destination: const LatLng(1, 1),
          maxWalkDistance: 500,
          maxResults: 5,
          maxStopCandidates: 150,
          maxTransfers: 1,
          directsHideTransfers: true,
        ),
      );
      expect(none, isEmpty);
      expect(worker.workerStarts, 1);
      expect(worker.pendingCount, 0);
    },
  );

  test(
    'unexpected death fails pending work and next request restarts',
    () async {
      final worker = workerFor(bytes);
      addTearDown(worker.close);
      final initial = await worker.start();
      final pending = worker.findRoutes(query());
      worker.debugTerminateForTest();
      await expectLater(
        pending.timeout(const Duration(seconds: 5)),
        throwsStateError,
      );
      final paths = await worker
          .findRoutes(query())
          .timeout(const Duration(seconds: 5));
      expect(paths, isNotEmpty);
      expect(worker.workerStarts, 2);
      expect(identical((await worker.start()).bundle, initial.bundle), isTrue);
      expect(worker.pendingCount, 0);
    },
  );

  test(
    'close invalidates all pending requests and cannot be restarted',
    () async {
      final worker = workerFor(bytes);
      await worker.start();
      final first = worker.findRoutes(query());
      final second = worker.findRoutes(query());
      worker.close();
      await expectLater(
        first.timeout(const Duration(seconds: 5)),
        throwsStateError,
      );
      await expectLater(
        second.timeout(const Duration(seconds: 5)),
        throwsStateError,
      );
      await expectLater(worker.start(), throwsStateError);
      expect(worker.pendingCount, 0);
      expect(worker.isRunning, isFalse);
    },
  );
}
