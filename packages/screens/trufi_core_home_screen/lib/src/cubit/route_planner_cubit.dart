import 'package:async/async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;

import '../models/route_planner_state.dart';
import '../repository/home_screen_repository.dart';
import '../repository/home_screen_repository_impl.dart';
import '../services/request_plan_service.dart';

/// Error key emitted when no routes are found (UI resolves to localized string).
const String noRoutesErrorKey = 'no_routes_found';

/// Error key emitted when the routing server could not be reached.
const String networkErrorKey = 'network_error';

/// Error key emitted for any other planning failure; the raw error text is
/// never shown to the rider.
const String genericErrorKey = 'plan_failed';

/// Error key emitted when origin and destination are within
/// [minPlanningDistanceMeters] of each other.
const String tooCloseErrorKey = 'origin_destination_too_close';

/// Below this distance (meters), planning is short-circuited and the user is
/// shown a "too close" message instead of a degenerate routing-engine result.
const double minPlanningDistanceMeters = 100;

// Route equality only considers id and gtfsId, both nullable. Match the
// saved ride to a row in the filtered plan, including its actual path.
routing.Itinerary? _matchSelection(
  List<routing.Itinerary>? rows,
  routing.Itinerary? saved,
) {
  if (saved == null || rows == null || rows.isEmpty) return null;
  final savedLegs = saved.legs.map(_legIdentity).toList();
  routing.Itinerary? match;
  for (final row in rows) {
    if (row.startTime != saved.startTime || row.endTime != saved.endTime) {
      continue;
    }
    if (!listEquals(row.legs.map(_legIdentity).toList(), savedLegs)) {
      continue;
    }
    if (match != null) return rows.first;
    match = row;
  }
  // A previously selected ride may have been removed by the vehicle cap.
  return match ?? rows.first;
}

Object _legIdentity(routing.Leg leg) => (
  leg.mode,
  leg.route?.id,
  leg.route?.gtfsId,
  leg.displayName,
  leg.startTime,
  leg.endTime,
  leg.encodedPoints,
  leg.tripPatternId,
  leg.directionId,
  leg.fromPlace?.stopId,
  leg.toPlace?.stopId,
);

/// Cubit for managing route planning state.
///
/// If [repository] is not provided, uses [HomeScreenRepositoryImpl] by default.
class RoutePlannerCubit extends Cubit<RoutePlannerState> {
  final HomeScreenRepository _repository;
  final RequestPlanService _requestService;

  /// Optional fixed time-of-day used in place of `DateTime.now()` for
  /// routing requests. Threaded down from `AppConfiguration` (see
  /// `routingTimeOverride`). When non-null, every plan request is
  /// resolved against today at this time.
  final TimeOfDay? _routingTimeOverride;

  /// BCP-47 tag of the app's current language, forwarded to the routing
  /// provider so server-produced texts (alerts, street names in
  /// instructions) come back in the rider's language instead of the
  /// server's default (#945). Kept fresh by the home screen on every
  /// dependency change — a Cubit has no BuildContext of its own.
  String? _locale;

  /// Updates the language forwarded with every plan request.
  void updateLocale(String? languageTag) => _locale = languageTag;

  /// Optional GTFS-backed lookup used to enrich [routing.Leg.serviceHours]
  /// after the provider has parsed a plan. OTP REST/GraphQL doesn't
  /// expose calendar+frequencies in a directly usable shape, so this
  /// side-channel lets OTP-backed legs show the same operating-hours
  /// indicator as the local Trufi planner.
  final routing.ServiceHoursLookup? _serviceHoursLookup;

  CancelableOperation<routing.Plan>? _currentFetchOperation;
  int _generation = 0;
  int? _activeGeneration;
  int _fromMutation = 0;
  int _toMutation = 0;
  Future<void> _persistenceTail = Future<void>.value();
  routing.Plan? _persistedPlan;
  routing.Itinerary? _persistedSelection;

  bool _isCurrent(int generation) => !isClosed && generation == _generation;

  int _invalidateRequest() {
    final generation = ++_generation;
    if (_activeGeneration case final previous?) {
      debugPrint(
        'RoutePlanner: replacing generation $previous with $generation',
      );
      _activeGeneration = null;
    }
    final operation = _currentFetchOperation;
    _currentFetchOperation = null;
    if (operation != null) {
      // Cancellation discards the continuation. It does not stop a synchronous
      // planner that is already calculating.
      operation.cancel();
    }
    return generation;
  }

  Future<void> _serializePersistence(Future<void> Function() action) {
    final result = _persistenceTail.then((_) => action());
    _persistenceTail = result.then(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _savePair(
    routing.Plan? plan,
    routing.Itinerary? selection,
  ) async {
    final repository = _repository;
    if (repository is HomeScreenRepositoryImpl) {
      await repository.savePlanAndSelection(plan, selection);
    } else {
      await repository.savePlan(plan);
      await repository.saveSelectedItinerary(selection);
    }
  }

  Future<void> _restoreAcceptedPersistence() =>
      _savePair(_persistedPlan, _persistedSelection);

  RoutePlannerCubit({
    HomeScreenRepository? repository,
    required RequestPlanService requestService,
    TimeOfDay? routingTimeOverride,
    routing.ServiceHoursLookup? serviceHoursLookup,
  }) : _repository = repository ?? HomeScreenRepositoryImpl(),
       _requestService = requestService,
       _routingTimeOverride = routingTimeOverride,
       _serviceHoursLookup = serviceHoursLookup,
       super(const RoutePlannerState());

  /// Returns [plan] with each transit leg's `serviceHours` populated
  /// when the lookup has a record for the leg's route id. Legs that
  /// already have `serviceHours` (e.g. produced by the local Trufi
  /// planner) are left untouched.
  routing.Plan _enrichServiceHours(routing.Plan plan) {
    final lookup = _serviceHoursLookup;
    if (lookup == null) return plan;
    final itineraries = plan.itineraries;
    if (itineraries == null) return plan;
    return plan.copyWith(
      itineraries: itineraries.map((it) {
        final newLegs = it.legs.map((leg) {
          if (leg.serviceHours != null) return leg;
          final routeId = leg.route?.gtfsId;
          if (routeId == null || routeId.isEmpty) return leg;
          final sh = lookup.serviceHoursForRouteId(routeId);
          return sh != null ? leg.copyWith(serviceHours: sh) : leg;
        }).toList();
        return it.copyWith(legs: newLegs);
      }).toList(),
    );
  }

  /// Returns [plan] shaped for the itinerary list (#737). Rides with more
  /// than two vehicles are dropped ([routing.filterMaxTransitLegs],
  /// fail-open) — note that this rewrites `plan.itineraries`, and the
  /// FILTERED list is what gets persisted and what share/deep-link indices
  /// point at. The survivors are then grouped by main bus into
  /// [routing.Plan.groupedItineraries], which never re-ranks and is NOT
  /// serialized — which is why this must also run when restoring a saved
  /// plan.
  routing.Plan _groupPlanItineraries(routing.Plan plan) {
    final itineraries = plan.itineraries;
    if (itineraries == null || itineraries.isEmpty) return plan;
    final capped = routing.filterMaxTransitLegs(itineraries);
    return plan.copyWith(
      itineraries: capped,
      groupedItineraries: routing.groupItineraries(capped),
    );
  }

  /// Initialize and load saved state.
  Future<void> initialize() {
    final generation = _generation;
    return _serializePersistence(() => _restore(generation));
  }

  Future<void> _restore(int generation) async {
    await _repository.initialize();

    final repository = _repository;
    final saved = repository is HomeScreenRepositoryImpl
        ? await repository.readPlanAndSelection()
        : (
            plan: await repository.getPlan(),
            selection: await repository.getSelectedItinerary(),
          );
    final fromPlace = await repository.getFromPlace();
    final toPlace = await repository.getToPlace();
    if (!_isCurrent(generation)) return;

    final plan = saved.plan;
    final shapedPlan = plan != null ? _groupPlanItineraries(plan) : null;
    final selectedItinerary = _matchSelection(
      shapedPlan?.itineraries,
      saved.selection,
    );
    _persistedPlan = shapedPlan;
    _persistedSelection = selectedItinerary;

    emit(
      state.copyWithNullable(
        fromPlace: Optional(fromPlace),
        toPlace: Optional(toPlace),
        plan: Optional(shapedPlan),
        selectedItinerary: Optional(selectedItinerary),
      ),
    );
  }

  /// Set the origin location.
  Future<void> setFromPlace(TrufiLocation fromPlace) async {
    final mutation = ++_fromMutation;
    final changed = state.fromPlace != fromPlace;
    if (changed) _invalidateRequest();
    await _repository.saveFromPlace(fromPlace);
    if (isClosed || mutation != _fromMutation) return;
    emit(
      state.copyWith(fromPlace: fromPlace, isLoading: changed ? false : null),
    );
  }

  /// Set the destination location.
  Future<void> setToPlace(TrufiLocation toPlace) async {
    final mutation = ++_toMutation;
    final changed = state.toPlace != toPlace;
    if (changed) _invalidateRequest();
    await _repository.saveToPlace(toPlace);
    if (isClosed || mutation != _toMutation) return;
    emit(state.copyWith(toPlace: toPlace, isLoading: changed ? false : null));
  }

  /// Reset the origin location.
  Future<void> resetFromPlace() async {
    final mutation = ++_fromMutation;
    _invalidateRequest();
    await _repository.saveFromPlace(null);
    if (!isClosed && mutation == _fromMutation) {
      emit(
        state.copyWithNullable(
          fromPlace: const Optional(null),
          isLoading: false,
        ),
      );
    }
  }

  /// Reset the destination location.
  Future<void> resetToPlace() async {
    final mutation = ++_toMutation;
    _invalidateRequest();
    await _repository.saveToPlace(null);
    if (!isClosed && mutation == _toMutation) {
      emit(
        state.copyWithNullable(toPlace: const Optional(null), isLoading: false),
      );
    }
  }

  /// Clear the current plan and selected itinerary.
  Future<void> clearPlan() async {
    final generation = _invalidateRequest();
    await _serializePersistence(() async {
      await _savePair(null, null);
      _persistedPlan = null;
      _persistedSelection = null;
    });
    if (!_isCurrent(generation)) return;
    emit(
      state.copyWithNullable(
        isLoading: false,
        plan: const Optional(null),
        selectedItinerary: const Optional(null),
        error: const Optional(null),
      ),
    );
  }

  /// Swap origin and destination.
  Future<void> swapLocations() async {
    ++_fromMutation;
    ++_toMutation;
    _invalidateRequest();
    final newFromPlace = state.toPlace;
    final newToPlace = state.fromPlace;

    await _repository.saveFromPlace(newFromPlace);
    await _repository.saveToPlace(newToPlace);

    if (!isClosed) {
      emit(
        state.copyWith(
          fromPlace: newFromPlace,
          toPlace: newToPlace,
          isLoading: false,
        ),
      );
    }
  }

  /// Reset all state.
  Future<void> reset() async {
    ++_fromMutation;
    ++_toMutation;
    final generation = _invalidateRequest();
    await _serializePersistence(() async {
      await _repository.clear();
      _persistedPlan = null;
      _persistedSelection = null;
    });
    if (_isCurrent(generation)) emit(const RoutePlannerState());
  }

  /// Set the time mode (leave now, depart at, arrive by).
  void setTimeMode(TimeMode mode) {
    final changed = state.timeMode != mode;
    if (changed) _invalidateRequest();
    emit(state.copyWith(timeMode: mode, isLoading: changed ? false : null));
  }

  /// Set the departure/arrival date and time.
  void setDateTime(DateTime? dateTime) {
    final changed = state.dateTime != dateTime;
    if (changed) _invalidateRequest();
    emit(
      state.copyWithNullable(
        dateTime: Optional(dateTime),
        isLoading: changed ? false : null,
      ),
    );
  }

  /// Fetch route plan.
  Future<void> fetchPlan({int? selectedItineraryIndex}) async {
    if (state.fromPlace == null || state.toPlace == null) return;

    final generation = _invalidateRequest();
    final from = state.fromPlace!;
    final to = state.toPlace!;
    final locale = _locale;
    final timeMode = state.timeMode;
    final chosenDateTime = state.dateTime;
    _activeGeneration = generation;
    debugPrint('RoutePlanner: starting generation $generation');

    if (from.latLng.distanceTo(to.latLng) < minPlanningDistanceMeters) {
      emit(
        state.copyWithNullable(
          isLoading: false,
          plan: const Optional(null),
          selectedItinerary: const Optional(null),
          error: Optional(tooCloseErrorKey),
        ),
      );
      _activeGeneration = null;
      debugPrint('RoutePlanner: generation $generation too close');
      return;
    }

    emit(
      state.copyWithNullable(
        isLoading: true,
        plan: const Optional(null),
        selectedItinerary: const Optional(null),
        error: const Optional(null),
      ),
    );

    // Compute dateTime and arriveBy from time settings.
    //
    // Two modes:
    //
    // - `routingTimeOverride` set → resolve every request against
    //   today @ override-time, ignoring `state.timeMode/dateTime`.
    //   The picker UI is hidden in this mode, so the user can't
    //   even reach the other branch.
    //
    // - Override not set → honour the user's choice from the
    //   departure-time chip: `leaveNow` uses `DateTime.now()`,
    //   `departAt`/`arriveBy` use the time the user picked
    //   (`state.dateTime`), with `arriveBy` flipping the flag.
    final DateTime now = DateTime.now();
    final DateTime effectiveDateTime;
    final bool arriveBy;

    final override = _routingTimeOverride;
    if (override != null) {
      effectiveDateTime = DateTime(
        now.year,
        now.month,
        now.day,
        override.hour,
        override.minute,
      );
      arriveBy = false;
    } else {
      switch (timeMode) {
        case TimeMode.leaveNow:
          effectiveDateTime = now;
          arriveBy = false;
        case TimeMode.departAt:
          effectiveDateTime = chosenDateTime ?? now;
          arriveBy = false;
        case TimeMode.arriveBy:
          effectiveDateTime = chosenDateTime ?? now;
          arriveBy = true;
      }
    }

    try {
      final operation = CancelableOperation<routing.Plan>.fromFuture(
        _requestService.fetchPlan(
          from: from,
          to: to,
          locale: locale,
          dateTime: effectiveDateTime,
          arriveBy: arriveBy,
        ),
      );
      _currentFetchOperation = operation;

      final rawPlan = await operation.valueOrCancellation();
      if (!_isCurrent(generation)) return;
      _currentFetchOperation = null;

      if (rawPlan == null) {
        emit(state.copyWith(isLoading: false));
        _activeGeneration = null;
        return;
      }

      if (!rawPlan.hasItineraries) {
        emit(state.copyWith(isLoading: false, error: noRoutesErrorKey));
        _activeGeneration = null;
        debugPrint('RoutePlanner: generation $generation has no routes');
        return;
      }

      // Enrich legs with operating hours from the bundled GTFS so OTP
      // 1.5/2.8 plans show the indicator just like the local planner.
      final plan = _groupPlanItineraries(_enrichServiceHours(rawPlan));

      final index = selectedItineraryIndex ?? 0;
      final selectedItinerary =
          plan.itineraries![index < plan.itineraries!.length ? index : 0];

      await _serializePersistence(() async {
        if (!_isCurrent(generation)) return;
        await _savePair(plan, selectedItinerary);
        if (!_isCurrent(generation)) {
          await _restoreAcceptedPersistence();
          return;
        }
        _persistedPlan = plan;
        _persistedSelection = selectedItinerary;
      });
      if (!_isCurrent(generation)) return;

      emit(
        state.copyWith(
          plan: plan,
          selectedItinerary: selectedItinerary,
          isLoading: false,
        ),
      );
      _activeGeneration = null;
      debugPrint('RoutePlanner: generation $generation completed');
    } catch (e) {
      if (!_isCurrent(generation)) return;
      _currentFetchOperation = null;
      emit(
        state.copyWith(
          isLoading: false,
          error:
              e is routing.RoutingNetworkException ||
                  routing.isConnectivityFailure(e)
              ? networkErrorKey
              : genericErrorKey,
        ),
      );
      _activeGeneration = null;
      debugPrint('RoutePlanner: generation $generation failed');
    }
  }

  /// Select an itinerary from the plan.
  Future<void> selectItinerary(routing.Itinerary itinerary) async {
    final generation = _generation;
    if (!_isCurrent(generation) ||
        state.isLoading ||
        !(state.plan?.itineraries?.contains(itinerary) ?? false)) {
      return;
    }
    await _serializePersistence(() async {
      if (!_isCurrent(generation) || state.isLoading) return;
      await _repository.saveSelectedItinerary(itinerary);
      if (!_isCurrent(generation)) {
        await _restoreAcceptedPersistence();
        return;
      }
      _persistedSelection = itinerary;
    });
    if (_isCurrent(generation) && !state.isLoading) {
      emit(state.copyWith(selectedItinerary: itinerary));
    }
  }

  @override
  Future<void> close() async {
    _invalidateRequest();
    return super.close();
  }
}
