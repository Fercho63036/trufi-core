import 'json_fields.dart' as f;

String normalizeTrufiBolPlate(String value) =>
    value.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');

class TrufiBolVehiclePosition {
  const TrufiBolVehiclePosition({
    required this.plate,
    required this.osmRouteId,
    required this.directionId,
    required this.lat,
    required this.lon,
    required this.timestamp,
    required this.ageSeconds,
    this.line,
    this.subline,
    this.from,
    this.to,
    this.operatorName,
    this.speedKmh,
    this.course,
  });
  final String plate;
  final int osmRouteId;
  final int directionId;
  final double lat, lon;
  final DateTime timestamp;
  final int ageSeconds;
  final String? line, subline, from, to, operatorName;
  final double? speedKmh, course;
  bool get simulated => plate.endsWith('SIM');
  Duration ageAt(DateTime now) {
    final elapsed = now.toUtc().difference(timestamp.toUtc());
    final reported = Duration(seconds: ageSeconds);
    return elapsed > reported ? elapsed : reported;
  }

  bool freshAt(DateTime now) => ageAt(now) <= const Duration(seconds: 90);

  factory TrufiBolVehiclePosition.fromJson(Map<String, dynamic> json) {
    final geometry = f.object(json['geometry']);
    if (geometry['type'] != 'Point') {
      throw const FormatException('geometry.type');
    }
    final point = _point(geometry['coordinates']);
    final p = f.object(json['properties']);
    final plate = normalizeTrufiBolPlate(f.string(p, 'plate'));
    if (plate.isEmpty) throw const FormatException('plate');
    final direction = f.integer(p, 'direction_id');
    if (direction > 1) throw const FormatException('direction_id');
    final speed = _optionalNumber(p, 'speed_kmh');
    final course = _optionalNumber(p, 'course');
    if ((speed != null && speed < 0) ||
        (course != null && (course < 0 || course >= 360))) {
      throw const FormatException('motion');
    }
    return TrufiBolVehiclePosition(
      plate: plate,
      osmRouteId: f.integer(p, 'osm_route_id', min: 1),
      directionId: direction,
      lat: point.$2,
      lon: point.$1,
      timestamp: f.timestamp(p, 'timestamp').toUtc(),
      ageSeconds: f.integer(p, 'age_s'),
      line: _optionalString(p, 'line'),
      subline: _optionalString(p, 'subline'),
      from: _optionalString(p, 'from'),
      to: _optionalString(p, 'to'),
      operatorName: _optionalString(p, 'operator'),
      speedKmh: speed,
      course: course,
    );
  }
}

class TrufiBolGpsSnapshot {
  TrufiBolGpsSnapshot({
    required this.generated,
    required List<TrufiBolVehiclePosition> vehicles,
  }) : vehicles = List.unmodifiable(vehicles);
  final DateTime generated;
  final List<TrufiBolVehiclePosition> vehicles;
  factory TrufiBolGpsSnapshot.fromJson(Map<String, dynamic> json) {
    if (json['type'] != 'FeatureCollection') {
      throw const FormatException('type');
    }
    final raw = json['features'];
    if (raw is! List) throw const FormatException('features');
    return TrufiBolGpsSnapshot(
      generated: f.timestamp(json, 'generated').toUtc(),
      vehicles: raw
          .map((e) => TrufiBolVehiclePosition.fromJson(f.object(e)))
          .toList(),
    );
  }
}

class TrufiBolRouteGeometryFeature {
  TrufiBolRouteGeometryFeature({
    required this.osmRouteId,
    required this.directionId,
    required List<(double, double)> points,
    this.line,
    this.name,
    this.subline,
    this.from,
    this.to,
    this.operatorName,
    this.municipioCode,
  }) : points = List.unmodifiable(points);
  final int osmRouteId, directionId;
  final List<(double, double)> points; // (longitude, latitude)
  final String? line, name, subline, from, to, operatorName, municipioCode;
  factory TrufiBolRouteGeometryFeature.fromJson(Map<String, dynamic> json) {
    final geometry = f.object(json['geometry']);
    if (geometry['type'] != 'LineString') {
      throw const FormatException('geometry.type');
    }
    final raw = geometry['coordinates'];
    if (raw is! List || raw.length < 2) {
      throw const FormatException('coordinates');
    }
    final p = f.object(json['properties']);
    final direction = f.integer(p, 'direction_id');
    if (direction > 1) throw const FormatException('direction_id');
    return TrufiBolRouteGeometryFeature(
      osmRouteId: f.integer(p, 'osm_route_id', min: 1),
      directionId: direction,
      points: raw.map(_point).toList(),
      line: _optionalString(p, 'line'),
      name: _optionalString(p, 'name'),
      subline: _optionalString(p, 'subline'),
      from: _optionalString(p, 'from'),
      to: _optionalString(p, 'to'),
      operatorName: _optionalString(p, 'operator'),
      municipioCode: _optionalString(p, 'municipio_code'),
    );
  }
}

class TrufiBolRouteGeometries {
  TrufiBolRouteGeometries({
    required this.attribution,
    required List<TrufiBolRouteGeometryFeature> routes,
  }) : routes = List.unmodifiable(routes);
  final String attribution;
  final List<TrufiBolRouteGeometryFeature> routes;
  factory TrufiBolRouteGeometries.fromJson(Map<String, dynamic> json) {
    if (json['type'] != 'FeatureCollection') {
      throw const FormatException('type');
    }
    final raw = json['features'];
    if (raw is! List) throw const FormatException('features');
    return TrufiBolRouteGeometries(
      attribution: f.string(json, 'attribution'),
      routes: raw
          .map((e) => TrufiBolRouteGeometryFeature.fromJson(f.object(e)))
          .toList(),
    );
  }
}

(double, double) _point(Object? raw) {
  if (raw is! List || raw.length != 2 || raw[0] is! num || raw[1] is! num) {
    throw const FormatException('coordinates');
  }
  final lon = (raw[0] as num).toDouble(), lat = (raw[1] as num).toDouble();
  if (!lon.isFinite || !lat.isFinite || lon.abs() > 180 || lat.abs() > 90) {
    throw const FormatException('coordinates');
  }
  return (lon, lat);
}

String? _optionalString(Map<String, dynamic> p, String key) =>
    p[key] == null ? null : f.string(p, key);
double? _optionalNumber(Map<String, dynamic> p, String key) =>
    p[key] == null ? null : f.number(p, key);
