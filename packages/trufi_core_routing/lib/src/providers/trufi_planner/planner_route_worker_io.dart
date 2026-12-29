import 'dart:async';
import 'dart:isolate';

import 'package:trufi_core_planner/trufi_core_planner.dart';

import 'planner_index_loader.dart';

/// One GTFS-bearing isolate per loaded data source. Requests carry only
/// coordinates and search parameters; the bundle stays in the worker.
class PlannerRouteWorker implements LocalRouteExecutor {
  final Future<PlannerGtfsLoadRequest> Function() createLoadRequest;
  final double fallbackVehicleSpeedKmh;

  PlannerRouteWorker({
    required this.createLoadRequest,
    required this.fallbackVehicleSpeedKmh,
  });

  Isolate? _isolate;
  SendPort? _commands;
  ReceivePort? _responses;
  ReceivePort? _exits;
  ReceivePort? _errors;
  Completer<PlannerGtfsLoadResult>? _ready;
  Future<PlannerGtfsLoadResult>? _starting;
  PlannerGtfsLoadResult? _loadedResult;
  final Map<int, Completer<List<RoutingPath>>> _pending = {};
  final Map<int, Stopwatch> _timers = {};
  int _epoch = 0;
  int _nextRequestId = 0;
  int _spawnCount = 0;
  bool _closed = false;
  String? _fingerprint;

  /// Diagnostics for the last completed query. The difference includes
  /// scheduling and message transfer, so it is not a pure serialization cost.
  int? lastWorkerMicros;
  int? lastRoundTripMicros;
  int get workerStarts => _spawnCount;
  int get pendingCount => _pending.length;
  bool get isRunning => _commands != null && _isolate != null;

  Future<PlannerGtfsLoadResult> start() {
    if (_closed) {
      return Future.error(StateError('Planner worker is closed'));
    }
    if (isRunning) return Future.value(_loadedResult!);
    final existing = _starting;
    if (existing != null) return existing;
    final future = _startNew();
    _starting = future;
    future.whenComplete(() {
      if (identical(_starting, future)) _starting = null;
    }).ignore();
    return future;
  }

  Future<PlannerGtfsLoadResult> _startNew() async {
    final epoch = ++_epoch;
    final request = await createLoadRequest();
    if (_closed || epoch != _epoch) {
      throw StateError('Planner worker start was invalidated');
    }
    _responses = ReceivePort();
    _exits = ReceivePort();
    _errors = ReceivePort();
    _ready = Completer<PlannerGtfsLoadResult>();
    _ready!.future.ignore();
    _responses!.listen((message) => _handleResponse(message, epoch));
    _exits!.listen((_) => _fail(epoch, StateError('Planner worker exited')));
    _errors!.listen(
      (message) => _fail(epoch, StateError('Planner worker error: $message')),
    );
    try {
      _isolate = await Isolate.spawn(
        _plannerWorkerMain,
        _WorkerBootstrap(
          _responses!.sendPort,
          request,
          fallbackVehicleSpeedKmh,
          _loadedResult == null,
        ),
        onExit: _exits!.sendPort,
        onError: _errors!.sendPort,
        errorsAreFatal: true,
      );
      if (_closed || epoch != _epoch) {
        _isolate?.kill(priority: Isolate.immediate);
        throw StateError('Planner worker start was invalidated');
      }
      ++_spawnCount;
      return await _ready!.future;
    } catch (error) {
      _fail(epoch, error);
      rethrow;
    }
  }

  void _handleResponse(Object? message, int epoch) {
    if (_closed || epoch != _epoch) return;
    if (message is _WorkerReady) {
      if (_fingerprint != null && _fingerprint != message.info.fingerprint) {
        _fail(
          epoch,
          StateError('GTFS changed while restarting planner worker'),
        );
        return;
      }
      _fingerprint = message.info.fingerprint;
      _commands = message.commands;
      final result = message.result;
      if (result != null) {
        // The snapshot is only needed by the initial cache write.
        _loadedResult = PlannerGtfsLoadResult(
          bundle: result.bundle,
          info: result.info,
        );
      }
      if (!(_ready?.isCompleted ?? true)) {
        _ready!.complete(result ?? _loadedResult!);
      }
    } else if (message is _WorkerResult) {
      final completer = _pending.remove(message.id);
      final timer = _timers.remove(message.id);
      if (completer == null) return;
      timer?.stop();
      lastWorkerMicros = message.workerMicros;
      lastRoundTripMicros = timer?.elapsedMicroseconds;
      completer.complete(message.paths);
    } else if (message is _WorkerQueryError) {
      _timers.remove(message.id);
      _pending
          .remove(message.id)
          ?.completeError(StateError('Planner query failed: ${message.error}'));
    } else if (message is _WorkerInitError) {
      _fail(
        epoch,
        StateError('Planner worker initialization failed: ${message.error}'),
      );
    }
  }

  void _fail(int epoch, Object error) {
    if (epoch != _epoch) return;
    ++_epoch;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _commands = null;
    if (_closed) _loadedResult = null;
    _responses?.close();
    _exits?.close();
    _errors?.close();
    _responses = null;
    _exits = null;
    _errors = null;
    final ready = _ready;
    _ready = null;
    if (ready != null && !ready.isCompleted) ready.completeError(error);
    for (final completer in _pending.values) {
      completer.completeError(error);
    }
    _pending.clear();
    _timers.clear();
  }

  @override
  Future<List<RoutingPath>> findRoutes(LocalRouteQuery query) async {
    if (_closed) throw StateError('Planner worker is closed');
    if (!isRunning) await start();
    final commands = _commands;
    if (commands == null) throw StateError('Planner worker is unavailable');
    final id = ++_nextRequestId;
    final completer = Completer<List<RoutingPath>>();
    _pending[id] = completer;
    _timers[id] = Stopwatch()..start();
    commands.send(_WorkerQuery(id, query));
    return completer.future;
  }

  /// Immediately invalidates all outstanding requests and stops the isolate.
  void close() {
    if (_closed) return;
    _closed = true;
    _fail(_epoch, StateError('Planner worker closed'));
  }

  /// Test seam for an unexpected worker death. The next request restarts it.
  void debugTerminateForTest() {
    _isolate?.kill(priority: Isolate.immediate);
  }
}

class _WorkerBootstrap {
  final SendPort responses;
  final PlannerGtfsLoadRequest request;
  final double fallbackVehicleSpeedKmh;
  final bool sendBundle;
  const _WorkerBootstrap(
    this.responses,
    this.request,
    this.fallbackVehicleSpeedKmh,
    this.sendBundle,
  );
}

class _WorkerReady {
  final SendPort commands;
  final PlannerIndexLoadInfo info;
  final PlannerGtfsLoadResult? result;
  const _WorkerReady(this.commands, this.info, this.result);
}

class _WorkerQuery {
  final int id;
  final LocalRouteQuery query;
  const _WorkerQuery(this.id, this.query);
}

class _WorkerResult {
  final int id;
  final List<RoutingPath> paths;
  final int workerMicros;
  const _WorkerResult(this.id, this.paths, this.workerMicros);
}

class _WorkerQueryError {
  final int id;
  final String error;
  const _WorkerQueryError(this.id, this.error);
}

class _WorkerInitError {
  final String error;
  const _WorkerInitError(this.error);
}

void _plannerWorkerMain(_WorkerBootstrap boot) {
  final commands = ReceivePort();
  try {
    final loaded = loadOrBuildPlannerIndex(boot.request);
    final bundle = loaded.bundle;
    final service = GtfsRoutingService(
      data: bundle.data,
      spatialIndex: bundle.spatialIndex,
      routeIndex: bundle.routeIndex,
      fallbackVehicleSpeedKmh: boot.fallbackVehicleSpeedKmh,
    );
    boot.responses.send(
      _WorkerReady(
        commands.sendPort,
        loaded.info,
        boot.sendBundle ? loaded : null,
      ),
    );
    commands.listen((message) {
      if (message is! _WorkerQuery) return;
      final sw = Stopwatch()..start();
      try {
        final q = message.query;
        final paths = service.findRoutes(
          origin: q.origin,
          destination: q.destination,
          maxWalkDistance: q.maxWalkDistance,
          maxResults: q.maxResults,
          maxStopCandidates: q.maxStopCandidates,
          maxTransfers: q.maxTransfers,
          directsHideTransfers: q.directsHideTransfers,
          maxDirects: q.maxResults,
          maxTransferPaths: q.maxResults,
        );
        boot.responses.send(
          _WorkerResult(message.id, paths, sw.elapsedMicroseconds),
        );
      } catch (error) {
        boot.responses.send(_WorkerQueryError(message.id, '$error'));
      }
    });
  } catch (error) {
    commands.close();
    boot.responses.send(_WorkerInitError('$error'));
  }
}
