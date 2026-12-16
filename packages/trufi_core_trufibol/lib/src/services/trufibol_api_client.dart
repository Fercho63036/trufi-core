import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/trufibol_config.dart';
import '../models/trufibol_exception.dart';
import 'trufibol_request_coordinator.dart';

enum TrufiBolEndpoint {
  departures('departure'),
  routes('v1/routes.csv'),
  vehiclesGeoJson('v1/vehicles.geojson'),
  routesGeoJson('v1/routes.geojson'),
  notices('notices');

  const TrufiBolEndpoint(this.path);
  final String path;
}

class TrufiBolApiClient {
  static final _consumerKey = RegExp(r'^tt_[0-9a-fA-F]{40}$');
  static final _credentialInUrl = RegExp(
    r'(?:tt|tb)_[0-9a-fA-F]{40}',
    caseSensitive: false,
  );
  TrufiBolApiClient({
    required this.config,
    http.Client? httpClient,
    TrufiBolRequestCoordinator? coordinator,
  }) : _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       coordinator =
           coordinator ?? TrufiBolRequestCoordinator(clock: config.clock);

  final TrufiBolConfig config;
  final TrufiBolRequestCoordinator coordinator;
  final http.Client _http;
  final bool _ownsClient;
  bool _disposed = false;
  final Set<Completer<void>> _aborts = {};

  Future<String> resolveAuthorization() async {
    _checkOpen();
    final String key;
    try {
      key = await config.authorizationProvider();
    } catch (_) {
      throw const TrufiBolException(TrufiBolErrorKind.unauthorized);
    }
    if (key.length != 43 || !_consumerKey.hasMatch(key)) {
      throw const TrufiBolException(TrufiBolErrorKind.unauthorized);
    }
    _checkOpen();
    coordinator.checkAuthorization(key);
    return key;
  }

  /// Low-level GET for documented endpoints only. Prefer the repository for
  /// validated parameters, typed data, caching and request coalescing.
  Future<String> get(
    TrufiBolEndpoint endpoint,
    Map<String, String> parameters, {
    String? apiKey,
  }) async {
    _checkOpen();
    if (parameters.keys.any(
      (key) => !const {
        'lat',
        'lon',
        'radius',
        'osm',
        'line_id',
        'municipio',
        'department',
        'radius_km',
      }.contains(key),
    )) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
    if (endpoint == TrufiBolEndpoint.notices &&
        parameters.keys.any(
          (key) => !const {
            'municipio',
            'department',
            'lat',
            'lon',
            'radius_km',
          }.contains(key),
        )) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
    final normalized = Map<String, String>.from(parameters);
    if (endpoint == TrufiBolEndpoint.departures ||
        normalized.containsKey('lat') ||
        normalized.containsKey('lon')) {
      final lat = double.tryParse(normalized['lat'] ?? '');
      final lon = double.tryParse(normalized['lon'] ?? '');
      if (lat == null ||
          lon == null ||
          !lat.isFinite ||
          !lon.isFinite ||
          lat < -90 ||
          lat > 90 ||
          lon < -180 ||
          lon > 180) {
        throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
      }
    }
    if (endpoint == TrufiBolEndpoint.departures &&
        normalized.containsKey('radius')) {
      final radius = int.tryParse(normalized['radius']!);
      if (radius == null) {
        throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
      }
      normalized['radius'] = '${radius.clamp(50, 1000)}';
    }
    final basePath = config.baseUri.path.replaceFirst(RegExp(r'/$'), '');
    final uri = config.baseUri.replace(
      path: '$basePath/${endpoint.path}',
      queryParameters: normalized.isEmpty ? null : normalized,
    );
    if (uri.toString().length > 2048 ||
        _credentialInUrl.hasMatch(Uri.decodeComponent(uri.toString()))) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
    final private = endpoint != TrufiBolEndpoint.routes;
    final credential = private ? apiKey ?? await resolveAuthorization() : null;
    if (private &&
        (credential!.length != 43 || !_consumerKey.hasMatch(credential))) {
      throw const TrufiBolException(TrufiBolErrorKind.unauthorized);
    }
    final scope = jsonEncode([
      config.baseUri.toString(),
      credential,
      endpoint.path,
    ]);
    final guardParams = Map<String, String>.from(normalized);
    if (endpoint == TrufiBolEndpoint.departures) {
      for (final key in ['lat', 'lon']) {
        final value = double.tryParse(guardParams[key] ?? '');
        if (value == null || !value.isFinite) {
          throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
        }
        guardParams[key] = value.toStringAsFixed(4);
      }
      if (guardParams.containsKey('osm')) guardParams.remove('line_id');
    }
    final sortedKeys = guardParams.keys.toList()..sort();
    final query = jsonEncode([
      scope,
      {for (final k in sortedKeys) k: guardParams[k]},
    ]);
    return coordinator.run((slot) async {
      _checkOpen();
      coordinator.checkAndRecord(
        query: query,
        endpointScope: scope,
        credential: credential,
        minimumInterval: switch (endpoint) {
          TrufiBolEndpoint.departures => const Duration(seconds: 15),
          TrufiBolEndpoint.routes => const Duration(seconds: 600),
          TrufiBolEndpoint.vehiclesGeoJson => const Duration(seconds: 10),
          TrufiBolEndpoint.routesGeoJson => const Duration(seconds: 3600),
          TrufiBolEndpoint.notices => const Duration(seconds: 60),
        },
      );
      final abort = Completer<void>();
      _aborts.add(abort);
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: abort.future)
            // Avoid forwarding a Consulta key to an unexpected redirect target.
            ..followRedirects = false
            ..headers.addAll({
              'Accept': endpoint == TrufiBolEndpoint.routes
                  ? 'text/csv'
                  : 'application/json',
              'X-Api-Key': ?credential,
            });
      try {
        final pending = _http.send(request).then(http.Response.fromStream);
        slot.holdUntil(pending);
        final response = await pending.timeout(
          config.timeout,
          onTimeout: () {
            if (!abort.isCompleted) abort.complete();
            throw TimeoutException('TrufiBol request timeout');
          },
        );
        _checkOpen();
        final status = response.statusCode;
        if (status != 200) {
          if (status == 401) {
            if (credential != null) coordinator.rejectAuthorization(credential);
            throw TrufiBolException(
              TrufiBolErrorKind.unauthorized,
              statusCode: status,
            );
          }
          if (status == 429) {
            final wait = _retryAfter(response.headers['retry-after']);
            coordinator.rateLimit(wait);
            throw TrufiBolException(
              TrufiBolErrorKind.rateLimited,
              statusCode: status,
              retryAt: config.clock().add(wait),
            );
          }
          final kind = switch (status) {
            400 || 405 || 414 => TrufiBolErrorKind.invalidRequest,
            404 => TrufiBolErrorKind.notFound,
            >= 500 => TrufiBolErrorKind.server,
            _ => TrufiBolErrorKind.invalidResponse,
          };
          throw TrufiBolException(
            kind,
            statusCode: status,
            retryAt: kind == TrufiBolErrorKind.server
                ? coordinator.fail(scope, kind)
                : null,
          );
        }
        final body = utf8.decode(response.bodyBytes);
        coordinator.success(scope);
        return body;
      } on TrufiBolException {
        rethrow;
      } on TimeoutException {
        throw TrufiBolException(
          TrufiBolErrorKind.timeout,
          retryAt: coordinator.fail(scope, TrufiBolErrorKind.timeout),
        );
      } on FormatException {
        throw const TrufiBolException(TrufiBolErrorKind.invalidResponse);
      } catch (_) {
        if (_disposed) {
          throw const TrufiBolException(TrufiBolErrorKind.disposed);
        }
        throw TrufiBolException(
          TrufiBolErrorKind.network,
          retryAt: coordinator.fail(scope, TrufiBolErrorKind.network),
        );
      } finally {
        _aborts.remove(abort);
      }
    });
  }

  Duration _retryAfter(String? value) {
    final seconds = int.tryParse(value ?? '');
    if (seconds != null && seconds >= 0) return Duration(seconds: seconds);
    // IMF-fixdate, without dart:io so this data layer also compiles for web.
    final match = RegExp(
      r'^\w{3}, (\d{2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
    ).firstMatch(value ?? '');
    if (match != null) {
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      final month = months.indexOf(match[2]!);
      if (month >= 0) {
        final date = DateTime.utc(
          int.parse(match[3]!),
          month + 1,
          int.parse(match[1]!),
          int.parse(match[4]!),
          int.parse(match[5]!),
          int.parse(match[6]!),
        );
        final wait = date.difference(config.clock());
        return wait.isNegative ? Duration.zero : wait;
      }
    }
    return const Duration(seconds: 60);
  }

  void _checkOpen() {
    if (_disposed) throw const TrufiBolException(TrufiBolErrorKind.disposed);
  }

  /// Injected clients remain owned by the caller. Pending requests are aborted.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final abort in _aborts) {
      if (!abort.isCompleted) abort.complete();
    }
    if (_ownsClient) _http.close();
  }
}
