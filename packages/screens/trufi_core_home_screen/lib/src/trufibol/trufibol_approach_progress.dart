import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'trufibol_route_approach.dart';

/// Session-local display state. The validated input is never modified.
class TrufiBolApproachProgress {
  TrufiBolApproachProgress(
    this.original, {
    List<LatLng> main = const [],
    this.diagnostics,
  }) : _main = List.unmodifiable(main);

  final TrufiBolRouteApproach original;
  final void Function(Map<String, Object?> event)? diagnostics;
  void _report(Map<String, Object?> event) {
    try {
      diagnostics?.call(Map.unmodifiable(event));
    } catch (_) {}
  }

  final List<LatLng> _main;
  DateTime? _timestamp;
  double? _progress;
  double? _pendingBack;
  int _arrivalCount = 0;
  TrufiBolRouteApproach? _display;
  bool _hidden = false;
  bool _reliable = false;

  TrufiBolRouteApproach? display(TrufiBolVehiclePosition? gps) {
    if (gps == null) {
      if (_reliable) {
        _report({'event': 'restored', 'reason': 'gps_unavailable'});
      }
      _reliable = false;
      _pendingBack = null;
      _arrivalCount = 0;
      return original;
    }
    if (_timestamp != null && !gps.timestamp.isAfter(_timestamp!)) {
      _report({'event': 'discarded', 'reason': 'timestamp_not_new'});
      return _reliable ? (_hidden ? null : _display ?? original) : original;
    }
    _timestamp = gps.timestamp;
    final segments = original.segments;
    if (segments.isEmpty || segments.any((s) => s.length < 2)) return original;
    final origin = segments.last.last;
    if (!_valid(origin) ||
        !_valid(LatLng(gps.lat, gps.lon)) ||
        segments.any((s) => s.any((p) => !_valid(p)))) {
      _reliable = false;
      return original;
    }
    final scale = math.cos(origin.latitude * math.pi / 180);
    math.Point<double> xy(LatLng p) => math.Point(
      (p.longitude - origin.longitude) * scale * 111195,
      (p.latitude - origin.latitude) * 111195,
    );
    final position = xy(LatLng(gps.lat, gps.lon));
    final edges = <_Edge>[];
    var total = 0.0;
    for (var s = 0; s < segments.length; s++) {
      for (var i = 1; i < segments[s].length; i++) {
        final a = xy(segments[s][i - 1]), b = xy(segments[s][i]);
        final length = a.distanceTo(b);
        if (length > 0.001) {
          edges.add(_Edge(s, i, a, b, total, length));
          total += length;
        }
      }
    }
    if (edges.isEmpty) {
      _reliable = false;
      return original;
    }
    final projections = edges.map((e) => e.project(position)).toList();
    final candidates = <_Candidate>[];
    for (var i = 0; i < projections.length; i++) {
      final c = projections[i];
      if (c.distance > 30 ||
          (i > 0 &&
              projections[i - 1].distance < c.distance - 0.000001 &&
              edges[i - 1].segment == edges[i].segment) ||
          (i + 1 < projections.length &&
              projections[i + 1].distance < c.distance - 0.000001 &&
              edges[i + 1].segment == edges[i].segment)) {
        continue;
      }
      if (candidates.isEmpty ||
          (c.offset - candidates.last.offset).abs() > .01) {
        candidates.add(c);
      }
    }
    candidates.sort((a, b) => a.distance.compareTo(b.distance));
    _Candidate? selected = candidates.isEmpty ? null : candidates.first;
    var ambiguous = false;
    if (selected != null) {
      final alternatives = candidates
          .where(
            (c) =>
                (c.offset - selected!.offset).abs() > 20 &&
                c.distance - selected.distance < 10,
          )
          .toList();
      if (alternatives.isNotEmpty) {
        final previous = _progress;
        if (previous == null) {
          ambiguous = true;
          selected = null;
        } else {
          final choices = [selected, ...alternatives]
            ..sort(
              (a, b) => (a.offset - previous).abs().compareTo(
                (b.offset - previous).abs(),
              ),
            );
          selected =
              (choices[1].offset - previous).abs() -
                      (choices[0].offset - previous).abs() >=
                  20
              ? choices[0]
              : null;
          ambiguous = selected == null;
        }
      }
    }
    // A projection on the first part of the planned leg can confirm passage.
    // Require an unambiguous match and forward progress beyond the junction.
    var beyond = false;
    if (_main.length >= 2 && _main.every(_valid)) {
      var offset = 0.0;
      final matches = <_Candidate>[];
      for (var i = 1; i < _main.length && offset < 100; i++) {
        final a = xy(_main[i - 1]), b = xy(_main[i]);
        final length = a.distanceTo(b);
        if (length > .001) {
          final c = _Edge(0, i, a, b, offset, length).project(position);
          if (c.distance <= 15 && c.offset >= 5 && c.offset <= 100) {
            matches.add(c);
          }
          offset += length;
        }
      }
      matches.sort((a, b) => a.distance.compareTo(b.distance));
      beyond =
          !ambiguous &&
          matches.isNotEmpty &&
          !matches
              .skip(1)
              .any(
                (c) =>
                    (c.offset - matches.first.offset).abs() > 20 &&
                    c.distance - matches.first.distance < 10,
              ) &&
          (selected == null ||
              matches.first.distance + 9.5 <= selected.distance);
    }
    final arrived =
        beyond ||
        (selected != null &&
            total - selected.offset < .5 &&
            selected.distance <= 5);
    if (arrived && _progress != null && _progress! >= total - 30) {
      _arrivalCount++;
      if (_arrivalCount >= 2) {
        _report({
          'event': 'arrival_confirmed',
          'timestamp': gps.timestamp.toUtc().toIso8601String(),
          'originalLength': total,
          'remainingLength': 0.0,
        });
        _reliable = true;
        _hidden = true;
        return null;
      }
    } else {
      _arrivalCount = 0;
    }
    if (selected == null) {
      _report({
        'event': 'restored',
        'reason': ambiguous ? 'ambiguous_projection' : 'off_route',
        'timestamp': gps.timestamp.toUtc().toIso8601String(),
        'latitude': gps.lat,
        'longitude': gps.lon,
        'originalLength': total,
      });
      _reliable = false;
      _pendingBack = null;
      return original;
    }
    var progress = selected.offset;
    final previous = _progress;
    var decision = arrived && _arrivalCount > 0
        ? 'arrival_pending'
        : 'progress';
    if (previous != null && progress < previous) {
      if (previous - progress <= 15) {
        decision = 'backward_discarded';
        progress = previous;
        _pendingBack = null;
      } else if (_pendingBack != null &&
          (progress - _pendingBack!).abs() <= 15) {
        decision = 'backward_confirmed';
        _pendingBack = null;
      } else {
        decision = 'backward_pending';
        _pendingBack = progress;
        progress = previous;
      }
    } else {
      _pendingBack = null;
    }
    _progress = progress;
    final projectionEdge = edges.firstWhere(
      (edge) => selected!.offset <= edge.start + edge.length,
      orElse: () => edges.last,
    );
    final fraction =
        ((selected.offset - projectionEdge.start) / projectionEdge.length)
            .clamp(0.0, 1.0);
    final projected =
        projectionEdge.a + (projectionEdge.b - projectionEdge.a) * fraction;
    _report({
      'event': decision,
      'timestamp': gps.timestamp.toUtc().toIso8601String(),
      'latitude': gps.lat,
      'longitude': gps.lon,
      'projectedLatitude': origin.latitude + projected.y / 111195,
      'projectedLongitude': origin.longitude + projected.x / (scale * 111195),
      'distance': selected.distance,
      'segment': projectionEdge.segment,
      'progress': progress,
      'originalLength': total,
      'remainingLength': total - progress,
    });
    _reliable = true;
    _hidden = false;
    final remaining = <List<LatLng>>[];
    int? lastSegment;
    for (final edge in edges) {
      if (edge.start + edge.length <= progress) continue;
      if (lastSegment != edge.segment) {
        remaining.add([]);
        lastSegment = edge.segment;
      }
      final points = remaining.last;
      if (points.isEmpty) {
        final t = ((progress - edge.start) / edge.length).clamp(0.0, 1.0);
        final a = segments[edge.segment][edge.index - 1];
        final b = segments[edge.segment][edge.index];
        points.add(
          LatLng(
            a.latitude + (b.latitude - a.latitude) * t,
            a.longitude + (b.longitude - a.longitude) * t,
          ),
        );
      }
      points.add(segments[edge.segment][edge.index]);
    }
    // Until arrival is confirmed, keep a short terminal piece visible.
    if (remaining.isEmpty) {
      final last = segments.last;
      remaining.add([last[last.length - 2], last.last]);
    }
    _display = TrufiBolRouteApproach(remaining, original.color);
    return _display;
  }
}

bool _valid(LatLng p) =>
    p.latitude.isFinite &&
    p.longitude.isFinite &&
    p.latitude.abs() < 85 &&
    p.longitude.abs() <= 180;

class _Candidate {
  _Candidate(this.offset, this.distance);
  final double offset, distance;
}

class _Edge {
  _Edge(this.segment, this.index, this.a, this.b, this.start, this.length);
  final int segment, index;
  final math.Point<double> a, b;
  final double start, length;
  _Candidate project(math.Point<double> p) {
    final d = b - a;
    final t = (((p.x - a.x) * d.x + (p.y - a.y) * d.y) / (length * length))
        .clamp(0.0, 1.0);
    return _Candidate(
      start + t * length,
      p.distanceTo(math.Point(a.x + t * d.x, a.y + t * d.y)),
    );
  }
}
