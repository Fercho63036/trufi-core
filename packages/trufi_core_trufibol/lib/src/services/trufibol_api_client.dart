import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/trufibol_config.dart';
import '../models/trufibol_exception.dart';
import '../models/mailbox_v2.dart';
import 'departure_v2_parameters.dart';
import 'trufibol_request_coordinator.dart';

enum TrufiBolEndpoint {
  departures('departure'),
  departuresV2('v2/departure'),
  routes('v1/routes.csv'),
  vehiclesGeoJson('v1/vehicles.geojson'),
  routesGeoJson('v1/routes.geojson'),
  notices('notices'),
  noticesV2('v2/avisos'),
  mailboxTypes('v2/buzon/tipos'),
  mailboxSubmit('v2/buzon'),
  mailboxTicket('v2/buzon');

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
  Future<String>? _deviceId;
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
  }) => _request(endpoint, parameters, apiKey: apiKey);

  Future<String> submitMailbox(MailboxReport report, MailboxTypes types) =>
      _request(
        TrufiBolEndpoint.mailboxSubmit,
        {},
        body: report.toJson(config.clock(), types),
      );

  Future<String> getMailboxTicket(String ticket) =>
      _request(TrufiBolEndpoint.mailboxTicket, {}, ticket: ticket);

  Future<String> _request(
    TrufiBolEndpoint endpoint,
    Map<String, String> parameters, {
    String? apiKey,
    Map<String, Object>? body,
    String? ticket,
  }) async {
    _checkOpen();
    final normalized = _validateAndNormalize(
      endpoint,
      parameters,
      body: body,
      ticket: ticket,
    );
    final encodedBody = body == null ? null : jsonEncode(body);
    if (encodedBody != null &&
        utf8.encode(encodedBody).length > 2 * 1024 * 1024) {
      throw const TrufiBolException(
        TrufiBolErrorKind.invalidRequest,
        statusCode: 413,
      );
    }
    final uri = _buildUri(endpoint, normalized, ticket);
    final mailbox = _isMailbox(endpoint);
    final posting = endpoint == TrufiBolEndpoint.mailboxSubmit;
    final private = endpoint != TrufiBolEndpoint.routes;
    final credential = private ? apiKey ?? await resolveAuthorization() : null;
    if (private &&
        (credential!.length != 43 || !_consumerKey.hasMatch(credential))) {
      throw const TrufiBolException(TrufiBolErrorKind.unauthorized);
    }
    final scope = jsonEncode([
      config.baseUri.toString(),
      credential,
      mailbox ? endpoint.name : endpoint.path,
    ]);
    final guardParams = _guardParameters(endpoint, normalized);
    final sortedKeys = guardParams.keys.toList()..sort();
    final v2 =
        endpoint == TrufiBolEndpoint.departuresV2 ||
        endpoint == TrufiBolEndpoint.noticesV2;
    final deviceId = (v2 || mailbox) && config.deviceIdProvider != null
        ? await _resolveDeviceId()
        : null;
    final query = v2
        ? jsonEncode([config.baseUri.toString(), 'v2-device', deviceId])
        : mailbox
        ? jsonEncode([scope, deviceId])
        : jsonEncode([
            scope,
            {for (final k in sortedKeys) k: guardParams[k]},
          ]);
    return coordinator.run((slot) async {
      _checkOpen();
      coordinator.checkAndRecord(
        query: query,
        endpointScope: scope,
        credential: credential,
        secondaryQuery: endpoint == TrufiBolEndpoint.noticesV2
            ? jsonEncode([config.baseUri.toString(), 'v2-notices', deviceId])
            : null,
        secondaryInterval: endpoint == TrufiBolEndpoint.noticesV2
            ? const Duration(seconds: 60)
            : null,
        mailboxSubmissionScope: posting
            ? jsonEncode([config.baseUri.toString(), deviceId])
            : null,
        mailboxSubmissionLimit: deviceId == null ? 30 : 10,
        minimumInterval: _minimumInterval(endpoint),
      );
      final abort = Completer<void>();
      _aborts.add(abort);
      final request = _buildRequest(
        endpoint,
        uri,
        credential,
        deviceId,
        encodedBody,
        abort,
      );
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
        return _readResponse(
          response,
          endpoint: endpoint,
          posting: posting,
          mailbox: mailbox,
          credential: credential,
          scope: scope,
          query: query,
        );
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

  Map<String, String> _validateAndNormalize(
    TrufiBolEndpoint endpoint,
    Map<String, String> parameters, {
    Map<String, Object>? body,
    String? ticket,
  }) {
    final mailbox = _isMailbox(endpoint);
    final posting = endpoint == TrufiBolEndpoint.mailboxSubmit;
    if (mailbox &&
        (parameters.isNotEmpty ||
            (posting != (body != null)) ||
            (endpoint == TrufiBolEndpoint.mailboxTicket &&
                (ticket == null || !validMailboxTicket(ticket))))) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
    final v2 =
        endpoint == TrufiBolEndpoint.departuresV2 ||
        endpoint == TrufiBolEndpoint.noticesV2;
    if (endpoint == TrufiBolEndpoint.departuresV2) {
      validateDepartureV2Parameters(parameters);
    }
    if (endpoint == TrufiBolEndpoint.noticesV2 &&
        (parameters.length != 2 ||
            !parameters.containsKey('lat') ||
            !parameters.containsKey('lon'))) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
    if (!v2 &&
        parameters.keys.any(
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
    return normalized;
  }

  Uri _buildUri(
    TrufiBolEndpoint endpoint,
    Map<String, String> normalized,
    String? ticket,
  ) {
    final basePath = config.baseUri.path.replaceFirst(RegExp(r'/$'), '');
    final uri = config.baseUri.replace(
      path: '$basePath/${endpoint.path}${ticket == null ? '' : '/$ticket'}',
      queryParameters: normalized.isEmpty ? null : normalized,
    );
    if (uri.toString().length > 2048 ||
        _credentialInUrl.hasMatch(Uri.decodeComponent(uri.toString()))) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
    return uri;
  }

  Map<String, String> _guardParameters(
    TrufiBolEndpoint endpoint,
    Map<String, String> normalized,
  ) {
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
    return guardParams;
  }

  bool _isMailbox(TrufiBolEndpoint endpoint) => const {
    TrufiBolEndpoint.mailboxTypes,
    TrufiBolEndpoint.mailboxSubmit,
    TrufiBolEndpoint.mailboxTicket,
  }.contains(endpoint);

  Duration _minimumInterval(TrufiBolEndpoint endpoint) => switch (endpoint) {
    TrufiBolEndpoint.mailboxTypes => Duration.zero,
    TrufiBolEndpoint.mailboxSubmit ||
    TrufiBolEndpoint.mailboxTicket => Duration.zero,
    TrufiBolEndpoint.departures ||
    TrufiBolEndpoint.departuresV2 ||
    TrufiBolEndpoint.noticesV2 => const Duration(seconds: 15),
    TrufiBolEndpoint.routes => const Duration(seconds: 600),
    TrufiBolEndpoint.vehiclesGeoJson => const Duration(seconds: 10),
    TrufiBolEndpoint.routesGeoJson => const Duration(seconds: 3600),
    TrufiBolEndpoint.notices => const Duration(seconds: 60),
  };

  http.AbortableRequest _buildRequest(
    TrufiBolEndpoint endpoint,
    Uri uri,
    String? credential,
    String? deviceId,
    String? body,
    Completer<void> abort,
  ) {
    final posting = endpoint == TrufiBolEndpoint.mailboxSubmit;
    final request =
        http.AbortableRequest(
            posting ? 'POST' : 'GET',
            uri,
            abortTrigger: abort.future,
          )
          // Avoid forwarding a Consulta key to an unexpected redirect target.
          ..followRedirects = false
          ..headers.addAll({
            'Accept': endpoint == TrufiBolEndpoint.routes
                ? 'text/csv'
                : 'application/json',
            'X-Api-Key': ?credential,
            'X-Device-Id': ?deviceId,
            if (posting) 'Content-Type': 'application/json',
          });
    if (body != null) request.body = body;
    return request;
  }

  String _readResponse(
    http.Response response, {
    required TrufiBolEndpoint endpoint,
    required bool posting,
    required bool mailbox,
    required String? credential,
    required String scope,
    required String query,
  }) {
    final status = response.statusCode;
    if (status != 200 && !(posting && status == 201)) {
      if (status == 401) {
        if (credential != null) coordinator.rejectAuthorization(credential);
        throw TrufiBolException(
          TrufiBolErrorKind.unauthorized,
          statusCode: status,
        );
      }
      if (status == 429) {
        final wait = _retryAfter(response.headers['retry-after']);
        if (mailbox) {
          coordinator.deferQuery(query, wait);
        } else {
          coordinator.rateLimit(wait);
        }
        throw TrufiBolException(
          TrufiBolErrorKind.rateLimited,
          statusCode: status,
          retryAt: config.clock().add(wait),
        );
      }
      final kind = switch (status) {
        400 || 405 || 409 || 413 || 414 => TrufiBolErrorKind.invalidRequest,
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
    if (endpoint == TrufiBolEndpoint.departuresV2) {
      // Also protect direct client callers from polling before the server's
      // advertised update. Full contract parsing belongs to the repository.
      try {
        final decoded = jsonDecode(body);
        final seconds = decoded is Map ? decoded['next_update_s'] : null;
        if (seconds is int && seconds >= 15 && seconds <= 9007199254740991) {
          coordinator.deferQuery(query, Duration(seconds: seconds));
        }
      } on FormatException {
        // Repository parsing reports malformed responses consistently.
      }
    }
    coordinator.success(scope);
    return body;
  }

  Future<String> _resolveDeviceId() async {
    try {
      final id = await (_deviceId ??= Future.sync(config.deviceIdProvider!));
      if (id.trim().isEmpty || id.contains(RegExp(r'[\r\n]'))) {
        throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
      }
      return id;
    } catch (_) {
      _deviceId = null;
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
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
