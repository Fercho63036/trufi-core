import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' show Leg;

import 'trufibol_geometry.dart';

/// Optional static context before boarding, never a vehicle trajectory.
class TrufiBolRouteApproach {
  TrufiBolRouteApproach(
    List<List<LatLng>> segments,
    this.color, {
    this.attribution,
  }) : segments = List.unmodifiable(segments.map(List<LatLng>.unmodifiable));

  final List<List<LatLng>> segments;
  final String color;
  final String? attribution;
}

/// Fail closed unless the entire planned leg identifies one ordered GTFS slice.
/// Distances are in metres in a local equirectangular projection. Work bounds
/// deliberately omit optional context rather than blocking the waiting panel.
TrufiBolRouteApproach? clipTrufiBolApproach(
  TrufiBolRouteGeometry geometry,
  Leg leg, {
  void Function(String reason)? onRejected,
}) {
  TrufiBolRouteApproach? reject(String reason) {
    try {
      onRejected?.call(reason);
    } catch (_) {}
    return null;
  }

  final from = leg.fromPlace, to = leg.toPlace;
  if (!leg.transitLeg || from == null || to == null) {
    return reject('invalid_leg');
  }
  final boarding = LatLng(from.lat, from.lon);
  final alighting = LatLng(to.lat, to.lon);
  final route = geometry.points, planned = leg.decodedPoints;
  bool valid(LatLng p) =>
      p.latitude.isFinite &&
      p.longitude.isFinite &&
      p.latitude.abs() < 85 &&
      p.longitude.abs() <= 180;
  if (route.length < 2 ||
      planned.length < 2 ||
      ![...route, ...planned, boarding, alighting].every(valid)) {
    return reject('invalid_coordinates_or_geometry');
  }
  final projection = _Projection(boarding);
  final shape = route.map(projection.project).toList();
  final main = planned.map(projection.project).toList();
  final end = projection.project(alighting);
  const origin = math.Point<double>(0, 0);
  if (main.first.distanceTo(origin) > 15 || main.last.distanceTo(end) > 15) {
    return reject('planned_endpoints_mismatch');
  }
  final lengths = <double>[0];
  for (var i = 1; i < shape.length; i++) {
    lengths.add(lengths.last + shape[i - 1].distanceTo(shape[i]));
  }
  List<double> candidates(math.Point<double> point) {
    final offsets = <double>[];
    final distances = <double>[];
    for (var i = 1; i < shape.length; i++) {
      final t = _fraction(point, shape[i - 1], shape[i]);
      final projected = _lerp(shape[i - 1], shape[i], t);
      distances.add(point.distanceTo(projected));
      offsets.add(lengths[i - 1] + t * (lengths[i] - lengths[i - 1]));
    }
    final found = <double>[];
    for (var i = 0; i < offsets.length; i++) {
      // Retain every local minimum, including separate visits to one point.
      // Adjacent segments whose closest point is merely a vertex next to a
      // better projection are not additional route occurrences.
      if (distances[i] > 15 ||
          (i > 0 && distances[i] > distances[i - 1] + .000001) ||
          (i + 1 < offsets.length &&
              distances[i] > distances[i + 1] + .000001)) {
        continue;
      }
      if (found.isEmpty || (found.last - offsets[i]).abs() > .01) {
        found.add(offsets[i]);
      }
    }
    return found;
  }

  final starts = candidates(origin), ends = candidates(end);
  if (starts.isEmpty || ends.isEmpty || starts.length * ends.length > 64) {
    return reject('boarding_or_alighting_ambiguous');
  }
  List<math.Point<double>> slice(double start, double stop) {
    math.Point<double> at(double offset) {
      for (var i = 1; i < lengths.length; i++) {
        if (offset <= lengths[i] && lengths[i] > lengths[i - 1]) {
          return _lerp(
            shape[i - 1],
            shape[i],
            (offset - lengths[i - 1]) / (lengths[i] - lengths[i - 1]),
          );
        }
      }
      return shape.last;
    }

    return [
      at(start),
      for (var i = 1; i < shape.length - 1; i++)
        if (lengths[i] > start && lengths[i] < stop) shape[i],
      at(stop),
    ];
  }

  final sampledMain = _sample(main, 10);
  if (sampledMain == null) return reject('sampling_limit');
  double? uniqueStart;
  var matches = 0;
  var budget = 2000000;
  for (final start in starts) {
    for (final stop in ends) {
      if (stop - start <= 1) continue;
      final sampled = _sample(slice(start, stop), 10);
      if (sampled == null) return reject('sampling_limit');
      budget -= sampled.length * sampledMain.length;
      if (budget < 0) return reject('validation_work_limit');
      if (_orderedMatch(sampled, sampledMain)) {
        uniqueStart = start;
        if (++matches > 1) return reject('multiple_ordered_matches');
      }
    }
  }
  if (matches != 1 || uniqueStart == null || uniqueStart <= 0) {
    return reject('no_unique_approach');
  }
  final prefix = _sample(slice(0, uniqueStart), 5);
  if (prefix == null || prefix.length * main.length > 2000000) {
    return reject('validation_work_limit');
  }
  // GTFS, stop coordinates and the planner may differ by a few metres. Use
  // the same tolerance as the ordered match, retaining the projected GTFS
  // endpoint rather than snapping it or inventing a connector to the leg.
  const junctionTolerance = 15.0;
  if (prefix.last.distanceTo(origin) > junctionTolerance ||
      prefix.last.distanceTo(main.first) > junctionTolerance) {
    return reject('junction_discontinuous');
  }
  // Only the final visit to the boarding neighbourhood may enter the exclusion
  // corridor. Keep the boundary cell too, so resampling cannot leave a gap.
  var arrivalStart = prefix.length - 1;
  while (arrivalStart > 0 &&
      prefix[arrivalStart - 1].distanceTo(origin) <= 20) {
    arrivalStart--;
  }
  if (arrivalStart > 0) arrivalStart--;
  for (var i = arrivalStart + 1; i < prefix.length; i++) {
    for (var j = 1; j < main.length; j++) {
      if (_intersectsAwayFromBoarding(
        prefix[i - 1],
        prefix[i],
        main[j - 1],
        main[j],
        origin,
      )) {
        return reject('crosses_planned_route');
      }
    }
  }
  final segments = <List<LatLng>>[];
  var current = <LatLng>[];
  // Except for the verified arrival, excise parts within 15 m of the original
  // leg, including repeated roads.
  // A five-metre cell is retained only when its midpoint is farther than
  // 17.5 m: its entire length is then outside the 15 m corridor.
  for (var i = 1; i < prefix.length; i++) {
    final a = prefix[i - 1], b = prefix[i];
    final middle = _lerp(a, b, .5);
    var clear = true;
    for (var j = 1; j < main.length; j++) {
      if (middle.distanceTo(
            _lerp(
              main[j - 1],
              main[j],
              _fraction(middle, main[j - 1], main[j]),
            ),
          ) <=
          17.5) {
        clear = false;
        break;
      }
    }
    if (clear || i > arrivalStart) {
      if (current.isEmpty) current.add(projection.unproject(a));
      current.add(projection.unproject(b));
    } else if (current.isNotEmpty) {
      segments.add(current);
      current = [];
    }
  }
  if (current.isNotEmpty) segments.add(current);
  return segments.isEmpty
      ? reject('empty_approach')
      : TrufiBolRouteApproach(
          segments,
          leg.routeColor,
          attribution: geometry.attribution,
        );
}

// Allow a shared endpoint, but never restore a crossing or a repeated road
// hidden by the corridor. Collinear overlap needs an explicit endpoint check.
bool _intersectsAwayFromBoarding(
  math.Point<double> a,
  math.Point<double> b,
  math.Point<double> c,
  math.Point<double> d,
  math.Point<double> boarding,
) {
  double cross(math.Point<double> u, math.Point<double> v) =>
      u.x * v.y - u.y * v.x;
  final ab = b - a, cd = d - c;
  final denominator = cross(ab, cd);
  if (denominator.abs() > .000000001) {
    final t = cross(c - a, cd) / denominator;
    final u = cross(c - a, ab) / denominator;
    return t >= 0 &&
        t <= 1 &&
        u >= 0 &&
        u <= 1 &&
        _lerp(a, b, t).distanceTo(boarding) > .05;
  }
  for (final point in [a, b, c, d]) {
    if (point.distanceTo(boarding) > .05 &&
        point.distanceTo(_lerp(a, b, _fraction(point, a, b))) < .01 &&
        point.distanceTo(_lerp(c, d, _fraction(point, c, d))) < .01) {
      return true;
    }
  }
  return false;
}

// Discrete Frechet reachability after <=10 m resampling: both polylines must
// progress monotonically within 15 m. This rejects a wrong branch or loop even
// when its endpoints occupy the same crossing.
bool _orderedMatch(List<math.Point<double>> a, List<math.Point<double>> b) {
  var previous = List<bool>.filled(b.length, false);
  for (var i = 0; i < a.length; i++) {
    final row = List<bool>.filled(b.length, false);
    for (var j = 0; j < b.length; j++) {
      row[j] =
          a[i].distanceTo(b[j]) <= 15 &&
          ((i == 0 && j == 0) ||
              previous[j] ||
              (j > 0 && (row[j - 1] || previous[j - 1])));
    }
    previous = row;
  }
  return previous.last;
}

List<math.Point<double>>? _sample(
  List<math.Point<double>> points,
  double step,
) {
  final result = <math.Point<double>>[points.first];
  for (var i = 1; i < points.length; i++) {
    final count = math.max(
      1,
      (points[i - 1].distanceTo(points[i]) / step).ceil(),
    );
    if (result.length + count > 10000) return null;
    for (var n = 1; n <= count; n++) {
      result.add(_lerp(points[i - 1], points[i], n / count));
    }
  }
  return result;
}

double _fraction(
  math.Point<double> p,
  math.Point<double> a,
  math.Point<double> b,
) {
  final d = b - a;
  final squared = d.x * d.x + d.y * d.y;
  return squared == 0
      ? 0
      : (((p.x - a.x) * d.x + (p.y - a.y) * d.y) / squared).clamp(0.0, 1.0);
}

math.Point<double> _lerp(
  math.Point<double> a,
  math.Point<double> b,
  double t,
) => math.Point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);

class _Projection {
  _Projection(this.origin) : scale = math.cos(origin.latitude * math.pi / 180);
  final LatLng origin;
  final double scale;
  math.Point<double> project(LatLng p) => math.Point(
    (p.longitude - origin.longitude) * scale * 111195,
    (p.latitude - origin.latitude) * 111195,
  );
  LatLng unproject(math.Point<double> p) => LatLng(
    origin.latitude + p.y / 111195,
    origin.longitude + p.x / (111195 * scale),
  );
}
