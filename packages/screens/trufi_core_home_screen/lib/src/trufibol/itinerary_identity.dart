import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

import 'trufibol_geometry.dart';

/// A validated OSM relation identifies a direction; GTFS direction_id is not
/// translated to TrufiBol's outbound/return vocabulary.
class TrufiBolItineraryIdentity {
  const TrufiBolItineraryIdentity({required this.osm, this.geometry});
  final int osm;
  final TrufiBolRouteGeometry? geometry;
}

abstract interface class TrufiBolItineraryResolver {
  Future<TrufiBolItineraryIdentity?> resolveLeg(Leg leg);
}

/// Geometry is a consistency check AFTER identity validation, never identity
/// evidence. Equirectangular projection is sufficient for the 15 m check.
bool boardingPointOnRoute(LatLng point, List<LatLng> points) {
  if (points.length < 2) return false;
  final cosLat = math.cos(point.latitude * math.pi / 180);
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1];
    final b = points[i];
    final ax = (a.longitude - point.longitude) * cosLat * 111195;
    final ay = (a.latitude - point.latitude) * 111195;
    final bx = (b.longitude - point.longitude) * cosLat * 111195;
    final by = (b.latitude - point.latitude) * 111195;
    final dx = bx - ax, dy = by - ay;
    final length = dx * dx + dy * dy;
    final t = length == 0
        ? 0.0
        : (-(ax * dx + ay * dy) / length).clamp(0.0, 1.0);
    if (math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2)) <= 15) {
      return true;
    }
  }
  return false;
}
