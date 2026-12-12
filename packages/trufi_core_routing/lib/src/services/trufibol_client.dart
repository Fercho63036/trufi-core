import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';

/// Failure from the planner proxy. Never contains an API key or response body.
class TrufiBolException implements Exception {
  const TrufiBolException(this.message, {this.statusCode, this.retryAfter});
  final String message;
  final int? statusCode;
  final Duration? retryAfter;

  @override
  String toString() =>
      'TrufiBolException: $message${statusCode == null ? '' : ' (HTTP $statusCode)'}';
}

class TrufiBolVehicle {
  const TrufiBolVehicle({
    required this.etaMinutes,
    required this.plate,
    required this.time,
    this.reachable,
  });
  final int etaMinutes;
  final String plate;
  final String time;
  final bool? reachable;

  factory TrufiBolVehicle.fromJson(Map<String, dynamic> json) =>
      TrufiBolVehicle(
        etaMinutes: json['eta_min'] as int,
        plate: json['plate'] as String,
        time: json['time'] as String,
        reachable: json['reachable'] as bool?,
      );
}

class TrufiBolBoardingPoint {
  const TrufiBolBoardingPoint({
    required this.position,
    required this.distanceMeters,
    required this.walkMinutes,
    this.bearing,
  });
  final TrufiLatLng position;
  final double distanceMeters;
  final int walkMinutes;
  final String? bearing;

  factory TrufiBolBoardingPoint.fromJson(Map<String, dynamic> json) =>
      TrufiBolBoardingPoint(
        position: TrufiLatLng(
          (json['lat'] as num).toDouble(),
          (json['lon'] as num).toDouble(),
        ),
        distanceMeters: (json['distance_m'] as num).toDouble(),
        walkMinutes: json['walk_min'] as int,
        bearing: json['bearing'] as String?,
      );
}

class TrufiBolLine {
  const TrufiBolLine({
    required this.osm,
    required this.lineId,
    required this.line,
    required this.lineType,
    required this.destination,
    required this.direction,
    required this.etaMinutes,
    required this.time,
    required this.vehicles,
    this.boardingPoint,
  });
  final int osm;
  final int lineId;
  final String line;
  final String lineType;
  final String destination;
  final String direction;
  final int etaMinutes;
  final String time;
  final List<TrufiBolVehicle> vehicles;
  final TrufiBolBoardingPoint? boardingPoint;

  factory TrufiBolLine.fromJson(Map<String, dynamic> json) => TrufiBolLine(
    osm: json['osm'] as int,
    lineId: json['line_id'] as int,
    line: json['line'] as String,
    lineType: json['line_type'] as String,
    destination: json['dest'] as String,
    direction: json['direction'] as String,
    etaMinutes: json['eta_min'] as int,
    time: json['time'] as String,
    vehicles: (json['next'] as List)
        .map((v) => TrufiBolVehicle.fromJson(v as Map<String, dynamic>))
        .toList(growable: false),
    boardingPoint: json['stop'] == null
        ? null
        : TrufiBolBoardingPoint.fromJson(json['stop'] as Map<String, dynamic>),
  );
}

class TrufiBolDepartures {
  const TrufiBolDepartures({required this.time, required this.lines});
  final DateTime time;
  final List<TrufiBolLine> lines;
}

class TrufiBolNotice {
  const TrufiBolNotice({
    required this.id,
    required this.kind,
    required this.title,
    required this.validFrom,
    required this.active,
    required this.authority,
    required this.municipioId,
    required this.municipio,
    required this.departmentId,
    required this.department,
    this.place,
    this.text,
    this.position,
    this.validTo,
  });
  final int id;
  final String kind;
  final String title;
  final String? place;
  final String? text;
  final TrufiLatLng? position;
  final DateTime validFrom;
  final DateTime? validTo;
  final bool active;
  final String authority;
  final int municipioId;
  final String municipio;
  final int departmentId;
  final String department;

  factory TrufiBolNotice.fromJson(Map<String, dynamic> json) {
    final lat = json['lat'] as num?;
    final lon = json['lon'] as num?;
    if ((lat == null) != (lon == null)) {
      throw const FormatException('Incomplete notice coordinates');
    }
    return TrufiBolNotice(
      id: json['id'] as int,
      kind: json['kind'] as String,
      title: json['title'] as String,
      place: json['place'] as String?,
      text: json['text'] as String?,
      position: lat == null
          ? null
          : TrufiLatLng(lat.toDouble(), lon!.toDouble()),
      validFrom: DateTime.parse(json['valid_from'] as String),
      validTo: json['valid_to'] == null
          ? null
          : DateTime.parse(json['valid_to'] as String),
      active: json['active'] as bool,
      authority: json['authority'] as String,
      municipioId: json['municipio_id'] as int,
      municipio: json['municipio'] as String,
      departmentId: json['department_id'] as int,
      department: json['department'] as String,
    );
  }
}

class TrufiBolNotices {
  const TrufiBolNotices({required this.time, required this.notices});
  final DateTime time;
  final List<TrufiBolNotice> notices;
}

/// Client for the planner's passenger proxy; the TrufiBol key stays on server.
/// [baseUrl] points at the planner API root (e.g. https://host/api).
class TrufiBolClient {
  TrufiBolClient({
    required Uri baseUrl,
    http.Client? client,
    DateTime Function()? now,
  }) : _baseUrl = baseUrl,
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _now = now ?? DateTime.now {
    if (!baseUrl.hasAuthority ||
        (baseUrl.scheme != 'http' && baseUrl.scheme != 'https') ||
        baseUrl.hasQuery ||
        baseUrl.hasFragment ||
        baseUrl.userInfo.isNotEmpty) {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'Expected an HTTP(S) API root without credentials, query or fragment',
      );
    }
  }
  final Uri _baseUrl;
  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _now;
  final _pending = <Uri, Future<Map<String, dynamic>>>{};
  final _cache = <Uri, _CachedJson>{};

  Future<TrufiBolDepartures> departures({
    required TrufiLatLng position,
    int? radius,
    int? osm,
    int? lineId,
  }) async {
    final data = await _get('departure', {
      'lat': '${position.latitude}',
      'lon': '${position.longitude}',
      if (radius != null) 'radius': '$radius',
      if (osm != null)
        'osm': '$osm'
      else if (lineId != null)
        'line_id': '$lineId',
    }, const Duration(seconds: 15));
    try {
      return TrufiBolDepartures(
        time: DateTime.parse(data['time'] as String),
        lines: (data['lines'] as List)
            .map((v) => TrufiBolLine.fromJson(v as Map<String, dynamic>))
            .toList(growable: false),
      );
    } catch (_) {
      throw const TrufiBolException('Invalid departures response');
    }
  }

  Future<TrufiBolNotices> notices({
    TrufiLatLng? position,
    double? radiusKm,
    int? municipio,
    int? department,
  }) async {
    final data = await _get('notices', {
      if (position != null) ...{
        'lat': '${position.latitude}',
        'lon': '${position.longitude}',
      },
      if (radiusKm != null) 'radius_km': '$radiusKm',
      if (municipio != null) 'municipio': '$municipio',
      if (department != null) 'department': '$department',
    }, const Duration(seconds: 60));
    try {
      return TrufiBolNotices(
        time: DateTime.parse(data['time'] as String),
        notices: (data['notices'] as List)
            .map((v) => TrufiBolNotice.fromJson(v as Map<String, dynamic>))
            .toList(growable: false),
      );
    } catch (_) {
      throw const TrufiBolException('Invalid notices response');
    }
  }

  Future<Map<String, dynamic>> _get(
    String endpoint,
    Map<String, String> query,
    Duration ttl,
  ) {
    final uri = _baseUrl.replace(
      path:
          '${_baseUrl.path.replaceFirst(RegExp(r'/+$'), '')}/trufibol/$endpoint',
      queryParameters: query,
    );
    final now = _now();
    _cache.removeWhere((_, entry) => !entry.expires.isAfter(now));
    final cached = _cache[uri];
    if (cached != null) {
      if (cached.error != null) return Future.error(cached.error!);
      return Future.value(cached.data!);
    }
    return _pending[uri] ??= _fetch(uri, ttl).whenComplete(() {
      _pending.remove(uri);
    });
  }

  Future<Map<String, dynamic>> _fetch(Uri uri, Duration ttl) async {
    try {
      final request = http.Request('GET', uri)..followRedirects = false;
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        final seconds = int.tryParse(response.headers['retry-after'] ?? '');
        final retry = seconds != null && seconds > 0
            ? Duration(seconds: seconds)
            : null;
        final error = TrufiBolException(
          'Planner request failed',
          statusCode: response.statusCode,
          retryAfter: retry,
        );
        if (response.statusCode == 429 &&
            retry != null &&
            _cache.length < 512) {
          _cache[uri] = _CachedJson(null, _now().add(retry), error);
        }
        throw error;
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic> || decoded['ok'] != true) {
        throw const TrufiBolException('Invalid planner response');
      }
      if (_cache.length < 512) {
        _cache[uri] = _CachedJson(decoded, _now().add(ttl), null);
      }
      return decoded;
    } on TrufiBolException {
      rethrow;
    } catch (_) {
      throw const TrufiBolException('Planner unavailable or invalid response');
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

class _CachedJson {
  _CachedJson(this.data, this.expires, this.error);
  final Map<String, dynamic>? data;
  final DateTime expires;
  final TrufiBolException? error;
}
