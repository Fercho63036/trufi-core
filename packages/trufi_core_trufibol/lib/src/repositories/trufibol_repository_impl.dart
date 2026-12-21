import 'dart:convert';

import '../models/data_snapshot.dart';
import '../models/mailbox_v2.dart';
import 'trufibol_mailbox_repository.dart';
import '../models/gps_geojson.dart';
import '../models/departure_response.dart';
import '../models/departure_v2_response.dart';
import '../models/json_fields.dart' as fields;
import '../models/notices_response.dart';
import '../models/notices_v2_response.dart';
import 'trufibol_notices_v2_repository.dart';
import '../models/trufibol_exception.dart';
import '../models/trufibol_route.dart';
import '../services/departure_v2_parameters.dart';
import '../services/resource_cache.dart';
import '../services/route_catalog_service.dart';
import '../services/trufibol_api_client.dart';
import 'trufibol_departures_v2_repository.dart';
import 'trufibol_repository.dart';

class TrufiBolRepositoryImpl
    implements
        TrufiBolRepository,
        TrufiBolDeparturesV2Repository,
        TrufiBolNoticesV2Repository,
        TrufiBolMailboxRepository {
  TrufiBolRepositoryImpl({required this.client})
    : catalog = RouteCatalogService(client),
      _departuresCache = ResourceCache(
        client.config.clock,
        client.config.cachePolicy.maxEntries,
      ),
      _vehiclesCache = ResourceCache(
        client.config.clock,
        client.config.cachePolicy.maxEntries,
      ),
      _routeGeometriesCache = ResourceCache(
        client.config.clock,
        client.config.cachePolicy.maxEntries,
      ),
      _mailboxCache = ResourceCache(
        client.config.clock,
        client.config.cachePolicy.maxEntries,
      ),
      _noticesCache = ResourceCache(
        client.config.clock,
        client.config.cachePolicy.maxEntries,
      );

  /// Share this client (or its coordinator) between all feature consumers.
  final TrufiBolApiClient client;
  final RouteCatalogService catalog;
  final ResourceCache _departuresCache;
  final ResourceCache _noticesCache;
  final ResourceCache _mailboxCache;
  bool _mailboxSubmitting = false;
  final ResourceCache _vehiclesCache;
  final ResourceCache _routeGeometriesCache;
  String? _credential;
  bool _disposed = false;

  @override
  Future<DataSnapshot<DepartureV2Response>> getDeparturesV2({
    required double lat,
    required double lon,
    required List<int> osm,
    double? fromLat,
    double? fromLon,
    bool refresh = false,
  }) async {
    _checkOpen();
    final params = <String, String>{
      'lat': _coordinate(lat),
      'lon': _coordinate(lon),
      'osm': osm.join(','),
      if (fromLat != null) 'from_lat': _coordinate(fromLat),
      if (fromLon != null) 'from_lon': _coordinate(fromLon),
    };
    validateDepartureV2Parameters(params);
    final requestedOsm = List<int>.of(osm);
    return _privateRead(
      endpoint: TrufiBolEndpoint.departuresV2,
      params: params,
      refresh: refresh,
      parse: (json) {
        final response = DepartureV2Response.fromJson(json);
        if (response.results.length != requestedOsm.length) {
          throw const FormatException('results count does not match request');
        }
        for (var i = 0; i < requestedOsm.length; i++) {
          if (response.results[i].osm != requestedOsm[i]) {
            throw const FormatException('results order does not match request');
          }
        }
        return response;
      },
      ttlFor: (DepartureV2Response data) {
        final advertised = Duration(seconds: data.nextUpdateS);
        final configured = client.config.cachePolicy.departures;
        return advertised > configured ? advertised : configured;
      },
    );
  }

  @override
  Future<DataSnapshot<DepartureResponse>> getDepartures({
    required double lat,
    required double lon,
    int? radius,
    int? osm,
    int? lineId,
    bool refresh = false,
  }) async {
    _checkOpen();
    _coordinates(lat, lon);
    _positiveId(osm);
    _positiveId(lineId);
    final params = <String, String>{
      'lat': _coordinate(lat),
      'lon': _coordinate(lon),
      if (radius != null) 'radius': '${radius.clamp(50, 1000)}',
      if (osm != null) 'osm': '$osm',
      if (osm == null && lineId != null) 'line_id': '$lineId',
    };
    return _privateRead(
      endpoint: TrufiBolEndpoint.departures,
      params: params,
      refresh: refresh,
      parse: DepartureResponse.fromJson,
    );
  }

  @override
  Future<DataSnapshot<TrufiBolGpsSnapshot>> getVehiclePositions({
    required int osm,
    bool refresh = false,
  }) {
    _checkOpen();
    _positiveId(osm);
    return _privateRead(
      endpoint: TrufiBolEndpoint.vehiclesGeoJson,
      params: {'osm': '$osm'},
      refresh: refresh,
      parse: TrufiBolGpsSnapshot.fromJson,
    );
  }

  @override
  Future<DataSnapshot<TrufiBolRouteGeometries>> getRouteGeometries({
    required int osm,
    bool refresh = false,
  }) {
    _checkOpen();
    _positiveId(osm);
    return _privateRead(
      endpoint: TrufiBolEndpoint.routesGeoJson,
      params: {'osm': '$osm'},
      refresh: refresh,
      parse: TrufiBolRouteGeometries.fromJson,
    );
  }

  @override
  Future<DataSnapshot<List<TrufiBolRoute>>> getRoutes({bool refresh = false}) {
    _checkOpen();
    return catalog.getRoutes(refresh: refresh);
  }

  @override
  Future<DataSnapshot<NoticesV2Response>> getNoticesV2({
    required double lat,
    required double lon,
    bool refresh = false,
  }) {
    _checkOpen();
    _coordinates(lat, lon);
    return _privateRead(
      endpoint: TrufiBolEndpoint.noticesV2,
      params: {'lat': _coordinate(lat), 'lon': _coordinate(lon)},
      refresh: false,
      parse: NoticesV2Response.fromJson,
    );
  }

  @override
  Future<DataSnapshot<NoticesResponse>> getNotices({
    int? municipio,
    int? department,
    double? lat,
    double? lon,
    double? radiusKm,
    bool refresh = false,
  }) async {
    _checkOpen();
    _positiveId(municipio);
    _positiveId(department);
    if ((lat == null) != (lon == null)) _invalid();
    if (lat != null && lon != null) _coordinates(lat, lon);
    if (radiusKm != null &&
        (lat == null || !radiusKm.isFinite || radiusKm < 1 || radiusKm > 100)) {
      _invalid();
    }
    final params = <String, String>{
      if (municipio != null) 'municipio': '$municipio',
      if (department != null) 'department': '$department',
      if (lat != null) 'lat': _coordinate(lat),
      if (lon != null) 'lon': _coordinate(lon),
      // Canonicalize the documented default for caching.
      if (lat != null) 'radius_km': '${radiusKm ?? 20.0}',
    };
    return _privateRead(
      endpoint: TrufiBolEndpoint.notices,
      params: params,
      refresh: refresh,
      parse: NoticesResponse.fromJson,
    );
  }

  @override
  Future<DataSnapshot<MailboxTypes>> getMailboxTypes() {
    _checkOpen();
    return _privateRead(
      endpoint: TrufiBolEndpoint.mailboxTypes,
      params: {},
      refresh: false,
      parse: MailboxTypes.fromJson,
    );
  }

  @override
  Future<MailboxReceipt> submitMailbox(MailboxReport report) async {
    _checkOpen();
    if (_mailboxSubmitting) _invalid();
    _mailboxSubmitting = true;
    try {
      final types = await getMailboxTypes();
      _checkOpen();
      if (types.isStaleAt(client.config.clock())) {
        throw types.refreshError ??
            const TrufiBolException(TrufiBolErrorKind.invalidResponse);
      }
      final body = await client.submitMailbox(report, types.data);
      _checkOpen();
      final receipt = MailboxReceipt.fromJson(fields.object(jsonDecode(body)));
      if (receipt.kind != report.kind ||
          (report.kind == 'reclamo' && receipt.type != report.type)) {
        throw const FormatException('kind/type');
      }
      return receipt;
    } on FormatException {
      throw const TrufiBolException(TrufiBolErrorKind.invalidResponse);
    } finally {
      _mailboxSubmitting = false;
    }
  }

  @override
  Future<MailboxTicket> getMailboxTicket(String ticket) async {
    _checkOpen();
    try {
      final body = await client.getMailboxTicket(ticket);
      _checkOpen();
      final result = MailboxTicket.fromJson(fields.object(jsonDecode(body)));
      if (result.ticket != ticket) throw const FormatException('ticket');
      return result;
    } on FormatException {
      throw const TrufiBolException(TrufiBolErrorKind.invalidResponse);
    }
  }

  Future<DataSnapshot<T>> _privateRead<T>({
    required TrufiBolEndpoint endpoint,
    required Map<String, String> params,
    required bool refresh,
    required T Function(Map<String, dynamic>) parse,
    Duration Function(T data)? ttlFor,
  }) async {
    final credential = await client.resolveAuthorization();
    _checkOpen();
    if (_credential != credential) {
      _clearPrivateCache();
      _credential = credential;
    }
    final key = jsonEncode([credential, endpoint.path, params]);
    final policy = _privateReadPolicy(endpoint);
    return policy.cache.read<T>(
      key: key,
      ttl: policy.ttl,
      ttlFor: ttlFor,
      refresh: refresh,
      fetch: () async {
        final body = await client.get(endpoint, params, apiKey: credential);
        return parse(fields.object(jsonDecode(body)));
      },
    );
  }

  ({ResourceCache cache, Duration ttl}) _privateReadPolicy(
    TrufiBolEndpoint endpoint,
  ) => switch (endpoint) {
    TrufiBolEndpoint.departures || TrufiBolEndpoint.departuresV2 => (
      cache: _departuresCache,
      ttl: client.config.cachePolicy.departures,
    ),
    TrufiBolEndpoint.notices => (
      cache: _noticesCache,
      ttl: client.config.cachePolicy.notices,
    ),
    TrufiBolEndpoint.noticesV2 => (
      cache: _noticesCache,
      ttl: const Duration(seconds: 60),
    ),
    TrufiBolEndpoint.vehiclesGeoJson => (
      cache: _vehiclesCache,
      ttl: client.config.cachePolicy.vehicles,
    ),
    TrufiBolEndpoint.routesGeoJson => (
      cache: _routeGeometriesCache,
      ttl: client.config.cachePolicy.routeGeometries,
    ),
    TrufiBolEndpoint.mailboxTypes => (
      cache: _mailboxCache,
      ttl: const Duration(hours: 1),
    ),
    TrufiBolEndpoint.mailboxSubmit || TrufiBolEndpoint.mailboxTicket =>
      throw StateError('Mailbox operation is separate'),
    TrufiBolEndpoint.routes => throw StateError('Public catalog is separate'),
  };

  @override
  void resetAuthorization() {
    _checkOpen();
    _clearPrivateCache();
    _credential = null;
    client.coordinator.resetAuthorization();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _credential = null;
    _clearPrivateCache();
    catalog.clearCache();
    // The client is injected and remains owned by the host.
  }

  void _clearPrivateCache() {
    _departuresCache.clear();
    _noticesCache.clear();
    _mailboxCache.clear();
    _vehiclesCache.clear();
    _routeGeometriesCache.clear();
  }

  void _checkOpen() {
    if (_disposed) throw const TrufiBolException(TrufiBolErrorKind.disposed);
  }

  static Never _invalid() =>
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);

  static String _coordinate(double value) => value == 0 ? '0.0' : '$value';

  static void _positiveId(int? value) {
    if (value != null && (value <= 0 || value > 9007199254740991)) _invalid();
  }

  static void _coordinates(double lat, double lon) {
    if (!lat.isFinite ||
        !lon.isFinite ||
        lat < -90 ||
        lat > 90 ||
        lon < -180 ||
        lon > 180) {
      _invalid();
    }
  }
}
