import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:trufi_core_planner/trufi_core_planner.dart';

import '../../models/service_hours.dart';
import '../../models/service_hours_lookup.dart';
import 'planner_index_store.dart';
import 'planner_index_loader.dart';
import 'planner_route_worker.dart';
import 'trufi_planner_config.dart';

export 'planner_index_loader.dart'
    show PlannerIndexLoadInfo, PlannerIndexSource;

/// Status of the data source.
enum TrufiPlannerDataStatus { unloaded, loading, loaded, error }

/// Data source for TrufiPlannerProvider.
///
/// Manages a [PlannerRoutingClient] that can be either local or remote,
/// and provides convenience methods for accessing data.
class TrufiPlannerDataSource implements ServiceHoursLookup {
  final TrufiPlannerConfig config;
  late final PlannerRoutingClient _client;

  // Local-only state (for schedule index, shapes, etc.)
  GtfsData? _localData;
  GtfsScheduleIndex? _scheduleIndex;

  TrufiPlannerDataStatus _status = TrufiPlannerDataStatus.unloaded;
  String? _errorMessage;
  Completer<void>? _preloadCompleter;
  PlannerIndexLoadInfo? _lastIndexLoad;
  Future<void>? _pendingSnapshotWrite;
  PlannerRouteWorker? _worker;
  int _lifecycle = 0;

  TrufiPlannerDataSource({required this.config}) {
    if (config.isRemote) {
      _client = RemotePlannerClient(serverUrl: config.serverUrl!);
    } else {
      _client = LocalPlannerClient(
        fallbackVehicleSpeedKmh: config.fallbackVehicleSpeedKmh,
      );
    }
  }

  /// The underlying routing client.
  PlannerRoutingClient get client => _client;

  /// Current loading status.
  TrufiPlannerDataStatus get status => _status;

  /// Whether data is loaded and ready.
  bool get isLoaded => _status == TrufiPlannerDataStatus.loaded;

  /// Whether data is currently loading.
  bool get isLoading => _status == TrufiPlannerDataStatus.loading;

  /// Error message if loading failed.
  String? get errorMessage => _errorMessage;

  /// How the last local preload obtained its index (built or from the
  /// persisted snapshot) and how long each step took; null before the first
  /// local preload and in remote mode.
  PlannerIndexLoadInfo? get lastIndexLoad => _lastIndexLoad;

  /// The snapshot write started by the last preload, if any. The planner is
  /// ready before the write finishes; await this to know the file is on
  /// disk (tests, or a caller that wants to measure).
  Future<void>? get pendingSnapshotWrite => _pendingSnapshotWrite;

  /// Schedule index (local mode only).
  GtfsScheduleIndex? get scheduleIndex => _scheduleIndex;

  /// Route index (local mode only).
  GtfsRouteIndex? get routeIndex {
    final client = _client;
    return client is LocalPlannerClient ? client.routeIndex : null;
  }

  /// Spatial index (local mode only).
  GtfsSpatialIndex? get spatialIndex {
    final client = _client;
    return client is LocalPlannerClient ? client.spatialIndex : null;
  }

  /// Raw GTFS data (local mode only).
  GtfsData? get data => _localData;

  /// Resolve [routeId] → [ServiceHours] using the bundled GTFS feed.
  ///
  /// Tolerant of OTP-style `feedId:routeId` ids: tries the literal id
  /// first, then falls back to the suffix after `:`. Returns null when
  /// the route, its calendar, or its frequencies are missing — the UI
  /// then suppresses the indicator instead of rendering half-empty.
  @override
  ServiceHours? serviceHoursForRouteId(String routeId) {
    final data = _localData;
    if (data == null) return null;
    final candidates = <String>{
      routeId,
      if (routeId.contains(':')) routeId.split(':').last,
    };
    GtfsTrip? trip;
    for (final t in data.trips.values) {
      if (candidates.contains(t.routeId)) {
        trip = t;
        break;
      }
    }
    if (trip == null) return null;
    final calendar = data.calendars[trip.serviceId];
    if (calendar == null) return null;
    final days = <int>{
      if (calendar.monday) DateTime.monday,
      if (calendar.tuesday) DateTime.tuesday,
      if (calendar.wednesday) DateTime.wednesday,
      if (calendar.thursday) DateTime.thursday,
      if (calendar.friday) DateTime.friday,
      if (calendar.saturday) DateTime.saturday,
      if (calendar.sunday) DateTime.sunday,
    };
    if (days.isEmpty) return null;

    Duration? minStart;
    Duration? maxEnd;
    for (final f in data.frequencies) {
      if (f.tripId != trip.id) continue;
      if (minStart == null || f.startTime < minStart) minStart = f.startTime;
      if (maxEnd == null || f.endTime > maxEnd) maxEnd = f.endTime;
    }
    if (minStart == null || maxEnd == null) return null;

    return ServiceHours(
      daysOfWeek: days,
      startTime: TimeOfDay(
        hour: minStart.inHours % 24,
        minute: minStart.inMinutes % 60,
      ),
      endTime: TimeOfDay(
        hour: maxEnd.inHours % 24,
        minute: maxEnd.inMinutes % 60,
      ),
    );
  }

  /// Preload data. Call at app startup.
  Future<void> preload() async {
    if (_status == TrufiPlannerDataStatus.loaded) return;

    if (_status == TrufiPlannerDataStatus.loading &&
        _preloadCompleter != null) {
      return _preloadCompleter!.future;
    }

    _status = TrufiPlannerDataStatus.loading;
    _errorMessage = null;
    _preloadCompleter = Completer<void>();
    final completer = _preloadCompleter!;
    completer.future.ignore();
    final lifecycle = _lifecycle;

    try {
      if (config.isLocal) {
        await _preloadLocal();
      } else {
        await _preloadRemote();
      }

      if (lifecycle != _lifecycle) {
        throw StateError('Planner preload was invalidated');
      }

      _status = TrufiPlannerDataStatus.loaded;
      completer.complete();
    } catch (e, st) {
      debugPrint('TrufiPlannerDataSource: Error loading: $e');
      debugPrint('$st');
      if (lifecycle == _lifecycle) {
        _errorMessage = e.toString();
        _status = TrufiPlannerDataStatus.error;
      }
      completer.completeError(e, st);
    }
    // Remote preload keeps its established status-based error contract.
    if (config.isLocal) return completer.future;
  }

  Future<void> _preloadLocal() async {
    debugPrint(
      'TrufiPlannerDataSource: Preloading local from ${config.gtfsAsset}',
    );
    final sw = Stopwatch()..start();

    final PlannerGtfsLoadResult result;
    if (kIsWeb) {
      result = await compute(loadOrBuildPlannerIndex, await _loadRequest());
    } else {
      final worker = PlannerRouteWorker(
        createLoadRequest: _loadRequest,
        fallbackVehicleSpeedKmh: config.fallbackVehicleSpeedKmh,
      );
      _worker = worker;
      result = await worker.start();
    }

    final bundle = result.bundle;
    _localData = bundle.data;
    _scheduleIndex = bundle.scheduleIndex;
    _lastIndexLoad = result.info;

    final localClient = _client as LocalPlannerClient;
    localClient.loadFromParsed(
      data: bundle.data,
      spatialIndex: bundle.spatialIndex,
      routeIndex: bundle.routeIndex,
    );
    if (!kIsWeb) localClient.setRouteExecutor(_worker);

    sw.stop();
    debugPrint(
      'TrufiPlannerDataSource: Preloaded in ${sw.elapsedMilliseconds}ms — '
      '${result.info}',
    );

    // Persist the fresh build without holding the planner back: the write
    // is asynchronous file I/O and its failure only costs the next start a
    // rebuild.
    final snapshot = result.snapshot;
    final snapshotPath = _snapshotPath;
    if (snapshot != null && snapshotPath != null) {
      _pendingSnapshotWrite = _writeSnapshot(snapshotPath, snapshot);
    }
  }

  String? _snapshotPath;

  Future<PlannerGtfsLoadRequest> _loadRequest() async {
    final lifecycle = _lifecycle;
    final bytes = await rootBundle.load(config.gtfsAsset!);
    final assetData = bytes.buffer.asUint8List(
      bytes.offsetInBytes,
      bytes.lengthInBytes,
    );
    String? snapshotPath;
    if (config.persistIndex) {
      try {
        snapshotPath = await plannerIndexCachePath(config.gtfsAsset!);
      } catch (e) {
        debugPrint(
          'TrufiPlannerDataSource: no cache directory for the planner '
          'index ($e); building without persistence',
        );
      }
    }
    if (lifecycle != _lifecycle) {
      throw StateError('Planner load was invalidated');
    }
    _snapshotPath = snapshotPath;
    return PlannerGtfsLoadRequest(
      bytes: assetData,
      transferRadiusMeters: config.transferRadiusMeters,
      sameNameRouteLimit: config.sameNameRouteLimit,
      snapshotPath: snapshotPath,
    );
  }

  Future<void> _writeSnapshot(String path, Uint8List snapshot) async {
    final sw = Stopwatch()..start();
    try {
      await writePlannerIndex(path, snapshot);
      debugPrint(
        'TrufiPlannerDataSource: planner index snapshot written '
        '(${(snapshot.length / 1e6).toStringAsFixed(1)} MB in '
        '${sw.elapsedMilliseconds}ms) to $path',
      );
    } catch (e) {
      debugPrint(
        'TrufiPlannerDataSource: could not write the planner index snapshot '
        '($e); the next start will build again',
      );
    }
  }

  Future<void> _preloadRemote() async {
    debugPrint('TrufiPlannerDataSource: Connecting to ${config.serverUrl}');
    await _client.initialize();
    debugPrint('TrufiPlannerDataSource: Remote server ready');
  }

  // === Convenience methods ===

  GtfsStop? getStop(String stopId) => _localData?.stops[stopId];

  GtfsRoute? getRoute(String routeId) => _localData?.routes[routeId];

  GtfsShape? getShape(String shapeId) => _localData?.shapes[shapeId];

  List<NearbyStop> findNearestStops(
    LatLng location, {
    int maxResults = 10,
    double maxDistance = 500,
  }) {
    return spatialIndex?.findNearestStops(
          location,
          maxResults: maxResults,
          maxDistance: maxDistance,
        ) ??
        [];
  }

  List<StopDeparture> getNextDepartures(
    String stopId, {
    DateTime? atTime,
    int limit = 5,
  }) {
    return _scheduleIndex?.getNextDepartures(
          stopId,
          atTime: atTime,
          limit: limit,
        ) ??
        [];
  }

  RouteFrequencyInfo? getRouteFrequency(String routeId) {
    return _scheduleIndex?.getRouteFrequency(routeId);
  }

  /// Clear all loaded data.
  void clear() {
    ++_lifecycle;
    _worker?.close();
    _worker = null;
    final client = _client;
    if (client is LocalPlannerClient) {
      client.clear();
    }
    _localData = null;
    _scheduleIndex = null;
    _status = TrufiPlannerDataStatus.unloaded;
    _errorMessage = null;
    _lastIndexLoad = null;
    _pendingSnapshotWrite = null;
    _snapshotPath = null;
    _preloadCompleter = null;
  }
}
