import 'json_fields.dart' as f;
import 'boarding_point.dart';
import 'vehicle_arrival.dart';

/// One direction of a line, identified by its OSM relation.
class DepartureLine {
  DepartureLine({
    required this.osm,
    required this.lineId,
    required this.line,
    required this.lineType,
    required this.dest,
    required this.direction,
    required this.stop,
    required this.etaMin,
    required this.time,
    required List<VehicleArrival> next,
  }) : next = List.unmodifiable(next);

  final int osm;
  final int lineId;
  final String line;
  final String lineType;
  final String dest;
  final String direction;
  final BoardingPoint? stop;
  final int etaMin;
  final String time;
  final List<VehicleArrival> next;

  factory DepartureLine.fromJson(Map<String, dynamic> json) {
    return DepartureLine(
      osm: f.integer(json, 'osm', min: 1),
      lineId: f.integer(json, 'line_id', min: 1),
      line: f.string(json, 'line'),
      lineType: f.string(json, 'line_type'),
      dest: f.string(json, 'dest'),
      direction: f.string(json, 'direction'),
      stop: json['stop'] == null
          ? null
          : BoardingPoint.fromJson(f.object(json['stop'])),
      etaMin: f.integer(json, 'eta_min'),
      time: f.localTime(json, 'time'),
      next: f.list(json, 'next', VehicleArrival.fromJson),
    );
  }
}
