import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'trufibol_geometry.dart';
import 'itinerary_identity.dart';

/// Optional presentation configuration. The host owns [repository] and its
/// client; HomeScreen never disposes either. Use the data client's clock when
/// supplying a custom clock.
class HomeScreenTrufiBolConfig {
  HomeScreenTrufiBolConfig({
    required this.repository,
    this.departuresEnabled = true,
    this.gpsTrackingEnabled = false,
    int radius = 300,
    this.pollingInterval = const Duration(seconds: 20),
    this.notices,
    this.geometryResolver,
    this.itineraryResolver,
    this.diagnostics,
    TrufiBolClock? clock,
  }) : radius = radius.clamp(50, 1000),
       clock = clock ?? DateTime.now {
    if (pollingInterval < const Duration(seconds: 15)) {
      throw ArgumentError('Invalid arrivals presentation configuration');
    }
  }

  final TrufiBolRepository repository;

  /// Optional feed-scoped geometry source. The host owns its loaded GTFS.
  final TrufiBolGeometryResolver? geometryResolver;

  /// Explicit feed-scoped identity validation; absent means no itinerary arrivals.
  final TrufiBolItineraryResolver? itineraryResolver;

  TrufiBolItineraryResolver? get effectiveItineraryResolver =>
      itineraryResolver ??
      (geometryResolver is TrufiBolItineraryResolver
          ? geometryResolver as TrufiBolItineraryResolver
          : null);
  final bool departuresEnabled;
  final bool gpsTrackingEnabled;
  final int radius;

  /// Maximum normal wait after an arrivals attempt: a fresh snapshot can cause
  /// an earlier refresh at expiry. Failures retain this delay and Retry-After.
  final Duration pollingInterval;
  final TrufiBolNoticesConfig? notices;
  final TrufiBolClock clock;

  /// Opt-in local diagnostics. Events can contain GPS coordinates; the host
  /// controls their handling and must enable the callback explicitly.
  final void Function(Map<String, Object?> event)? diagnostics;

  void reportDiagnostic(Map<String, Object?> event) {
    try {
      diagnostics?.call(Map.unmodifiable(event));
    } catch (_) {
      // Diagnostics must never affect the passenger session.
    }
  }
}

/// Presence enables notices independently of arrivals. The default constructor
/// retains V1's explicit area filter; [TrufiBolNoticesConfig.v2] enables V2
/// using a valid passenger position or selected origin at query time.
class TrufiBolNoticesConfig {
  TrufiBolNoticesConfig({
    this.municipio,
    this.department,
    this.lat,
    this.lon,
    this.radiusKm,
  }) {
    if ((municipio == null && department == null && lat == null) ||
        (municipio != null &&
            (municipio! <= 0 || municipio! > 9007199254740991)) ||
        (department != null &&
            (department! <= 0 || department! > 9007199254740991)) ||
        ((lat == null) != (lon == null)) ||
        (lat != null && !validTrufiBolCoordinates(lat!, lon!)) ||
        (radiusKm != null &&
            (lat == null ||
                !radiusKm!.isFinite ||
                radiusKm! < 1 ||
                radiusKm! > 100))) {
      throw ArgumentError('Notices require a valid explicit area');
    }
  }

  /// Enables V2 notices without a fixed V1 area filter.
  TrufiBolNoticesConfig.v2()
    : municipio = null,
      department = null,
      lat = null,
      lon = null,
      radiusKm = null;

  final int? municipio;
  final int? department;
  final double? lat;
  final double? lon;
  final double? radiusKm;
}

bool validTrufiBolCoordinates(double lat, double lon) =>
    lat.isFinite &&
    lon.isFinite &&
    lat >= -90 &&
    lat <= 90 &&
    lon >= -180 &&
    lon <= 180;

/// Model constructors are public, so custom repositories are checked as well.
bool hasTrufiBolBoardingPoint(DepartureLine line) {
  final stop = line.stop;
  return stop != null && validTrufiBolCoordinates(stop.lat, stop.lon);
}
