import 'dart:async';

typedef TrufiBolAuthorizationProvider = FutureOr<String> Function();
typedef TrufiBolClock = DateTime Function();

class TrufiBolCachePolicy {
  TrufiBolCachePolicy({
    this.departures = const Duration(seconds: 15),
    this.routes = const Duration(seconds: 600),
    this.notices = const Duration(seconds: 60),
    this.vehicles = const Duration(seconds: 15),
    this.routeGeometries = const Duration(hours: 1),
    this.maxEntries = 128,
  }) {
    if (departures < const Duration(seconds: 15) ||
        routes < const Duration(seconds: 600) ||
        notices < const Duration(seconds: 60) ||
        vehicles < const Duration(seconds: 15) ||
        routeGeometries < const Duration(hours: 1) ||
        maxEntries < 1) {
      throw ArgumentError('Cache policy is below the service minimum');
    }
  }

  final Duration departures;
  final Duration routes;
  final Duration notices;
  final Duration vehicles;
  final Duration routeGeometries;
  final int maxEntries;
}

class TrufiBolConfig {
  TrufiBolConfig({
    required this.authorizationProvider,
    this.deviceIdProvider,
    Uri? baseUri,
    this.timeout = const Duration(seconds: 15),
    TrufiBolClock? clock,
    TrufiBolCachePolicy? cachePolicy,
    this.pollingInterval = const Duration(seconds: 20),
    bool allowInsecureHttpForLocalTesting = false,
  }) : baseUri = baseUri ?? Uri.https('api.trufibol.com'),
       clock = clock ?? DateTime.now,
       cachePolicy = cachePolicy ?? TrufiBolCachePolicy() {
    if (!this.baseUri.hasAuthority ||
        (this.baseUri.scheme != 'https' &&
            !(this.baseUri.scheme == 'http' &&
                allowInsecureHttpForLocalTesting &&
                !const bool.fromEnvironment('dart.vm.product'))) ||
        this.baseUri.userInfo.isNotEmpty ||
        this.baseUri.hasQuery ||
        this.baseUri.hasFragment ||
        timeout <= Duration.zero ||
        pollingInterval < const Duration(seconds: 15)) {
      throw ArgumentError('Invalid TrufiBol configuration');
    }
  }

  final Uri baseUri;
  final TrufiBolAuthorizationProvider authorizationProvider;

  /// Optional installation-persistent random ID supplied by the host.
  /// Reuse the host DeviceIdService; never use coordinates or personal data.
  final FutureOr<String> Function()? deviceIdProvider;
  final Duration timeout;
  final TrufiBolClock clock;
  final TrufiBolCachePolicy cachePolicy;

  /// Advice for future controllers. No timer or polling is started here.
  final Duration pollingInterval;
}
