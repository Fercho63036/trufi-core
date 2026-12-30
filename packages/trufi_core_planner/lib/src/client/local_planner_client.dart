import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../index/gtfs_route_index.dart';
import '../index/gtfs_spatial_index.dart';
import '../models/gtfs_route.dart';
import '../models/gtfs_stop.dart';
import '../parser/gtfs_parser.dart';
import '../services/gtfs_routing_service.dart';
import 'planner_routing_client.dart';

typedef _RouteQuery = ({
  double originLat,
  double originLon,
  double destinationLat,
  double destinationLon,
  double maxWalkDistance,
  int maxResults,
  int maxStopCandidates,
  int maxTransfers,
  bool directsHideTransfers,
});

/// Local routing client that uses in-memory GTFS data.
///
/// Used on mobile platforms where GTFS data is loaded from an asset file.
/// The actual loading of bytes is left to the caller (since it may use
/// Flutter's rootBundle or other platform-specific mechanisms).
class LocalPlannerClient implements PlannerRoutingClient {
  GtfsData? _data;
  GtfsSpatialIndex? _spatialIndex;
  GtfsRouteIndex? _routeIndex;
  GtfsRoutingService? _routingService;

  // Keep recent alternatives for A → B → A, but bound large geometries too.
  static const _maxQueries = 8;
  static const _maxPoints = 50000;
  final _recent = <_RouteQuery, _RouteResult>{};
  int _pointCount = 0;

  /// Straight-line radius within which two distinct stops form a transfer
  /// point (see [GtfsRouteIndex.transferRadiusMeters]). Used by
  /// [loadFromBytes]; [loadFromParsed] takes an already-built index.
  final double transferRadiusMeters;

  /// How many `route_id`s may share a `route_short_name` and still count as
  /// one line (see [GtfsRouteIndex.sameNameRouteLimit]). Used by
  /// [loadFromBytes]; [loadFromParsed] takes an already-built index.
  final int sameNameRouteLimit;

  /// Average speed, in km/h, for rides whose pattern has no `stop_times`
  /// timings (see [GtfsRoutingService.fallbackVehicleSpeedKmh]). Used by
  /// both load methods when building the routing service.
  final double fallbackVehicleSpeedKmh;

  LocalPlannerClient({
    this.transferRadiusMeters = GtfsRouteIndex.defaultTransferRadiusMeters,
    this.sameNameRouteLimit = GtfsRouteIndex.defaultSameNameRouteLimit,
    this.fallbackVehicleSpeedKmh =
        GtfsRoutingService.defaultFallbackVehicleSpeedKmh,
  });

  /// Load from raw GTFS ZIP bytes.
  void loadFromBytes(Uint8List bytes) {
    final data = GtfsParser.parseFromBytes(bytes);
    final spatialIndex = GtfsSpatialIndex(data.stops);
    final routeIndex = GtfsRouteIndex(
      data,
      spatialIndex: spatialIndex,
      transferRadiusMeters: transferRadiusMeters,
      sameNameRouteLimit: sameNameRouteLimit,
    );
    loadFromParsed(
      data: data,
      spatialIndex: spatialIndex,
      routeIndex: routeIndex,
    );
  }

  /// Load from pre-parsed data and indices.
  void loadFromParsed({
    required GtfsData data,
    required GtfsSpatialIndex spatialIndex,
    required GtfsRouteIndex routeIndex,
  }) {
    final service = GtfsRoutingService(
      data: data,
      spatialIndex: spatialIndex,
      routeIndex: routeIndex,
      fallbackVehicleSpeedKmh: fallbackVehicleSpeedKmh,
    );
    // A new service defines a new feed and index configuration, even on A → B → A.
    _clearQueries();
    _data = data;
    _spatialIndex = spatialIndex;
    _routeIndex = routeIndex;
    _routingService = service;
  }

  @override
  bool get isReady => _routingService != null;

  @override
  Future<void> initialize() async {
    // No-op for local client - data is loaded via loadFromBytes/loadFromParsed
  }

  /// Raw GTFS data.
  GtfsData? get data => _data;

  /// Spatial index.
  GtfsSpatialIndex? get spatialIndex => _spatialIndex;

  /// Route index.
  GtfsRouteIndex? get routeIndex => _routeIndex;

  @override
  Future<List<RoutingPath>> findRoutes({
    required LatLng origin,
    required LatLng destination,
    double maxWalkDistance = 800,
    int maxResults = 5,
    int maxStopCandidates = 150,
    int maxTransfers = 1,
    bool directsHideTransfers = true,
  }) async {
    final service = _routingService;
    if (service == null) return [];
    final query = (
      originLat: origin.latitude,
      originLon: origin.longitude,
      destinationLat: destination.latitude,
      destinationLon: destination.longitude,
      maxWalkDistance: maxWalkDistance,
      maxResults: maxResults,
      maxStopCandidates: maxStopCandidates,
      maxTransfers: maxTransfers,
      directsHideTransfers: directsHideTransfers,
    );
    final cached = _recent.remove(query);
    if (cached != null) {
      _recent[query] = cached;
      return _copyPaths(cached.paths);
    }

    final paths = service.findRoutes(
      origin: origin,
      destination: destination,
      maxWalkDistance: maxWalkDistance,
      maxResults: maxResults,
      maxStopCandidates: maxStopCandidates,
      maxTransfers: maxTransfers,
      directsHideTransfers: directsHideTransfers,
      // Scale the per-bucket caps with the requested result count so an
      // app-level maxItineraries override isn't silently clipped to the
      // service defaults (5 directs + 5 transfers). At the default
      // maxResults = 5 this is identical to the previous behavior.
      maxDirects: maxResults,
      maxTransferPaths: maxResults,
    );
    if (paths.isEmpty) return paths;
    // Engine patterns belong to the index. Never expose them to a caller,
    // even on the first search or when the result exceeds the point budget.
    _remember(query, paths);
    return _copyPaths(paths);
  }

  void _remember(_RouteQuery query, List<RoutingPath> paths) {
    var points = 0;
    for (final path in paths) {
      for (final segment in path.segments) {
        points += segment.shapePoints.length;
      }
    }
    if (points > _maxPoints) return;
    while (_recent.length >= _maxQueries || _pointCount + points > _maxPoints) {
      _pointCount -= _recent.remove(_recent.keys.first)!.points;
    }
    _recent[query] = _RouteResult(paths, points);
    _pointCount += points;
  }

  void _clearQueries() {
    _recent.clear();
    _pointCount = 0;
  }

  @override
  Future<List<GtfsRoute>> getRoutes() async {
    return _data?.routes.values.toList() ?? [];
  }

  @override
  Future<List<GtfsStop>> getStops({int? limit}) async {
    final stops = _data?.stops.values.toList() ?? [];
    if (limit != null && limit < stops.length) {
      return stops.sublist(0, limit);
    }
    return stops;
  }

  @override
  Future<List<NearbyStopResult>> findNearbyStops({
    required LatLng location,
    double maxDistance = 500,
    int maxResults = 10,
  }) async {
    if (_spatialIndex == null) return [];
    final nearby = _spatialIndex!.findNearestStops(
      location,
      maxResults: maxResults,
      maxDistance: maxDistance,
    );
    return nearby
        .map((n) => NearbyStopResult(stop: n.stop, distance: n.distance))
        .toList();
  }

  @override
  Future<GtfsRoute?> getRoute(String routeId) async {
    return _data?.routes[routeId];
  }

  @override
  Future<GtfsStop?> getStop(String stopId) async {
    return _data?.stops[stopId];
  }

  @override
  Future<List<RoutePattern>> getPatternsForRoute(String routeId) async {
    return _routeIndex?.getPatternsForRoute(routeId) ?? [];
  }

  @override
  Future<RouteDetail?> getRouteDetail(String routeId) async {
    final route = _data?.routes[routeId];
    if (route == null) return null;

    final pattern = _routeIndex?.getPattern(routeId);

    final geometry = <LatLng>[];
    if (pattern?.shapeId != null) {
      final shape = _data?.shapes[pattern!.shapeId!];
      if (shape != null) {
        geometry.addAll(shape.polyline);
      }
    }

    final stops = <GtfsStop>[];
    if (pattern != null) {
      for (final stopId in pattern.stopIds) {
        final stop = _data?.stops[stopId];
        if (stop != null) stops.add(stop);
      }
    }

    return RouteDetail(route: route, geometry: geometry, stops: stops);
  }

  /// Clear all loaded data.
  void clear() {
    _clearQueries();
    _data = null;
    _spatialIndex = null;
    _routeIndex = null;
    _routingService = null;
  }
}

class _RouteResult {
  final List<RoutingPath> paths;
  final int points;

  const _RouteResult(this.paths, this.points);
}

// Stops, routes and coordinates are immutable. Copy the mutable lists on both
// sides of the cache, preserving pattern identity within a single result.
List<RoutingPath> _copyPaths(List<RoutingPath> paths) {
  final patterns = <RoutePattern, RoutePattern>{};
  return [
    for (final path in paths)
      RoutingPath(
        originWalkDistance: path.originWalkDistance,
        originStop: path.originStop,
        destinationStop: path.destinationStop,
        destinationWalkDistance: path.destinationWalkDistance,
        transferWalkDistance: path.transferWalkDistance,
        score: path.score,
        segments: [
          for (final segment in path.segments)
            RoutingSegment(
              route: segment.route,
              fromStop: segment.fromStop,
              toStop: segment.toStop,
              stopCount: segment.stopCount,
              stops: List.of(segment.stops),
              pattern: patterns.putIfAbsent(
                segment.pattern,
                () => _copyPattern(segment.pattern),
              ),
              scheduledDuration: segment.scheduledDuration,
              shapePoints: List.of(segment.shapePoints),
              transitDistance: segment.transitDistance,
              fromIdx: segment.fromIdx,
              toIdx: segment.toIdx,
            ),
        ],
      ),
  ];
}

RoutePattern _copyPattern(RoutePattern pattern) => RoutePattern(
  routeId: pattern.routeId,
  stopIds: List.of(pattern.stopIds),
  headsign: pattern.headsign,
  shapeId: pattern.shapeId,
  id: pattern.id,
  cumDist: List.of(pattern.cumDist),
  arrivalOffsets: List.of(pattern.arrivalOffsets),
  departureOffsets: List.of(pattern.departureOffsets),
  minLat: pattern.minLat,
  minLon: pattern.minLon,
  maxLat: pattern.maxLat,
  maxLon: pattern.maxLon,
);
