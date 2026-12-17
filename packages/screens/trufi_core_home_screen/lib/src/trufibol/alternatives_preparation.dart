import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

import 'home_screen_trufibol_config.dart';
import 'itinerary_identity.dart';

/// Local preparation only. This class has no transport and is not connected to
/// the production screen until the provider contract has been agreed.
enum AlternativesPreparationStatus {
  paused,
  loading,
  ready,
  routeUnavailable,
  locationUnavailable,
  deviceIdUnavailable,
}

class AlternativesContext {
  const AlternativesContext({
    required this.identity,
    required this.userLocation,
    required this.boardingPoint,
    required this.deviceId,
  });

  final TrufiBolItineraryIdentity identity;
  final LatLng userLocation;
  final LatLng boardingPoint;
  final String deviceId;
}

class AlternativesPreparation extends ChangeNotifier {
  AlternativesPreparation({
    required this.locationService,
    required this.deviceIdService,
    required this.resolver,
  });

  final LocationService locationService;
  final DeviceIdService deviceIdService;
  final TrufiBolItineraryResolver resolver;

  AlternativesPreparationStatus status = AlternativesPreparationStatus.paused;
  AlternativesContext? context;
  LocationPermissionStatus? permission;
  bool _active = false;
  bool _disposed = false;
  int _generation = 0;
  Future<void>? _pending;
  Itinerary? _pendingItinerary;
  LocationResult? _observedPosition;

  /// Resuming starts no GPS tracking, location request, polling, or network IO.
  void resume() {
    if (_disposed || _active) return;
    _active = true;
    _observedPosition = locationService.currentLocation;
    locationService.addListener(_onLocationChanged);
  }

  void pause() {
    if (_disposed || !_active) return;
    _active = false;
    _generation++;
    _pending = null;
    locationService.removeListener(_onLocationChanged);
    context = null;
    status = AlternativesPreparationStatus.paused;
    notifyListeners();
  }

  /// Equivalent concurrent preparations share their work. A different
  /// selection invalidates all earlier results without touching the itinerary.
  Future<void> prepare(Itinerary? itinerary) {
    if (_disposed || !_active) return Future.value();
    if (_pending != null && identical(_pendingItinerary, itinerary)) {
      return _pending!;
    }
    final generation = ++_generation;
    _pendingItinerary = itinerary;
    context = null;
    status = AlternativesPreparationStatus.loading;
    notifyListeners();
    final pending = _prepare(itinerary, generation);
    _pending = pending;
    return pending.whenComplete(() {
      if (identical(_pending, pending)) _pending = null;
    });
  }

  bool _accept(int generation) =>
      !_disposed && _active && generation == _generation;

  Future<void> _prepare(Itinerary? itinerary, int generation) async {
    final index = itinerary?.legs.indexWhere((leg) => leg.transitLeg) ?? -1;
    if (index < 0) {
      return _finish(
        generation,
        AlternativesPreparationStatus.routeUnavailable,
      );
    }
    final leg = itinerary!.legs[index];
    final from = leg.fromPlace;
    if (from == null || !validTrufiBolCoordinates(from.lat, from.lon)) {
      return _finish(
        generation,
        AlternativesPreparationStatus.routeUnavailable,
      );
    }
    TrufiBolItineraryIdentity? identity;
    try {
      identity = await resolver.resolveLeg(leg);
    } catch (_) {
      // An unresolved route must not acquire an invented identity.
    }
    if (!_accept(generation)) return;
    if (identity == null || identity.osm <= 0) {
      return _finish(
        generation,
        AlternativesPreparationStatus.routeUnavailable,
      );
    }
    LocationResult? location;
    try {
      location = await locationService.getCurrentLocation();
    } catch (_) {
      // Permission and location failures remain recoverable.
    }
    if (!_accept(generation)) return;
    permission = locationService.lastPermissionStatus;
    if (permission != LocationPermissionStatus.granted ||
        location == null ||
        !validTrufiBolCoordinates(location.latitude, location.longitude)) {
      return _finish(
        generation,
        AlternativesPreparationStatus.locationUnavailable,
      );
    }
    String id;
    try {
      id = await deviceIdService.getDeviceId();
    } catch (_) {
      return _finish(
        generation,
        AlternativesPreparationStatus.deviceIdUnavailable,
      );
    }
    if (!_accept(generation)) return;
    if (id.isEmpty) {
      return _finish(
        generation,
        AlternativesPreparationStatus.deviceIdUnavailable,
      );
    }
    context = AlternativesContext(
      identity: identity,
      userLocation: LatLng(location.latitude, location.longitude),
      boardingPoint: LatLng(from.lat, from.lon),
      deviceId: id,
    );
    _finish(generation, AlternativesPreparationStatus.ready);
  }

  void _onLocationChanged() {
    if (!_active || _disposed) return;
    final statusNow = locationService.lastPermissionStatus;
    if (statusNow != null && statusNow != LocationPermissionStatus.granted) {
      if (context != null || status == AlternativesPreparationStatus.loading) {
        _generation++;
        _pending = null;
        context = null;
        permission = statusNow;
        status = AlternativesPreparationStatus.locationUnavailable;
        notifyListeners();
      }
      return;
    }
    final position = locationService.currentLocation;
    if (position == null || identical(position, _observedPosition)) return;
    _observedPosition = position;
    // A changed position invalidates any pending preparation and ready context.
    // A caller may explicitly prepare again; no GPS subscription is started.
    _generation++;
    _pending = null;
    context = null;
    status = AlternativesPreparationStatus.locationUnavailable;
    notifyListeners();
  }

  void _finish(int generation, AlternativesPreparationStatus value) {
    if (!_accept(generation)) return;
    status = value;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    if (_active) locationService.removeListener(_onLocationChanged);
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
