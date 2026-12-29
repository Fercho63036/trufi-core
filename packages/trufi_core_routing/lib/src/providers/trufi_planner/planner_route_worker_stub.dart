import 'package:trufi_core_planner/trufi_core_planner.dart';

import 'planner_index_loader.dart';

/// Web keeps the existing compute-backed preload and synchronous local path.
class PlannerRouteWorker implements LocalRouteExecutor {
  PlannerRouteWorker({
    required Future<PlannerGtfsLoadRequest> Function() createLoadRequest,
    required double fallbackVehicleSpeedKmh,
  });

  int? get lastWorkerMicros => null;
  int? get lastRoundTripMicros => null;
  int get workerStarts => 0;
  int get pendingCount => 0;
  bool get isRunning => false;

  Future<PlannerGtfsLoadResult> start() =>
      Future.error(UnsupportedError('Planner worker requires native isolates'));

  @override
  Future<List<RoutingPath>> findRoutes(LocalRouteQuery query) =>
      Future.error(UnsupportedError('Planner worker requires native isolates'));

  void close() {}

  void debugTerminateForTest() {}
}
