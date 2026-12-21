import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'home_screen_trufibol_config.dart';
import 'departure_v2_cubit.dart';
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

sealed class _TrackingContext {
  const _TrackingContext();
}

final class _AutonomousV1 extends _TrackingContext {
  const _AutonomousV1(this.selection);
  final TrufiBolVehicleSelection selection;
}

final class _ObservedV1 extends _TrackingContext {
  const _ObservedV1(this.selection, this.source);
  final TrufiBolVehicleSelection selection;
  final ItineraryDeparturesCubit source;
}

final class _GpsOnlyV2 extends _TrackingContext {
  const _GpsOnlyV2(this.selection);
  final DepartureV2VehicleSelection selection;
}

class VehicleTrackingCubit extends TrufiBolPollingCubit<DepartureResponse> {
  @override
  bool get refreshAtExpiry => true;
  @override
  bool get invalidateOnPause => true;
  VehicleTrackingCubit(this.config, TrufiBolVehicleSelection selection)
    : _context = _AutonomousV1(selection),
      lastArrival = selection.vehicle,
      lastSeenAt = selection.source.fetchedAt,
      lastExpiresAt = selection.source.expiresAt,
      super(interval: config.pollingInterval, clock: config.clock);

  /// Borrows the host's exact itinerary query. This mode never polls or reads
  /// the repository; closing it only removes the observation subscription.
  VehicleTrackingCubit.fromItinerary(
    this.config,
    TrufiBolVehicleSelection selection,
    ItineraryDeparturesCubit source,
  ) : _context = _ObservedV1(selection, source),
      lastArrival = selection.vehicle,
      lastSeenAt = selection.source.fetchedAt,
      lastExpiresAt = selection.source.expiresAt,
      super(interval: config.pollingInterval, clock: config.clock);

  /// GPS-only tracking for an existing V2 selection. Arrivals remain owned by
  /// DepartureV2Cubit and are never fetched by this session.
  VehicleTrackingCubit.fromV2(
    this.config,
    DepartureV2VehicleSelection selection,
  ) : _context = _GpsOnlyV2(selection),
      lastSeenAt = selection.snapshot.fetchedAt,
      lastExpiresAt = selection.snapshot.expiresAt,
      super(interval: config.pollingInterval, clock: config.clock);

  final _TrackingContext _context;
  TrufiBolVehicleSelection get selection => (switch (_context) {
    _AutonomousV1(:final selection) => selection,
    _ObservedV1(:final selection) => selection,
    _GpsOnlyV2() => null,
  })!;
  StreamSubscription<TrufiBolLoadState<DepartureResponse>>? _sourceSubscription;
  Timer? _observationExpiry;
  bool _observing = false;
  Timer? _gpsTimer;
  Timer? _gpsExpiry;
  bool _gpsActive = false;
  bool _gpsBusy = false;
  bool _gpsPermanentFailure = false;
  DateTime? _gpsNextAt;
  int _gpsGeneration = 0;
  TrufiBolVehiclePosition? _publishedGpsPosition;
  TrufiBolVehiclePosition? gpsPosition;
  TrufiBolException? gpsError;
  DateTime? gpsReceivedAt;
  bool get gpsUnavailable =>
      gpsPosition == null || !gpsPosition!.freshAt(clock());

  void _setGpsActive(bool value) {
    if (!config.gpsTrackingEnabled || isClosed || _gpsActive == value) return;
    _gpsActive = value;
    if (!value) _gpsGeneration++;
    _gpsTimer?.cancel();
    _gpsExpiry?.cancel();
    _publishGps();
    if (value && !_gpsPermanentFailure) {
      final remaining = _gpsNextAt?.difference(clock()) ?? Duration.zero;
      _scheduleGps(remaining.isNegative ? Duration.zero : remaining);
    }
  }

  void _scheduleGps(Duration delay) {
    _gpsTimer?.cancel();
    if (_gpsActive && !isClosed) {
      _gpsTimer = Timer(delay, () => unawaited(_refreshGps()));
    }
  }

  Future<void> _refreshGps() async {
    if (!_gpsActive || _gpsBusy || isClosed) return;
    _gpsBusy = true;
    final generation = _gpsGeneration;
    try {
      final snapshot = await config.repository.getVehiclePositions(
        osm: switch (_context) {
          _GpsOnlyV2(:final selection) => selection.osm,
          _ => selection.line.osm,
        },
        refresh: _context is! _GpsOnlyV2,
      );
      if (!_gpsActive || isClosed || generation != _gpsGeneration) return;
      gpsError = snapshot.refreshError;
      _gpsPermanentFailure = _isPermanentGpsError(gpsError);
      final v2 = switch (_context) {
        _GpsOnlyV2(:final selection) => selection,
        _ => null,
      };
      final direction = v2 == null
          ? switch (selection.line.direction) {
              'outbound' => 0,
              'return' => 1,
              _ => -1,
            }
          : null;
      final plate = normalizeTrufiBolPlate(
        v2?.vehicle.plate ?? selection.vehicle.plate,
      );
      final osm = v2?.osm ?? selection.line.osm;
      final matches = snapshot.data.vehicles
          .where(
            (v) =>
                v.osmRouteId == osm &&
                (direction == null || v.directionId == direction) &&
                normalizeTrufiBolPlate(v.plate) == plate &&
                v.freshAt(clock()),
          )
          .toList();
      if (v2 != null && matches.map((v) => v.directionId).toSet().length > 1) {
        matches.clear();
        gpsPosition = null;
        gpsReceivedAt = null;
      }
      if (matches.isNotEmpty) {
        matches.sort((a, b) => b.timestamp.compareTo(a.timestamp));
        final newest = matches.first;
        if (gpsPosition == null ||
            newest.timestamp.isAfter(gpsPosition!.timestamp)) {
          gpsPosition = newest;
          gpsReceivedAt = clock();
        }
      }
      _publishGps();
    } on TrufiBolException catch (error) {
      if (_gpsActive && !isClosed && generation == _gpsGeneration) {
        gpsError = error;
        _gpsPermanentFailure = _isPermanentGpsError(error);
        _publishGps();
      }
    } finally {
      _gpsBusy = false;
      final retry = gpsError?.retryAt;
      final normalNext = clock().add(const Duration(seconds: 20));
      _gpsNextAt = retry != null && retry.isAfter(normalNext)
          ? retry
          : normalNext;
      if (_gpsActive &&
          !isClosed &&
          generation == _gpsGeneration &&
          !_gpsPermanentFailure) {
        _scheduleGps(_gpsNextAt!.difference(clock()));
      } else if (_gpsActive &&
          !isClosed &&
          generation != _gpsGeneration &&
          !_gpsPermanentFailure) {
        _scheduleGps(
          _context is! _GpsOnlyV2
              ? Duration.zero
              : _gpsNextAt!.difference(clock()),
        );
      }
    }
  }

  bool _isPermanentGpsError(TrufiBolException? error) =>
      error != null &&
      (error.kind == TrufiBolErrorKind.invalidRequest ||
          error.kind == TrufiBolErrorKind.unauthorized ||
          error.kind == TrufiBolErrorKind.notFound);

  void _publishGps() {
    _gpsExpiry?.cancel();
    final position = gpsPosition;
    final visible = _gpsActive && position != null && position.freshAt(clock())
        ? position
        : null;
    if (!identical(visible, _publishedGpsPosition) && !isClosed) {
      _publishedGpsPosition = visible;
      // GPS lives outside the load state; a new state instance notifies listeners.
      emit(state.copyWith());
    }
    if (position != null && _gpsActive && position.freshAt(clock())) {
      final remaining = const Duration(seconds: 90) - position.ageAt(clock());
      _gpsExpiry = Timer(
        remaining + const Duration(milliseconds: 1),
        _publishGps,
      );
    }
  }

  @override
  bool get active => switch (_context) {
    _GpsOnlyV2() => _gpsActive,
    _AutonomousV1() => super.active,
    _ObservedV1() => _observing,
  };

  @override
  void setActive(bool value) {
    if (_context is _GpsOnlyV2) {
      _setGpsActive(value);
      return;
    }
    if (_context is _AutonomousV1) {
      _setGpsActive(value);
      super.setActive(value);
      return;
    }
    final source = (_context as _ObservedV1).source;
    if (isClosed || _observing == value) return;
    _observing = value;
    _setGpsActive(value);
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
        _observe((_context as _ObservedV1).source.state);
      });
    }
  }

  /// Explicit user retry after the conditions behind a permanent GPS error change.
  Future<void> refreshTracking() {
    if (_gpsActive && _gpsPermanentFailure) {
      _gpsPermanentFailure = false;
      _scheduleGps(Duration.zero);
    }
    return refresh();
  }

  @override
  Future<void> refresh() {
    if (_context is _GpsOnlyV2) return Future.value();
    if (_context is _AutonomousV1) return super.refresh();
    if (isClosed || !_observing) return Future.value();
    return (_context as _ObservedV1).source.refresh();
  }

  final HomeScreenTrufiBolConfig config;
  late VehicleArrival lastArrival;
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
    final match = _matchingArrival(snapshot);
    missing = match == null;
    if (match != null) {
      lastArrival = match;
      lastSeenAt = snapshot.fetchedAt;
      lastExpiresAt = snapshot.expiresAt;
    }
  }

  VehicleArrival? _matchingArrival(DataSnapshot<DepartureResponse> snapshot) {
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
    return match;
  }

  @override
  Future<void> close() {
    _observing = false;
    _gpsActive = false;
    _gpsGeneration++;
    _gpsTimer?.cancel();
    _gpsExpiry?.cancel();
    _observationExpiry?.cancel();
    final cancelled = _sourceSubscription?.cancel();
    return super.close().then((_) async => await cancelled);
  }
}
