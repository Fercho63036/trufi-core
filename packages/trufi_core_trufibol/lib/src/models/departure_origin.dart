import 'json_fields.dart' as f;

/// The query origin, never a vehicle position.
class DepartureOrigin {
  DepartureOrigin({
    required this.lat,
    required this.lon,
    required this.radiusM,
  });

  final double lat;
  final double lon;
  final int radiusM;

  factory DepartureOrigin.fromJson(Map<String, dynamic> json) {
    return DepartureOrigin(
      lat: f.latitude(json),
      lon: f.longitude(json),
      radiusM: f.integer(json, 'radius_m'),
    );
  }
}
