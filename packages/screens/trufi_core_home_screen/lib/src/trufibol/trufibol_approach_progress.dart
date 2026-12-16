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
  double? _evidenceProgress;
  DateTime? _progressTimestamp;
  double? _pendingBack;
  DateTime? _pendingBackTimestamp;
  int _arrivalCount = 0;
  DateTime? _arrivalTimestamp;
  TrufiBolRouteApproach? _display;
  bool _hidden = false;
  bool _reliable = false;

  void _invalidate() {
    _reliable = false;
    _hidden = false;
    _pendingBack = null;
    _arrivalCount = 0;
    _arrivalTimestamp = null;
    _evidenceProgress = null;
    _progressTimestamp = null;
  }

  TrufiBolRouteApproach? display(
    TrufiBolVehiclePosition? gps, {
    DateTime? now,
  }) {
    final clock = now ?? gps?.timestamp;
    if (_pendingBack != null &&
        _pendingBackTimestamp != null &&
        clock != null &&
        clock.difference(_pendingBackTimestamp!) >
            const Duration(seconds: 90)) {
      _pendingBack = null;
      _pendingBackTimestamp = null;
    }
    if (_progressTimestamp != null &&
        clock != null &&
        clock.difference(_progressTimestamp!) > const Duration(seconds: 90)) {
      _invalidate();
    }
    if (_arrivalTimestamp != null &&
        clock != null &&
        clock.difference(_arrivalTimestamp!) > const Duration(seconds: 90)) {
      _arrivalCount = 0;
      _arrivalTimestamp = null;
    }
    if (gps == null) {
      if (_reliable) {
        _report({'event': 'restored', 'reason': 'gps_unavailable'});
      }
      _reliable = false;
      _hidden = false;
      _pendingBack = null;
      _arrivalCount = 0;
      _arrivalTimestamp = null;
      _evidenceProgress = null;
      _progressTimestamp = null;
      return original;
    }
    if (clock != null &&
        clock.difference(gps.timestamp) > const Duration(seconds: 90) &&
        (_timestamp == null || !gps.timestamp.isBefore(_timestamp!))) {
      _timestamp = gps.timestamp;
      _invalidate();
      return original;
    }
    if (_timestamp != null && !gps.timestamp.isAfter(_timestamp!)) {
      _report({'event': 'discarded', 'reason': 'timestamp_not_new'});
      return _reliable ? (_hidden ? null : _display ?? original) : original;
    }
    _timestamp = gps.timestamp;
    final segments = original.segments;
    if (segments.isEmpty || segments.any((s) => s.length < 2)) {
      _invalidate();
      return original;
    }
    final origin = segments.last.last;
    if (!_valid(origin) ||
        !_valid(LatLng(gps.lat, gps.lon)) ||
        segments.any((s) => s.any((p) => !_valid(p)))) {
      _invalidate();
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
      _invalidate();
      return original;
    }
    final projections = edges.map((e) => e.project(position)).toList();
    Map<String, Object?> projectionDiagnostic(List<_Edge> path) {
      if (path.isEmpty) return const {};
      var bestEdge = path.first;
      var best = bestEdge.project(position);
      for (final edge in path.skip(1)) {
        final candidate = edge.project(position);
        if (candidate.distance < best.distance) {
          best = candidate;
          bestEdge = edge;
        }
      }
      final t = ((best.offset - bestEdge.start) / bestEdge.length).clamp(
        0.0,
        1.0,
      );
      final point = bestEdge.a + (bestEdge.b - bestEdge.a) * t;
      return {
        'distance': best.distance,
        'offset': best.offset,
        'segment': bestEdge.segment,
        'edge': bestEdge.index,
        'projectedLatitude': origin.latitude + point.y / 111195,
        'projectedLongitude': origin.longitude + point.x / (scale * 111195),
      };
    }

    Map<String, Object?> evidence() {
      if (diagnostics == null) return const {};
      final mainEdges = <_Edge>[];
      var offset = 0.0;
      if (_main.every(_valid)) {
        for (var i = 1; i < _main.length; i++) {
          final a = xy(_main[i - 1]), b = xy(_main[i]);
          final length = a.distanceTo(b);
          if (length > .001) {
            mainEdges.add(_Edge(0, i, a, b, offset, length));
            offset += length;
          }
        }
      }
      return {
        'approachProjection': projectionDiagnostic(edges),
        'mainProjection': projectionDiagnostic(mainEdges),
        'confirmedProgress': _progress,
        'evidenceProgress': _evidenceProgress,
        'progressTimestamp': _progressTimestamp?.toUtc().toIso8601String(),
        'arrivalObservations': _arrivalCount,
        'arrivalHidden': _hidden,
        'lengthGeometry': 'validated_approach',
        'lengthMethod': 'local_equirectangular_unrounded',
      };
    }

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
        final previous = _evidenceProgress;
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
    if (arrived &&
        _evidenceProgress != null &&
        _evidenceProgress! >= total - 30 &&
        _progressTimestamp != null &&
        (now ?? gps.timestamp).difference(_progressTimestamp!) <=
            const Duration(seconds: 90)) {
      _arrivalCount++;
      _arrivalTimestamp ??= gps.timestamp;
      if (_arrivalCount >= 2) {
        _reliable = true;
        _hidden = true;
        _report({
          'event': 'arrival_confirmed',
          'timestamp': gps.timestamp.toUtc().toIso8601String(),
          'originalLength': total,
          'remainingLength': 0.0,
          ...evidence(),
        });
        return null;
      }
    } else {
      _arrivalCount = 0;
      _arrivalTimestamp = null;
    }
    if (selected == null) {
      _reliable = false;
      _hidden = false;
      if (!beyond) {
        _evidenceProgress = null;
        _progressTimestamp = null;
        _arrivalCount = 0;
        _arrivalTimestamp = null;
      }
      _report({
        'event': 'restored',
        'reason': ambiguous ? 'ambiguous_projection' : 'off_route',
        'timestamp': gps.timestamp.toUtc().toIso8601String(),
        'latitude': gps.lat,
        'longitude': gps.lon,
        'originalLength': total,
        'beyondBoardingCandidate': beyond,
        ...evidence(),
      });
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
        _pendingBackTimestamp = gps.timestamp;
        progress = previous;
      }
    } else {
      _pendingBack = null;
    }
    _progress = progress;
    if (decision != 'backward_pending') {
      _evidenceProgress = selected.offset;
      _progressTimestamp = gps.timestamp;
    }
    final projectionEdge = edges.firstWhere(
      (edge) => selected!.offset <= edge.start + edge.length,
      orElse: () => edges.last,
    );
    final fraction =
        ((selected.offset - projectionEdge.start) / projectionEdge.length)
            .clamp(0.0, 1.0);
    final projected =
        projectionEdge.a + (projectionEdge.b - projectionEdge.a) * fraction;
    _reliable = true;
    _hidden = false;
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
      'beyondBoardingCandidate': beyond,
      ...evidence(),
    });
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
    _display = TrufiBolRouteApproach(
      remaining,
      original.color,
      attribution: original.attribution,
    );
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
