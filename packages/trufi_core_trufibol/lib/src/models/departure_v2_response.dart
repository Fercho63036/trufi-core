import 'json_fields.dart' as f;

/// Selected departure point or route boarding point; never a GPS measurement.
class DepartureV2Point {
  const DepartureV2Point({
    required this.lat,
    required this.lon,
    this.distanceM,
  });
  final double lat;
  final double lon;
  final double? distanceM;

  factory DepartureV2Point.fromJson(
    Map<String, dynamic> json, {
    bool board = false,
  }) {
    final distance = board ? f.number(json, 'distance_m') : null;
    if (distance != null && distance < 0) {
      throw const FormatException('distance_m');
    }
    return DepartureV2Point(
      lat: f.latitude(json),
      lon: f.longitude(json),
      distanceM: distance,
    );
  }
}

class DepartureV2Walk {
  const DepartureV2Walk({required this.distanceM, required this.walkMin});
  final double distanceM;
  final double walkMin;
  factory DepartureV2Walk.fromJson(Map<String, dynamic> json) {
    final distance = f.number(json, 'distance_m');
    final minutes = f.number(json, 'walk_min');
    if (distance < 0 || minutes < 0) throw const FormatException('walk');
    return DepartureV2Walk(distanceM: distance, walkMin: minutes);
  }
}

class DepartureV2Vehicle {
  const DepartureV2Vehicle({
    required this.plate,
    required this.etaMin,
    required this.etaTime,
    required this.distanceM,
    this.leaveInMin,
    this.reachable,
  });
  final String plate;
  final double etaMin;
  final String etaTime;
  final double distanceM;
  final double? leaveInMin;
  final bool? reachable;
  factory DepartureV2Vehicle.fromJson(Map<String, dynamic> json) {
    final eta = f.number(json, 'eta_min');
    final distance = f.number(json, 'distance_m');
    if (eta < 0 || eta > 90 || distance < 0) {
      throw const FormatException('next');
    }
    return DepartureV2Vehicle(
      plate: f.string(json, 'plate'),
      etaMin: eta,
      etaTime: f.localTime(json, 'eta_time'),
      distanceM: distance,
      leaveInMin: json['leave_in_min'] == null
          ? null
          : f.number(json, 'leave_in_min'),
      reachable: json['reachable'] == null
          ? null
          : f.boolean(json, 'reachable'),
    );
  }
}

/// A failed OSM entry remains in results, without fabricated route metadata.
class DepartureV2Result {
  DepartureV2Result({
    required this.osm,
    this.error,
    this.line,
    this.ramal,
    this.from,
    this.to,
    this.board,
    List<DepartureV2Vehicle> next = const [],
  }) : next = List.unmodifiable(next);
  final int osm;
  final String? error;
  final String? line;
  final String? ramal;
  final String? from;
  final String? to;
  final DepartureV2Point? board;
  final List<DepartureV2Vehicle> next;
  factory DepartureV2Result.fromJson(Map<String, dynamic> json) {
    final osm = f.integer(json, 'osm', min: 1);
    if (json.containsKey('error')) {
      final error = f.string(json, 'error');
      if (error != 'unknown_osm') throw const FormatException('error');
      return DepartureV2Result(osm: osm, error: error);
    }
    final next = f.list(json, 'next', DepartureV2Vehicle.fromJson);
    if (next.length > 2) throw const FormatException('next');
    return DepartureV2Result(
      osm: osm,
      line: f.string(json, 'line'),
      ramal: f.string(json, 'ramal'),
      from: f.string(json, 'from'),
      to: f.string(json, 'to'),
      board: DepartureV2Point.fromJson(f.object(json['board']), board: true),
      next: next,
    );
  }
}

class DepartureV2Response {
  DepartureV2Response({
    required this.time,
    required this.origin,
    required this.nextUpdateS,
    required List<DepartureV2Result> results,
    this.walk,
  }) : results = List.unmodifiable(results);
  final DateTime time;
  final DepartureV2Point origin;
  final int nextUpdateS;
  final List<DepartureV2Result> results;
  final DepartureV2Walk? walk;
  factory DepartureV2Response.fromJson(Map<String, dynamic> json) {
    f.requireOk(json);
    return DepartureV2Response(
      time: f.timestamp(json, 'time'),
      origin: DepartureV2Point.fromJson(f.object(json['origin'])),
      nextUpdateS: f.integer(json, 'next_update_s', min: 1),
      results: f.list(json, 'results', DepartureV2Result.fromJson),
      walk: json['walk'] == null
          ? null
          : DepartureV2Walk.fromJson(f.object(json['walk'])),
    );
  }
}
