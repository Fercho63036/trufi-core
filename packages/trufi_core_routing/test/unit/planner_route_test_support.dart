import 'package:trufi_core_planner/trufi_core_planner.dart';

Map<String, Object?> pathFields(RoutingPath p) => {
  'originWalk': p.originWalkDistance,
  'originStop': p.originStop.toJson(),
  'destinationStop': p.destinationStop.toJson(),
  'destinationWalk': p.destinationWalkDistance,
  'transferWalk': p.transferWalkDistance,
  'score': p.score,
  'segments': [
    for (final s in p.segments)
      {
        'route': s.route.toJson(),
        'from': s.fromStop.toJson(),
        'to': s.toStop.toJson(),
        'stops': [for (final stop in s.stops) stop.toJson()],
        'stopCount': s.stopCount,
        'durationUs': s.scheduledDuration?.inMicroseconds,
        'distance': s.transitDistance,
        'fromIdx': s.fromIdx,
        'toIdx': s.toIdx,
        'shape': [
          for (final point in s.shapePoints) [point.latitude, point.longitude],
        ],
        'pattern': {
          'id': s.pattern.id,
          'routeId': s.pattern.routeId,
          'headsign': s.pattern.headsign,
          'shapeId': s.pattern.shapeId,
          'stopIds': s.pattern.stopIds,
          'cumDist': s.pattern.cumDist,
          'arrivalOffsets': s.pattern.arrivalOffsets,
          'departureOffsets': s.pattern.departureOffsets,
          'bbox': [
            s.pattern.minLat,
            s.pattern.minLon,
            s.pattern.maxLat,
            s.pattern.maxLon,
          ],
        },
      },
  ],
};
