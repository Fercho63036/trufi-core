import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';

import 'trufibol_client.dart';

/// Returns the verified OSM relation for this GTFS route and direction.
/// Null means that the correspondence has not been verified.
typedef TrufiBolRouteResolver = int? Function(String routeId, int? directionId);

/// ETA adapter for the planner proxy. It does not guess route correspondences.
class TrufiBolEtaProvider implements VehicleEtaProvider {
  TrufiBolEtaProvider({required this.client, required this.resolveRoute});

  final TrufiBolClient client;
  final TrufiBolRouteResolver resolveRoute;

  @override
  Future<VehicleEtaSnapshot> fetchEtas(VehicleEtaRequest request) async {
    final etas = <VehicleEta>[];
    final answers = <VehicleEtaBoarding, VehicleEta?>{};
    final unavailable = <VehicleEtaBoarding>{};
    DateTime? fetchedAt;
    // Support callers that still use the original route-based request.
    final boardings = request.boardings.isNotEmpty
        ? request.boardings
        : request.routeIds.map((routeId) {
            final points = request.boardingPoints;
            final hasPoint =
                points != null &&
                points.keys.any(
                  (id) =>
                      stripGtfsFeedPrefix(id) == stripGtfsFeedPrefix(routeId),
                );
            return VehicleEtaBoarding(
              routeId: routeId,
              position: hasPoint ? request.pointFor(routeId) : null,
              directionId: request.directionFor(routeId),
            );
          }).toSet();
    try {
      for (final boarding in boardings) {
        final point = boarding.position;
        final ambiguousLegacy =
            request.boardings.isEmpty &&
            request.ambiguousRouteIds.any(
              (id) =>
                  stripGtfsFeedPrefix(id) ==
                  stripGtfsFeedPrefix(boarding.routeId),
            );
        final osm = resolveRoute(boarding.routeId, boarding.directionId);
        if (ambiguousLegacy ||
            point == null ||
            !point.latitude.isFinite ||
            !point.longitude.isFinite ||
            point.latitude.abs() > 90 ||
            point.longitude.abs() > 180 ||
            osm == null ||
            osm <= 0) {
          unavailable.add(boarding);
          continue;
        }
        final answer = await client.departures(position: point, osm: osm);
        fetchedAt = answer.time;
        VehicleEta? best;
        for (final line in answer.lines.where((line) => line.osm == osm)) {
          if (line.etaMinutes < 0) continue;
          final eta = VehicleEta(
            routeId: boarding.routeId,
            eta: Duration(minutes: line.etaMinutes),
            timestamp: answer.time,
          );
          if (best == null || eta.eta < best.eta) best = eta;
        }
        answers[boarding] = best;
        if (best != null) etas.add(best);
      }
      return VehicleEtaSnapshot(
        etas: etas,
        etasByBoarding: answers,
        unavailableBoardings: unavailable,
        fetchedAt: fetchedAt ?? DateTime.now(),
        source: 'trufibol',
      );
    } on TrufiBolException catch (error) {
      throw VehicleEtaException(
        'TrufiBol lookup failed',
        statusCode: error.statusCode,
        cause: error,
      );
    }
  }
}
