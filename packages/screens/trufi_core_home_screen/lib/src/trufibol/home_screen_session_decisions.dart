import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../models/route_planner_state.dart';
import 'departure_v2_cubit.dart';

/// Decisions used by HomeScreen; the screen still owns session side effects.
({
  routing.Itinerary? selected,
  List<routing.Itinerary>? alternatives,
  Object key,
})
resolveHomeTrufiBolItinerary({
  required RoutePlannerState state,
  required Object places,
  required Object? planPlaces,
  required Object? planEngine,
  required Object? matchingEngine,
  required Object? Function() currentEngine,
}) {
  final from = state.fromPlace;
  final to = state.toPlace;
  final matchesPlan =
      places == planPlaces && identical(matchingEngine, planEngine);
  final selected =
      state.isLoading ||
          !matchesPlan ||
          state.plan == null ||
          from == null ||
          to == null ||
          !(state.plan?.itineraries?.contains(state.selectedItinerary) ?? false)
      ? null
      : state.selectedItinerary;
  final group = selected == null
      ? null
      : state.plan?.groupedItineraries
            ?.where((g) => g.alternatives.any((it) => identical(it, selected)))
            .firstOrNull;
  final queryEngine = currentEngine();
  final key = (
    state.plan,
    group ?? selected,
    from?.latitude,
    from?.longitude,
    to?.latitude,
    to?.longitude,
    state.isLoading,
    queryEngine,
  );
  return (selected: selected, alternatives: group?.alternatives, key: key);
}

({DepartureV2Result? route, String? plate}) homeTrufiBolMailboxPrefill(
  DepartureV2Cubit? cubit,
  TrufiBolClock clock,
) {
  final selected = cubit?.state.selectedVehicle;
  final active = cubit?.activeRoutes;
  final validSelection =
      selected != null && !selected.isStaleAt(clock()) && !selected.missing;
  final route = validSelection
      ? selected.result
      : active?.length == 1
      ? active!.values.single.result
      : null;
  return (route: route, plate: validSelection ? selected.vehicle.plate : null);
}
