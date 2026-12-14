import 'json_fields.dart' as f;
import 'departure_origin.dart';
import 'departure_line.dart';

/// Response timestamp is not an individual GPS measurement.
class DepartureResponse {
  DepartureResponse({
    required this.ok,
    required this.time,
    required this.origin,
    required List<DepartureLine> lines,
  }) : lines = List.unmodifiable(lines);

  final bool ok;
  final DateTime time;
  final DepartureOrigin origin;
  final List<DepartureLine> lines;

  factory DepartureResponse.fromJson(Map<String, dynamic> json) {
    f.requireOk(json);
    return DepartureResponse(
      ok: f.boolean(json, 'ok'),
      time: f.timestamp(json, 'time'),
      origin: DepartureOrigin.fromJson(f.object(json['origin'])),
      lines: f.list(json, 'lines', DepartureLine.fromJson),
    );
  }
}
