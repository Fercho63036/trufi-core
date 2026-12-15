import 'package:latlong2/latlong.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'home_screen_trufibol_config.dart';
import 'itinerary_identity.dart';
import 'trufibol_polling_cubit.dart';

/// One query for the selected itinerary's first transit leg. The host owns
/// this Cubit, the host application continues to own the shared repository.
class ItineraryDeparturesCubit extends TrufiBolPollingCubit<DepartureResponse> {
  ItineraryDeparturesCubit(this.config)
    : super(interval: config.pollingInterval, clock: config.clock);

  final HomeScreenTrufiBolConfig config;
  @override
  bool get refreshAtExpiry => true;
  Itinerary? itinerary;
  int? legIndex;
  LatLng? boardingPoint;
  TrufiBolItineraryIdentity? identity;
  int _resolution = 0;
  bool _available = false;

  @override
  bool get ready => identity != null && boardingPoint != null;

  void setAvailable(bool value) {
    _available = value;
    setActive(value && ready);
  }

  Future<void> select(Itinerary? value) async {
    final generation = ++_resolution;
    setActive(false);
    itinerary = value;
    identity = null;
    boardingPoint = null;
    legIndex = null;
    resetQuery();
    if (!config.departuresEnabled || value == null) return;
    final index = value.legs.indexWhere((leg) => leg.transitLeg);
    if (index < 0) return;
    final leg = value.legs[index];
    final from = leg.fromPlace;
    if (from == null || !validTrufiBolCoordinates(from.lat, from.lon)) return;
    final resolver = config.effectiveItineraryResolver;
    if (resolver == null) return;
    TrufiBolItineraryIdentity? resolved;
    try {
      resolved = await resolver.resolveLeg(leg);
    } catch (_) {
      return;
    }
    if (isClosed ||
        generation != _resolution ||
        resolved == null ||
        resolved.osm <= 0) {
      return;
    }
    final point = LatLng(from.lat, from.lon);
    // No radius fallback: the request must refer to the planned boarding point.
    final points = resolved.geometry?.points ?? leg.decodedPoints;
    if (!boardingPointOnRoute(point, points)) return;
    identity = resolved;
    boardingPoint = point;
    legIndex = index;
    resetQuery();
    setActive(_available);
  }

  @override
  Future<DataSnapshot<DepartureResponse>> read({required bool refresh}) async {
    final point = boardingPoint!;
    final osm = identity!.osm;
    final snapshot = await config.repository.getDepartures(
      lat: point.latitude,
      lon: point.longitude,
      osm: osm,
      refresh: refresh,
    );
    final data = snapshot.data;
    const distance = Distance();
    final origin = data.origin;
    if (!validTrufiBolCoordinates(origin.lat, origin.lon) ||
        distance(point, LatLng(origin.lat, origin.lon)) > 1) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidResponse);
    }
    final lines = data.lines.where((line) => line.osm == osm).toList();
    if (lines.length > 1 ||
        lines.any(
          (line) =>
              line.stop != null &&
              (!hasTrufiBolBoardingPoint(line) ||
                  distance(point, LatLng(line.stop!.lat, line.stop!.lon)) > 15),
        )) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidResponse);
    }
    return DataSnapshot(
      data: DepartureResponse(
        ok: data.ok,
        time: data.time,
        origin: origin,
        lines: lines,
      ),
      fetchedAt: snapshot.fetchedAt,
      expiresAt: snapshot.expiresAt,
      fromCache: snapshot.fromCache,
      refreshError: snapshot.refreshError,
    );
  }

  @override
  Future<void> close() {
    _resolution++;
    return super.close();
  }
}
