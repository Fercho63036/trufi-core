import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'home_screen_trufibol_config.dart';
import 'itinerary_departures_cubit.dart';
import 'trufibol_polling_cubit.dart';

/// Immutable session context; these coordinates never follow passenger GPS.
class TrufiBolVehicleSelection {
  TrufiBolVehicleSelection({
    required this.line,
    required this.vehicle,
    required this.source,
    required this.useOriginReference,
    this.plannedBoardingPoint,
  }) {
    if (!source.data.lines.contains(line) ||
        !line.next.contains(vehicle) ||
        (!useOriginReference &&
            plannedBoardingPoint == null &&
            !hasTrufiBolBoardingPoint(line)) ||
        !validTrufiBolCoordinates(lat, lon)) {
      throw ArgumentError(
        'Selection requires a returned vehicle and reference',
      );
    }
  }
  final DepartureLine line;
  final VehicleArrival vehicle;
  final DataSnapshot<DepartureResponse> source;
  final bool useOriginReference;

  /// Validated planner reference, independent of passenger GPS and API stop.
  final LatLng? plannedBoardingPoint;
  double get lat =>
      plannedBoardingPoint?.latitude ??
      (useOriginReference ? source.data.origin.lat : line.stop!.lat);
  double get lon =>
      plannedBoardingPoint?.longitude ??
      (useOriginReference ? source.data.origin.lon : line.stop!.lon);
}

class VehicleTrackingCubit extends TrufiBolPollingCubit<DepartureResponse> {
  VehicleTrackingCubit(this.config, this.selection)
    : _source = null,
      lastArrival = selection.vehicle,
      lastSeenAt = selection.source.fetchedAt,
      lastExpiresAt = selection.source.expiresAt,
      super(interval: config.pollingInterval, clock: config.clock);

  /// Borrows the host's exact itinerary query. This mode never polls or reads
  /// the repository; closing it only removes the observation subscription.
  VehicleTrackingCubit.fromItinerary(
    this.config,
    this.selection,
    ItineraryDeparturesCubit source,
  ) : _source = source,
      lastArrival = selection.vehicle,
      lastSeenAt = selection.source.fetchedAt,
      lastExpiresAt = selection.source.expiresAt,
      super(interval: config.pollingInterval, clock: config.clock);

  final ItineraryDeparturesCubit? _source;
  StreamSubscription<TrufiBolLoadState<DepartureResponse>>? _sourceSubscription;
  Timer? _observationExpiry;
  bool _observing = false;

  @override
  bool get active => _source == null ? super.active : _observing;

  @override
  void setActive(bool value) {
    final source = _source;
    if (source == null) {
      super.setActive(value);
      return;
    }
    if (isClosed || _observing == value) return;
    _observing = value;
    _sourceSubscription?.cancel();
    _observationExpiry?.cancel();
    if (value) {
      _observe(source.state);
      _sourceSubscription = source.stream.listen(_observe);
    }
  }

  void _observe(TrufiBolLoadState<DepartureResponse> state) {
    if (isClosed || !_observing) return;
    final snapshot = state.snapshot;
    if (snapshot != null) received(snapshot);
    emit(
      TrufiBolLoadState(
        snapshot: snapshot ?? selection.source,
        error: state.error,
        loading: state.loading,
        stale: lastArrivalStale,
        attempted: state.attempted,
      ),
    );
    _observationExpiry?.cancel();
    if (!lastArrivalStale) {
      _observationExpiry = Timer(lastExpiresAt.difference(clock()), () {
        _observe(_source!.state);
      });
    }
  }

  @override
  Future<void> refresh() {
    final source = _source;
    if (source == null) return super.refresh();
    if (isClosed || !_observing) return Future.value();
    return source.refresh();
  }

  final HomeScreenTrufiBolConfig config;
  final TrufiBolVehicleSelection selection;
  VehicleArrival lastArrival;
  DateTime lastSeenAt;
  DateTime lastExpiresAt;
  bool missing = false;
  bool get lastArrivalStale => !clock().isBefore(lastExpiresAt);

  @override
  DateTime get presentationExpiresAt => lastExpiresAt;

  @override
  Future<DataSnapshot<DepartureResponse>> read({required bool refresh}) async {
    final snapshot = await config.repository.getDepartures(
      lat: selection.lat,
      lon: selection.lon,
      osm: selection.line.osm,
      refresh: true,
    );
    if (selection.plannedBoardingPoint != null) {
      final origin = snapshot.data.origin;
      if (!validTrufiBolCoordinates(origin.lat, origin.lon) ||
          const Distance()(
                selection.plannedBoardingPoint!,
                LatLng(origin.lat, origin.lon),
              ) >
              1) {
        throw const TrufiBolException(TrufiBolErrorKind.invalidResponse);
      }
    }
    return snapshot;
  }

  @override
  void received(DataSnapshot<DepartureResponse> snapshot) {
    // A stale fallback is never a new observation of the selected plate.
    if (snapshot.refreshError != null) return;
    VehicleArrival? match;
    for (final line in snapshot.data.lines) {
      if (line.osm != selection.line.osm ||
          line.direction != selection.line.direction) {
        continue;
      }
      for (final vehicle in line.next) {
        if (vehicle.plate == selection.vehicle.plate) match = vehicle;
      }
    }
    missing = match == null;
    if (match != null) {
      lastArrival = match;
      lastSeenAt = snapshot.fetchedAt;
      lastExpiresAt = snapshot.expiresAt;
    }
  }

  @override
  Future<void> close() {
    _observing = false;
    _observationExpiry?.cancel();
    final cancelled = _sourceSubscription?.cancel();
    return super.close().then((_) async => await cancelled);
  }
}
