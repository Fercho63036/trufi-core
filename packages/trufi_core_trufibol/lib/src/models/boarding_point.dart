import 'json_fields.dart' as f;

/// Nearest boarding point. Distance is straight-line, not a walking route.
class BoardingPoint {
  BoardingPoint({
    required this.lat,
    required this.lon,
    required this.distanceM,
    required this.bearing,
    required this.walkMin,
  });

  final double lat;
  final double lon;
  final double distanceM;
  final String? bearing;
  final double walkMin;

  factory BoardingPoint.fromJson(Map<String, dynamic> json) {
    if (f.number(json, 'distance_m') < 0 || f.number(json, 'walk_min') < 0) {
      throw const FormatException('boarding point');
    }
    return BoardingPoint(
      lat: f.latitude(json),
      lon: f.longitude(json),
      distanceM: f.number(json, 'distance_m'),
      bearing: json['bearing'] == null ? null : f.string(json, 'bearing'),
      walkMin: f.number(json, 'walk_min'),
    );
  }
}
