import 'package:latlong2/latlong.dart';
import 'package:trufi_core_planner/trufi_core_planner.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' show Leg;
import 'itinerary_identity.dart';
import 'cochabamba_trufibol_identity.dart';

/// A static route, never a vehicle position or a walking itinerary.
class TrufiBolRouteGeometry {
  TrufiBolRouteGeometry({
    required List<LatLng> points,
    this.color,
    this.attribution,
  }) : points = List.unmodifiable(points);

  final List<LatLng> points;
  final String? color;
  final String? attribution;
}

abstract interface class TrufiBolGeometryResolver {
  Future<TrufiBolRouteGeometry?> resolve(int osm);
}

/// The feed and explicit OSM -> trip mapping must be validated together by
/// the host. Numeric trip IDs alone do not establish OSM identity. Supply the
/// already-loaded dataSource.data; never parse another ZIP for each selection.
class GtfsTrufiBolGeometryResolver
    implements TrufiBolGeometryResolver, TrufiBolItineraryResolver {
  GtfsTrufiBolGeometryResolver({
    required this.loadData,
    required Map<int, Set<String>> validatedTripsByOsm,
  }) : validatedTripsByOsm = Map.unmodifiable({
         for (final entry in validatedTripsByOsm.entries)
           entry.key: Set<String>.unmodifiable(entry.value),
       });

  /// Opt-in identity adapter validated against trufi-app's Cochabamba feed.
  /// Rejects another feed's trip/route/shape identity table, even when feed_id
  /// and feed_version happen to match. No numeric-ID heuristic is applied.
  factory GtfsTrufiBolGeometryResolver.cochabamba({
    required Future<GtfsData> Function() loadData,
  }) => GtfsTrufiBolGeometryResolver(
    loadData: () async {
      final data = await loadData();
      if (data.trips.length != cochabambaTripIdentities.length ||
          cochabambaTripIdentities.entries.any((entry) {
            final trip = data.trips[entry.key];
            return trip == null || (trip.routeId, trip.shapeId) != entry.value;
          })) {
        throw StateError('Unvalidated GTFS identity table');
      }
      return data;
    },
    validatedTripsByOsm: {
      for (final osm in cochabambaValidatedOsmIds) osm: {osm.toString()},
    },
  );

  final Future<GtfsData> Function() loadData;
  final Map<int, Set<String>> validatedTripsByOsm;
  Future<GtfsData>? _data;
  final Map<int, Future<TrufiBolRouteGeometry?>> _resolved = {};

  @override
  Future<TrufiBolItineraryIdentity?> resolveLeg(Leg leg) async {
    if (!leg.transitLeg) return null;
    final ids = leg.candidateTripIds.isNotEmpty
        ? leg.candidateTripIds.toSet()
        : {if (leg.tripId != null) leg.tripId!};
    if (ids.isEmpty || (leg.tripId != null && !ids.contains(leg.tripId))) {
      return null;
    }
    try {
      final data = await (_data ??= loadData());
      final osms = <int>{};
      final shapes = <String>{};
      for (final id in ids) {
        final trip = data.trips[id];
        if (trip == null ||
            trip.shapeId == null ||
            trip.routeId != (leg.route?.gtfsId ?? leg.route?.id) ||
            (leg.shapeId != null && leg.shapeId != trip.shapeId) ||
            (leg.directionId != null &&
                leg.directionId != trip.directionId?.value)) {
          return null;
        }
        final matches = validatedTripsByOsm.entries
            .where((e) => e.value.contains(id))
            .map((e) => e.key)
            .toSet();
        if (matches.length != 1) {
          return null;
        }
        osms.add(matches.single);
        shapes.add(trip.shapeId!);
      }
      if (osms.length != 1 || shapes.length != 1) return null;
      final geometry = await resolve(osms.single);
      if (geometry == null) return null;
      return TrufiBolItineraryIdentity(osm: osms.single, geometry: geometry);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<TrufiBolRouteGeometry?> resolve(int osm) =>
      _resolved.putIfAbsent(osm, () => _resolve(osm));

  Future<TrufiBolRouteGeometry?> _resolve(int osm) async {
    final ids = validatedTripsByOsm[osm];
    if (ids == null || ids.isEmpty) return null;
    try {
      final data = await (_data ??= loadData());
      final trips = ids.map((id) => data.trips[id]).toList();
      if (trips.any((trip) => trip == null || trip.shapeId == null)) {
        return null;
      }
      final shapes = trips.map((trip) => trip!.shapeId).toSet();
      if (shapes.length != 1) return null;
      final shape = data.shapes[shapes.single];
      if (shape == null || shape.points.length < 2) return null;
      final points = shape.polyline;
      if (points.any(
            (p) =>
                !p.latitude.isFinite ||
                !p.longitude.isFinite ||
                p.latitude.abs() > 90 ||
                p.longitude.abs() > 180,
          ) ||
          points.every((p) => p == points.first)) {
        return null;
      }
      final colors = trips
          .map((t) => data.routes[t!.routeId]?.colorHex)
          .toSet();
      return TrufiBolRouteGeometry(
        points: points,
        color: colors.length == 1 ? colors.single : null,
      );
    } catch (_) {
      // Geometry is optional; its failure must never interrupt departures.
      return null;
    }
  }
}
