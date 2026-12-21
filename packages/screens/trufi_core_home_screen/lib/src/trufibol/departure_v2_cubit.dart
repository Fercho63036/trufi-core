import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'departure_v2_preparation.dart';

/// One route and its unmodified batch response, including walk and expiry.
class DepartureV2RouteState {
  const DepartureV2RouteState(this.result, this.snapshot);
  final DepartureV2Result result;
  final DataSnapshot<DepartureV2Response> snapshot;
  bool isStaleAt(DateTime now) => snapshot.isStaleAt(now);
  bool get hasNoVehicles => result.error == null && result.next.isEmpty;
}

class DepartureV2VehicleSelection {
  const DepartureV2VehicleSelection({
    required this.context,
    required this.result,
    required this.vehicle,
    required this.snapshot,
    this.missing = false,
  });

  final DepartureV2RouteContext context;
  final DepartureV2Result result;
  final DepartureV2Vehicle vehicle;
  final DataSnapshot<DepartureV2Response> snapshot;
  final bool missing;
  int get osm => result.osm;
  DepartureV2Point get board => result.board!;
  bool isStaleAt(DateTime now) => snapshot.isStaleAt(now);

  DepartureV2VehicleSelection updated(
    DepartureV2Result nextResult,
    DataSnapshot<DepartureV2Response> nextSnapshot,
  ) {
    final plate = normalizeTrufiBolPlate(vehicle.plate);
    final matches = nextResult.next
        .where((v) => normalizeTrufiBolPlate(v.plate) == plate)
        .toList();
    if (nextResult.error != null ||
        matches.length != 1 ||
        nextResult.board == null) {
      return DepartureV2VehicleSelection(
        context: context,
        result: result,
        vehicle: vehicle,
        snapshot: snapshot,
        missing: true,
      );
    }
    return DepartureV2VehicleSelection(
      context: context,
      result: nextResult,
      vehicle: matches.single,
      snapshot: nextSnapshot,
    );
  }
}

class DepartureV2State {
  DepartureV2State({
    this.loading = false,
    this.preparing = false,
    this.pendingBatches = 0,
    Map<int, DepartureV2RouteState> routes = const {},
    this.error,
    List<int>? errorBatch,
    this.selectedVehicle,
  }) : routes = Map.unmodifiable(routes),
       errorBatch = errorBatch == null ? null : List.unmodifiable(errorBatch);

  final bool loading;
  final bool preparing;
  final int pendingBatches;
  final Map<int, DepartureV2RouteState> routes;
  final TrufiBolException? error;
  final List<int>? errorBatch;
  final DepartureV2VehicleSelection? selectedVehicle;
}

/// The host owns the repository and controls automatic refresh visibility.
class DepartureV2Cubit extends Cubit<DepartureV2State> {
  DepartureV2Cubit({
    required this.preparation,
    required this.repository,
    TrufiBolClock? clock,
  }) : clock = clock ?? DateTime.now,
       super(DepartureV2State());

  final DepartureV2Preparation preparation;
  final TrufiBolDeparturesV2Repository repository;
  final TrufiBolClock clock;
  int _generation = 0;
  Timer? _timer;
  Timer? _refreshTimer;
  bool _automatic = false;
  bool _automaticRunning = false;
  bool _foreground = true;
  bool _needsInitial = false;
  DateTime? _lastAttempt;
  List<Itinerary>? _requestedItineraries;
  LatLng? _requestedOrigin;
  LatLng? _requestedLocation;
  Completer<void>? _waiting;
  List<DepartureV2Batch> _batches = const [];
  List<DepartureV2RouteContext> _contexts = const [];
  List<Itinerary> _itineraries = const [];
  Itinerary? _activeItinerary;

  bool _current(int generation) => !isClosed && generation == _generation;

  void _invalidate() {
    _generation++;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _timer?.cancel();
    _timer = null;
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  void cancel() {
    if (isClosed) return;
    _invalidate();
    _batches = const [];
    _contexts = const [];
    _itineraries = const [];
    _activeItinerary = null;
    _requestedItineraries = null;
    _requestedOrigin = null;
    _lastAttempt = null;
    _needsInitial = false;
    emit(DepartureV2State());
  }

  /// Periodic updates are enabled only while the arrivals panel is visible.
  void setActivity({required bool panelOpen, required bool foreground}) {
    if (isClosed) return;
    final wasForeground = _foreground;
    final wasAutomatic = _automatic;
    _foreground = foreground;
    _automatic = panelOpen && foreground;
    if (!foreground ||
        (!_automatic &&
            (_automaticRunning || (wasAutomatic && state.loading)))) {
      _invalidate();
      _automaticRunning = false;
      if (state.loading) {
        emit(
          DepartureV2State(
            routes: state.routes,
            error: state.error,
            errorBatch: state.errorBatch,
            selectedVehicle: state.selectedVehicle,
          ),
        );
      }
    } else if (!_automatic) {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
    if (foreground &&
        (!wasForeground || (!wasAutomatic && _automatic)) &&
        _needsInitial &&
        _requestedItineraries != null &&
        _batches.isEmpty &&
        _requestedOrigin != null) {
      unawaited(
        select(
          itineraries: _requestedItineraries!,
          origin: _requestedOrigin!,
          userLocation: _requestedLocation,
          activeItinerary: _activeItinerary,
        ),
      );
    } else if (foreground &&
        !wasForeground &&
        _needsInitial &&
        _batches.isNotEmpty) {
      unawaited(_resumeInitial());
    } else {
      _scheduleRefresh();
    }
  }

  Future<void> _resumeInitial() async {
    final generation = _generation;
    await _consume(generation, refresh: false);
    if (_current(generation)) {
      _needsInitial = false;
      _scheduleRefresh();
    }
  }

  DateTime _refreshDue(
    DateTime due,
    Iterable<DepartureV2RouteState> routes,
    TrufiBolException? error,
  ) {
    for (final route in routes) {
      final seconds = route.snapshot.data.nextUpdateS.clamp(15, 2147483647);
      final candidate = route.snapshot.fetchedAt.add(
        Duration(seconds: seconds),
      );
      if (candidate.isAfter(due)) due = candidate;
    }
    if (error?.retryAt case final retryAt?) {
      if (retryAt.isAfter(due)) due = retryAt;
    }
    return due;
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    if (!_automatic ||
        !_foreground ||
        isClosed ||
        state.loading ||
        _batches.isEmpty) {
      return;
    }
    final error = state.error;
    if (error != null && !error.allowsStale) return;
    final due = _refreshDue(
      (_lastAttempt ?? clock()).add(const Duration(seconds: 15)),
      state.routes.values,
      error,
    );
    final delay = due.difference(clock());
    _refreshTimer = Timer(delay.isNegative ? Duration.zero : delay, () async {
      if (!_automatic || !_foreground || isClosed) return;
      _automaticRunning = true;
      final operation = refresh();
      final generation = _generation;
      await operation;
      if (_current(generation)) {
        _automaticRunning = false;
        _scheduleRefresh();
      }
    });
  }

  DepartureV2RouteContext? _contextFor(int osm) {
    for (final context in _contexts) {
      if (context.identity.osm == osm &&
          identical(context.itinerary, _activeItinerary)) {
        return context;
      }
    }
    return null;
  }

  Itinerary? get activeItinerary => _activeItinerary;

  Map<int, DepartureV2RouteState> get activeRoutes => {
    for (final entry in state.routes.entries)
      if (_contextFor(entry.key) != null) entry.key: entry.value,
  };

  void setActiveItinerary(Itinerary itinerary) {
    if (isClosed ||
        identical(_activeItinerary, itinerary) ||
        !_itineraries.any((item) => identical(item, itinerary))) {
      return;
    }
    _activeItinerary = itinerary;
    emit(
      DepartureV2State(
        loading: state.loading,
        preparing: state.preparing,
        pendingBatches: state.pendingBatches,
        routes: state.routes,
        error: state.error,
        errorBatch: state.errorBatch,
      ),
    );
  }

  bool canSelectVehicle(
    DepartureV2RouteState route,
    DepartureV2Vehicle vehicle,
  ) {
    final current = state.routes[route.result.osm];
    final context = _contextFor(route.result.osm);
    final plate = normalizeTrufiBolPlate(vehicle.plate);
    return !isClosed &&
        _activeItinerary != null &&
        identical(context?.itinerary, _activeItinerary) &&
        identical(current, route) &&
        !route.isStaleAt(clock()) &&
        route.result.error == null &&
        route.result.board != null &&
        route.result.next.contains(vehicle) &&
        plate.isNotEmpty &&
        route.result.next
                .where((v) => normalizeTrufiBolPlate(v.plate) == plate)
                .length ==
            1;
  }

  bool selectVehicle(DepartureV2RouteState route, DepartureV2Vehicle vehicle) {
    if (!canSelectVehicle(route, vehicle)) return false;
    emit(
      DepartureV2State(
        loading: state.loading,
        preparing: state.preparing,
        pendingBatches: state.pendingBatches,
        routes: state.routes,
        error: state.error,
        errorBatch: state.errorBatch,
        selectedVehicle: DepartureV2VehicleSelection(
          context: _contextFor(route.result.osm)!,
          result: route.result,
          vehicle: vehicle,
          snapshot: route.snapshot,
        ),
      ),
    );
    return true;
  }

  void clearVehicleSelection() {
    if (isClosed || state.selectedVehicle == null) return;
    emit(
      DepartureV2State(
        loading: state.loading,
        preparing: state.preparing,
        pendingBatches: state.pendingBatches,
        routes: state.routes,
        error: state.error,
        errorBatch: state.errorBatch,
      ),
    );
  }

  Future<void> select({
    required Iterable<Itinerary> itineraries,
    required LatLng origin,
    LatLng? userLocation,
    Itinerary? activeItinerary,
  }) async {
    if (isClosed) return;
    _invalidate();
    final generation = _generation;
    _batches = const [];
    _contexts = const [];
    _itineraries = const [];
    final selected = List<Itinerary>.of(itineraries);
    _needsInitial = true;
    _requestedItineraries = selected;
    _requestedOrigin = origin;
    _requestedLocation = userLocation;
    _itineraries = selected;
    _activeItinerary =
        activeItinerary != null &&
            selected.any((i) => identical(i, activeItinerary))
        ? activeItinerary
        : (selected.length == 1 ? selected.single : null);
    emit(DepartureV2State(loading: true, preparing: true));
    try {
      final batches = await preparation.prepareSelection(
        itineraries: selected,
        origin: origin,
        userLocation: userLocation,
        isCurrent: () => _current(generation),
      );
      if (!_current(generation)) return;
      _batches = batches;
      _contexts = [for (final batch in batches) ...batch.routeContexts];
      if (_foreground) {
        await _consume(generation, refresh: false);
        if (_current(generation)) _needsInitial = false;
      } else {
        emit(DepartureV2State(routes: state.routes));
      }
      if (_current(generation)) _scheduleRefresh();
    } catch (_) {
      if (_current(generation)) {
        emit(
          DepartureV2State(
            error: const TrufiBolException(TrufiBolErrorKind.invalidRequest),
          ),
        );
      }
    }
  }

  /// Explicit refresh; previously received routes remain visible with expiry.
  Future<void> refresh() async {
    if (isClosed || !_foreground || state.loading || _batches.isEmpty) return;
    _invalidate();
    await _consume(_generation, refresh: true);
    _scheduleRefresh();
  }

  Future<bool> _waitUntil(DateTime until, int generation) async {
    final delay = until.difference(clock());
    if (delay <= Duration.zero) return _current(generation);
    final waiting = Completer<void>();
    _waiting = waiting;
    _timer = Timer(delay, waiting.complete);
    await waiting.future;
    if (identical(_waiting, waiting)) {
      _waiting = null;
      _timer = null;
    }
    return _current(generation);
  }

  void _recordResults(
    Map<int, DepartureV2RouteState> routes,
    DataSnapshot<DepartureV2Response> snapshot,
  ) {
    for (final result in snapshot.data.results) {
      routes[result.osm] = DepartureV2RouteState(result, snapshot);
    }
  }

  DepartureV2State _batchFailureState({
    required Map<int, DepartureV2RouteState> routes,
    required int pendingBatches,
    required TrufiBolException error,
    required DepartureV2Batch batch,
  }) => DepartureV2State(
    routes: routes,
    pendingBatches: pendingBatches,
    error: error,
    errorBatch: batch.osm,
    selectedVehicle: state.selectedVehicle,
  );

  Future<void> _consume(int generation, {required bool refresh}) async {
    final routes = Map<int, DepartureV2RouteState>.of(state.routes);
    final batches = _batches;
    for (var i = 0; i < batches.length; i++) {
      if (!_current(generation)) return;
      final batch = batches[i];
      emit(
        DepartureV2State(
          loading: true,
          pendingBatches: batches.length - i,
          routes: routes,
          selectedVehicle: state.selectedVehicle,
        ),
      );
      DataSnapshot<DepartureV2Response> snapshot;
      while (true) {
        try {
          _lastAttempt = clock();
          snapshot = await repository.getDeparturesV2(
            lat: batch.origin.latitude,
            lon: batch.origin.longitude,
            osm: batch.osm,
            fromLat: batch.userLocation?.latitude,
            fromLon: batch.userLocation?.longitude,
            refresh: refresh,
          );
          if (!_current(generation)) return;
          final error = snapshot.refreshError;
          if (error != null) {
            _recordResults(routes, snapshot);
            throw error;
          }
          break;
        } on TrufiBolException catch (error) {
          if (!_current(generation)) return;
          final retryAt = error.retryAt;
          // A local coordinator guard is a wait, not an HTTP retry.
          if (error.kind == TrufiBolErrorKind.rateLimited &&
              error.statusCode == null &&
              retryAt != null &&
              retryAt.isAfter(clock())) {
            if (!await _waitUntil(retryAt, generation)) return;
            continue;
          }
          emit(
            _batchFailureState(
              routes: routes,
              pendingBatches: batches.length - i,
              error: error,
              batch: batch,
            ),
          );
          return;
        } catch (_) {
          if (_current(generation)) {
            emit(
              _batchFailureState(
                routes: routes,
                pendingBatches: batches.length - i,
                error: const TrufiBolException(
                  TrufiBolErrorKind.invalidResponse,
                ),
                batch: batch,
              ),
            );
          }
          return;
        }
      }
      _recordResults(routes, snapshot);
      final selected = state.selectedVehicle;
      final updatedSelection =
          selected != null && batch.osm.contains(selected.osm)
          ? selected.updated(routes[selected.osm]!.result, snapshot)
          : selected;
      emit(
        DepartureV2State(
          loading: i + 1 < batches.length,
          pendingBatches: batches.length - i - 1,
          routes: routes,
          selectedVehicle: updatedSelection,
        ),
      );
      if (i + 1 < batches.length) {
        final seconds = snapshot.data.nextUpdateS < 15
            ? 15
            : snapshot.data.nextUpdateS;
        if (!await _waitUntil(
          snapshot.fetchedAt.add(Duration(seconds: seconds)),
          generation,
        )) {
          return;
        }
      }
    }
    if (batches.isEmpty && _current(generation)) emit(DepartureV2State());
  }

  @override
  Future<void> close() {
    _invalidate();
    return super.close();
  }
}
