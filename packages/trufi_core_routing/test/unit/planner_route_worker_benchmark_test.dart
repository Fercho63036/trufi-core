import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_planner/trufi_core_planner.dart';
import 'package:trufi_core_routing/src/providers/trufi_planner/planner_index_loader.dart';
import 'package:trufi_core_routing/src/providers/trufi_planner/planner_route_worker.dart';

import 'planner_route_test_support.dart';

const cases = <String, (LatLng, LatLng)>{
  'PERF-01': (
    LatLng(-17.4049692, -66.1508767),
    LatLng(-17.413315, -66.1555752),
  ),
  'PERF-02': (
    LatLng(-17.3838933, -66.1587556),
    LatLng(-17.4280795, -66.1323526),
  ),
  'PERF-03-B': (
    LatLng(-17.4049692, -66.1508767),
    LatLng(-17.4603983, -66.159078),
  ),
  'PERF-05': (
    LatLng(-17.4193134, -66.1398342),
    LatLng(-17.4603983, -66.159078),
  ),
  'PERF-06': (
    LatLng(-17.4074248, -66.1874654),
    LatLng(-17.3503786, -66.1498548),
  ),
  'PERF-07': (
    LatLng(-17.507807, -66.3343692),
    LatLng(-17.4538619, -66.1981513),
  ),
};

void main() {
  final path = Platform.environment['TRUFI_PHASE2_GTFS'];
  final mode = Platform.environment['TRUFI_PHASE2_MODE'] ?? 'worker';
  final snapshotPath = Platform.environment['TRUFI_PHASE2_SNAPSHOT'];

  test('Core v5.40.0 full-feed route equivalence and timing', () async {
    if (path == null) {
      // The full feed belongs to App. This focal benchmark is opt-in so
      // regular Core tests do not depend on a sibling checkout.
      return;
    }
    final bytes = File(path).readAsBytesSync();
    final load = Stopwatch()..start();
    late PlannerGtfsLoadResult loaded;
    PlannerRouteWorker? worker;
    if (mode == 'worker') {
      worker = PlannerRouteWorker(
        createLoadRequest: () async => PlannerGtfsLoadRequest(
          bytes: bytes,
          transferRadiusMeters: 100,
          sameNameRouteLimit: 3,
          snapshotPath: snapshotPath,
        ),
        fallbackVehicleSpeedKmh: 20,
      );
      addTearDown(worker.close);
      loaded = await worker.start();
    } else {
      loaded = loadOrBuildPlannerIndex(
        PlannerGtfsLoadRequest(
          bytes: bytes,
          transferRadiusMeters: 100,
          sameNameRouteLimit: 3,
          snapshotPath: snapshotPath,
        ),
      );
    }
    load.stop();
    final rssAfterLoad = ProcessInfo.currentRss;
    final service = GtfsRoutingService(
      data: loaded.bundle.data,
      spatialIndex: loaded.bundle.spatialIndex,
      routeIndex: loaded.bundle.routeIndex,
    );
    final samples = <String, Object?>{};
    var differences = 0;
    var heartbeatBeforeResult = false;
    int? heartbeatDelayUs;
    for (final entry in cases.entries) {
      final q = LocalRouteQuery(
        origin: entry.value.$1,
        destination: entry.value.$2,
        maxWalkDistance: 800,
        maxResults: 20,
        maxStopCandidates: 800,
        maxTransfers: 1,
        directsHideTransfers: true,
      );
      List<RoutingPath> synchronous() => service.findRoutes(
        origin: q.origin,
        destination: q.destination,
        maxWalkDistance: q.maxWalkDistance,
        maxResults: q.maxResults,
        maxDirects: q.maxResults,
        maxTransferPaths: q.maxResults,
        maxStopCandidates: q.maxStopCandidates,
        maxTransfers: q.maxTransfers,
        directsHideTransfers: q.directsHideTransfers,
      );
      final expected = synchronous();
      if (worker != null) {
        final actual = await worker.findRoutes(q);
        try {
          expect(
            actual.map(pathFields).toList(),
            expected.map(pathFields).toList(),
            reason: entry.key,
          );
        } catch (_) {
          differences++;
          rethrow;
        }
      }
      final times = <int>[];
      final engine = <int>[];
      for (var i = 0; i < 13; i++) {
        final sw = Stopwatch()..start();
        if (worker != null) {
          if (entry.key == 'PERF-01' && i == 3) {
            final tick = Stopwatch()..start();
            final heartbeat = Completer<void>();
            Timer(const Duration(milliseconds: 1), () {
              heartbeatDelayUs = tick.elapsedMicroseconds;
              heartbeatBeforeResult = true;
              heartbeat.complete();
            });
            await worker.findRoutes(q);
            final before = heartbeatBeforeResult;
            await heartbeat.future;
            heartbeatBeforeResult = before;
          } else {
            await worker.findRoutes(q);
          }
        } else {
          synchronous();
        }
        sw.stop();
        if (i >= 3) {
          times.add(sw.elapsedMicroseconds);
          if (worker != null) engine.add(worker.lastWorkerMicros!);
        }
      }
      samples[entry.key] = {
        'count': expected.length,
        'totalMicroseconds': times,
        if (worker != null) 'workerMicroseconds': engine,
      };
    }
    final output = {
      'mode': mode,
      'indexSource': loaded.info.source.name,
      'snapshotBytes': loaded.info.snapshotBytes,
      'fingerprint': loaded.info.fingerprint,
      'loadTotalMs': load.elapsedMilliseconds,
      'workerLoadMs': loaded.info.totalMs,
      'rssAfterLoad': rssAfterLoad,
      'rssAfterQueries': ProcessInfo.currentRss,
      'workerStarts': worker?.workerStarts,
      'pending': worker?.pendingCount,
      'heartbeatBeforeResult': heartbeatBeforeResult,
      'heartbeatDelayUs': heartbeatDelayUs,
      'differences': differences,
      'samples': samples,
    };
    if (worker != null) {
      final a = cases['PERF-01']!;
      final b = cases['PERF-03-B']!;
      LocalRouteQuery request((LatLng, LatLng) pair) => LocalRouteQuery(
        origin: pair.$1,
        destination: pair.$2,
        maxWalkDistance: 800,
        maxResults: 20,
        maxStopCandidates: 800,
        maxTransfers: 1,
        directsHideTransfers: true,
      );
      final rapid = await Future.wait([
        worker.findRoutes(request(a)),
        worker.findRoutes(request(b)),
      ]);
      expect(rapid[0], hasLength(20));
      expect(rapid[1], hasLength(7));
      expect(worker.pendingCount, 0);
      output['rapidPairCounts'] = [rapid[0].length, rapid[1].length];
    }
    // ignore: avoid_print
    print('PHASE2_JSON=${jsonEncode(output)}');
    expect(differences, 0);
    if (worker != null) {
      expect(worker.workerStarts, 1);
      expect(worker.pendingCount, 0);
      expect(heartbeatBeforeResult, isTrue);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
