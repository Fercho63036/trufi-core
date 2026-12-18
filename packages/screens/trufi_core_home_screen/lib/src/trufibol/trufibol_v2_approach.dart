import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;

import 'departure_v2_cubit.dart';
import 'trufibol_route_approach.dart';

/// Restrict the already validated approach to a unique projection of V2 board.
/// No off-route connector or excluded geometry is introduced.
TrufiBolRouteApproach? buildTrufiBolV2Approach(
  DepartureV2VehicleSelection selection,
) {
  final geometry = selection.context.identity.geometry;
  if (geometry == null) return null;
  final approach = clipTrufiBolApproach(geometry, selection.context.leg);
  if (approach == null) return null;
  final board = selection.board;
  if (!board.lat.isFinite ||
      !board.lon.isFinite ||
      board.lat.abs() >= 85 ||
      board.lon.abs() > 180) {
    return null;
  }
  final scale = math.cos(board.lat * math.pi / 180) * 111195;
  math.Point<double> xy(LatLng p) => math.Point(
    (p.longitude - board.lon) * scale,
    (p.latitude - board.lat) * 111195,
  );
  final candidates = <(int, int, double, double)>[];
  for (var s = 0; s < approach.segments.length; s++) {
    final points = approach.segments[s];
    final distances = <double>[];
    final fractions = <double>[];
    for (var i = 1; i < points.length; i++) {
      final a = xy(points[i - 1]), b = xy(points[i]);
      final dx = b.x - a.x, dy = b.y - a.y;
      final length = dx * dx + dy * dy;
      final t = length == 0
          ? 0.0
          : (-(a.x * dx + a.y * dy) / length).clamp(0.0, 1.0);
      distances.add(
        math.sqrt(math.pow(a.x + t * dx, 2) + math.pow(a.y + t * dy, 2)),
      );
      fractions.add(t);
    }
    for (var i = 0; i < distances.length; i++) {
      final d = distances[i];
      if (d > 15 ||
          (i > 0 && d > distances[i - 1] + .000001) ||
          (i + 1 < distances.length && d > distances[i + 1] + .000001)) {
        continue;
      }
      if (candidates.isNotEmpty &&
          candidates.last.$1 == s &&
          candidates.last.$2 == i - 1 &&
          fractions[i - 1] == 1 &&
          fractions[i] == 0) {
        continue;
      }
      candidates.add((s, i, fractions[i], d));
    }
  }
  if (candidates.length != 1) return null;
  final (segment, edge, t, _) = candidates.single;
  final points = approach.segments[segment];
  final a = points[edge], b = points[edge + 1];
  final projected = LatLng(
    a.latitude + (b.latitude - a.latitude) * t,
    a.longitude + (b.longitude - a.longitude) * t,
  );
  final last = <LatLng>[...points.take(edge + 1)];
  if (last.last != projected) last.add(projected);
  final segments = <List<LatLng>>[
    ...approach.segments.take(segment),
    if (last.length >= 2) last,
  ];
  return segments.isEmpty
      ? null
      : TrufiBolRouteApproach(
          segments,
          approach.color,
          attribution: approach.attribution,
        );
}

/// A session-only replacement; the itinerary and its geometry remain untouched.
class TrufiBolV2RouteDisplay {
  const TrufiBolV2RouteDisplay(this.approach, this.main);
  final TrufiBolRouteApproach approach;
  final List<LatLng> main;
}

/// Requires an exact, unique ordered representation of the planned leg in the
/// validated shape. More general near-matches remain on the safe original view.
TrufiBolV2RouteDisplay? buildTrufiBolV2RouteDisplay(
  DepartureV2VehicleSelection selection,
) {
  final geometry = selection.context.identity.geometry;
  final leg = selection.context.leg;
  final shape = geometry?.points;
  final planned = leg.decodedPoints;
  if (geometry == null || shape == null || planned.length < 2) return null;
  // Existing validation establishes the route, direction and corridor rules.
  final original = clipTrufiBolApproach(geometry, leg);
  if (original == null) return null;
  if (shape.length * planned.length > 2000000) return null;
  final starts = <int>[];
  for (var i = 0; i + planned.length <= shape.length; i++) {
    if (List.generate(
      planned.length,
      (j) => shape[i + j] == planned[j],
    ).every((v) => v)) {
      starts.add(i);
    }
  }
  if (starts.length != 1) return null;
  final start = starts.single;
  final end = start + planned.length - 1;
  final board = selection.board;
  if (!board.lat.isFinite ||
      !board.lon.isFinite ||
      board.lat.abs() >= 85 ||
      board.lon.abs() > 180) {
    return null;
  }
  final scale = math.cos(board.lat * math.pi / 180) * 111195;
  final distances = <double>[];
  final fractions = <double>[];
  for (var i = 1; i <= end; i++) {
    final a = shape[i - 1], b = shape[i];
    final ax = (a.longitude - board.lon) * scale;
    final ay = (a.latitude - board.lat) * 111195;
    final dx = (b.longitude - a.longitude) * scale;
    final dy = (b.latitude - a.latitude) * 111195;
    final length = dx * dx + dy * dy;
    final t = length == 0
        ? 0.0
        : (-(ax * dx + ay * dy) / length).clamp(0.0, 1.0);
    fractions.add(t);
    distances.add(
      math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2)),
    );
  }
  final candidates = <int>[];
  for (var i = 0; i < distances.length; i++) {
    final d = distances[i];
    if (d > 15 ||
        (i > 0 && d > distances[i - 1] + .000001) ||
        (i + 1 < distances.length && d > distances[i + 1] + .000001)) {
      continue;
    }
    if (candidates.isNotEmpty &&
        candidates.last == i - 1 &&
        fractions[i - 1] == 1 &&
        fractions[i] == 0) {
      continue;
    }
    candidates.add(i);
  }
  if (candidates.length != 1) return null;
  final edge = candidates.single;
  final t = fractions[edge];
  final a = shape[edge], b = shape[edge + 1];
  final point = t == 0
      ? a
      : t == 1
      ? b
      : LatLng(
          a.latitude + (b.latitude - a.latitude) * t,
          a.longitude + (b.longitude - a.longitude) * t,
        );
  if (edge + t >= end) return null;
  final main = <LatLng>[
    point,
    for (var i = edge + 1; i <= end; i++)
      if (shape[i] != point) shape[i],
  ];
  if (main.length < 2) return null;
  final approach = edge + t <= start
      ? buildTrufiBolV2Approach(selection)
      : clipTrufiBolApproach(
          geometry,
          leg.copyWith(
            fromPlace: routing.Place(
              name: '',
              lat: point.latitude,
              lon: point.longitude,
            ),
            decodedPoints: main,
          ),
        );
  if (approach == null || approach.segments.isEmpty) return null;
  if (edge + t <= start) {
    // Never reintroduce corridor sections removed by the original validator.
    // The entire suffix from board must belong to its final continuous segment.
    final tail = original.segments.last;
    var onTail = false;
    for (var i = 1; i < tail.length; i++) {
      final x = (tail[i - 1].longitude - point.longitude) * scale;
      final y = (tail[i - 1].latitude - point.latitude) * 111195;
      final dx = (tail[i].longitude - tail[i - 1].longitude) * scale;
      final dy = (tail[i].latitude - tail[i - 1].latitude) * 111195;
      final length = dx * dx + dy * dy;
      final f = length == 0
          ? 0.0
          : (-(x * dx + y * dy) / length).clamp(0.0, 1.0);
      if (math.sqrt(math.pow(x + f * dx, 2) + math.pow(y + f * dy, 2)) < .001) {
        onTail = true;
        break;
      }
    }
    if (!onTail) return null;
  }
  final junction = approach.segments.last.last;
  // Rounding in the existing resampling can differ by sub-millimetres. Only
  // accept the same shape point; never bridge a genuine geometric gap.
  const distance = Distance();
  if (distance.as(LengthUnit.Meter, junction, point) > .001) return null;
  main[0] = junction;
  return TrufiBolV2RouteDisplay(approach, List.unmodifiable(main));
}
