import 'json_fields.dart' as f;

/// An ETA for a plate, with no GPS coordinates or GPS timestamp.
class VehicleArrival {
  VehicleArrival({
    required this.etaMin,
    required this.plate,
    required this.time,
    required this.reachable,
  });

  final int etaMin;
  final String plate;
  final String time;
  final bool? reachable;

  factory VehicleArrival.fromJson(Map<String, dynamic> json) {
    return VehicleArrival(
      etaMin: f.integer(json, 'eta_min'),
      plate: f.string(json, 'plate'),
      time: f.localTime(json, 'time'),
      reachable: json['reachable'] == null
          ? null
          : f.boolean(json, 'reachable'),
    );
  }
}
