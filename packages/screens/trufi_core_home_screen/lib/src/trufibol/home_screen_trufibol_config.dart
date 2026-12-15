import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'trufibol_geometry.dart';
import 'itinerary_identity.dart';

/// Optional presentation configuration. The host owns [repository] and its
/// client; HomeScreen never disposes either. Use the same clock and interval as
/// the data client's TrufiBolConfig when supplying custom values.
class HomeScreenTrufiBolConfig {
  HomeScreenTrufiBolConfig({
    required this.repository,
    this.departuresEnabled = true,
    this.gpsTrackingEnabled = false,
    this.radius = 300,
    this.pollingInterval = const Duration(seconds: 20),
    this.notices,
    this.geometryResolver,
    this.itineraryResolver,
    TrufiBolClock? clock,
  }) : clock = clock ?? DateTime.now {
    if (radius < 50 ||
        radius > 1000 ||
        pollingInterval < const Duration(seconds: 15)) {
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
  final Duration pollingInterval;
  final TrufiBolNoticesConfig? notices;
  final TrufiBolClock clock;
}

/// Presence enables notices independently of arrivals. At least one explicit
/// area filter is required. Coordinates are fixed for this panel session.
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
