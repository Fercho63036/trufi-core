import 'package:latlong2/latlong.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

import 'alternatives_preparation.dart';
import 'home_screen_trufibol_config.dart';
import 'itinerary_identity.dart';

class DepartureV2RouteContext {
  const DepartureV2RouteContext({
    required this.itinerary,
    required this.leg,
    required this.identity,
  });

  final Itinerary itinerary;
  final Leg leg;
  final TrufiBolItineraryIdentity identity;
}

/// Ready for TrufiBolConfig.deviceIdProvider; no storage read until invoked.
/// Pass the same service to AlternativesPreparation and other host consumers.
Future<String> Function() trufiBolDeviceIdProvider({
  DeviceIdService? service,
}) => (service ?? SharedPreferencesDeviceIdService()).getDeviceId;

/// A local request description, with no transport, scheduling or GPS access.
class DepartureV2Batch {
  DepartureV2Batch({
    required this.origin,
    this.userLocation,
    required List<int> osm,
    Map<int, DepartureV2RouteContext> contexts = const {},
    List<DepartureV2RouteContext> routeContexts = const [],
  }) : routeContexts = List.unmodifiable(routeContexts),
       osm = List.unmodifiable(osm),
       contexts = Map.unmodifiable(contexts);

  /// The selected start, never substituted with an itinerary boarding point.
  final LatLng origin;
  final LatLng? userLocation;

  /// Validated direction-specific relations in first occurrence order.
  final List<int> osm;
  final Map<int, DepartureV2RouteContext> contexts;
  final List<DepartureV2RouteContext> routeContexts;
}

/// Reuses an explicitly prepared AlternativesPreparation context. Only the
/// first transit leg of each itinerary is eligible for initial arrivals;
/// transfers must not be queried at the selected start.
class DepartureV2Preparation {
  DepartureV2Preparation(this.alternatives);
  final AlternativesPreparation alternatives;

  /// Null means the context is unavailable or was invalidated while resolving.
  /// An empty list means no compatible itinerary. Batches are descriptions only:
  /// the host must explicitly consume them through the existing repository and
  /// shared coordinator, respecting next_update_s and Retry-After between them.
  Future<List<DepartureV2Batch>?> prepare({
    required Iterable<Itinerary> itineraries,
    required LatLng origin,
  }) async {
    if (!validTrufiBolCoordinates(origin.latitude, origin.longitude)) {
      throw ArgumentError.value(origin, 'origin');
    }
    final context = alternatives.context;
    bool isCurrent() =>
        context != null &&
        identical(alternatives.context, context) &&
        alternatives.status == AlternativesPreparationStatus.ready;
    if (!isCurrent()) return null;
    return _resolve(itineraries, origin, context!.userLocation, isCurrent);
  }

  /// Resolves a selection using only caller-supplied coordinates. No location
  /// service, permission request or AlternativesPreparation lifecycle is used.
  Future<List<DepartureV2Batch>> prepareSelection({
    required Iterable<Itinerary> itineraries,
    required LatLng origin,
    LatLng? userLocation,
    bool Function()? isCurrent,
  }) async {
    if (!validTrufiBolCoordinates(origin.latitude, origin.longitude)) {
      throw ArgumentError.value(origin, 'origin');
    }
    if (userLocation != null &&
        !validTrufiBolCoordinates(
          userLocation.latitude,
          userLocation.longitude,
        )) {
      throw ArgumentError.value(userLocation, 'userLocation');
    }
    return await _resolve(
          itineraries,
          origin,
          userLocation,
          isCurrent ?? () => true,
        ) ??
        [];
  }

  Future<List<DepartureV2Batch>?> _resolve(
    Iterable<Itinerary> itineraries,
    LatLng origin,
    LatLng? userLocation,
    bool Function() isCurrent,
  ) async {
    final selected = List<Itinerary>.of(itineraries);
    final ids = <int>{};
    final contexts = <int, DepartureV2RouteContext>{};
    final allContexts = <DepartureV2RouteContext>[];
    for (final itinerary in selected) {
      final index = itinerary.legs.indexWhere((leg) => leg.transitLeg);
      if (index < 0) continue;
      final leg = itinerary.legs[index];
      try {
        final identity = await alternatives.resolver.resolveLeg(leg);
        if (!isCurrent()) return null;
        final osm = identity?.osm;
        if (osm != null && osm > 0 && osm <= 9007199254740991) {
          ids.add(osm);
          final routeContext = DepartureV2RouteContext(
            itinerary: itinerary,
            leg: leg,
            identity: identity!,
          );
          allContexts.add(routeContext);
          contexts.putIfAbsent(osm, () => routeContext);
        }
      } catch (_) {
        // Resolver failures do not invent identities or invalidate other routes.
        if (!isCurrent()) return null;
      }
    }
    if (!isCurrent()) return null;
    final ordered = ids.toList();
    return List.unmodifiable([
      for (var i = 0; i < ordered.length; i += 20)
        DepartureV2Batch(
          origin: origin,
          userLocation: userLocation,
          osm: ordered.sublist(
            i,
            i + 20 < ordered.length ? i + 20 : ordered.length,
          ),
          routeContexts: allContexts
              .where(
                (c) => ordered
                    .sublist(
                      i,
                      i + 20 < ordered.length ? i + 20 : ordered.length,
                    )
                    .contains(c.identity.osm),
              )
              .toList(),
          contexts: {
            for (final osm in ordered.sublist(
              i,
              i + 20 < ordered.length ? i + 20 : ordered.length,
            ))
              osm: contexts[osm]!,
          },
        ),
    ]);
  }
}
