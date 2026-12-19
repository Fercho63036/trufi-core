import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_base_widgets/trufi_core_base_widgets.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

import '../../l10n/home_screen_localizations.dart';
import 'home_screen_trufibol_config.dart';
import 'itinerary_departures_cubit.dart';
import 'itinerary_arrivals.dart';
import 'departure_v2_cubit.dart';
import 'itinerary_arrivals_v2.dart';
import 'nearby_departures_cubit.dart';
import 'nearby_departures_panel.dart';
import 'notices_v2_cubit.dart';
import 'notices_v2_panel.dart';
import 'trufibol_layers.dart';
import 'trufibol_geometry.dart';
import 'trufibol_route_approach.dart';
import 'trufibol_approach_progress.dart';
import 'trufibol_v2_approach.dart';
import 'trufibol_polling_cubit.dart';
import 'vehicle_tracking_cubit.dart';
import 'vehicle_tracking_panel.dart';

/// Session content hosted over HomeScreen’s existing map.
/// With onClose supplied, uses the native persistent TrufiBottomSheet.
class TrufiBolPanel extends StatefulWidget {
  const TrufiBolPanel({
    super.key,
    required this.config,
    required this.locationService,
    required this.onLayersChanged,
    required this.onPassengerLocation,
    required this.onFocus,
    this.initialNotices = false,
    this.noticesOrigin,
    this.itineraryDepartures,
    this.itineraryDeparturesV2,
    this.noticesOnly = false,
    this.hostAlive,
    this.onClose,
    this.onMailbox,
    this.onTripCompleted,
    this.onHeightChanged,
    this.onV2RouteDisplayChanged,
  });
  final HomeScreenTrufiBolConfig config;
  final LocationService locationService;
  final ValueChanged<List<TrufiLayer>> onLayersChanged;
  final void Function(DepartureV2VehicleSelection?, TrufiBolV2RouteDisplay?)?
  onV2RouteDisplayChanged;
  final ValueChanged<LocationResult> onPassengerLocation;
  final ValueChanged<LatLng> onFocus;
  final LatLng? noticesOrigin;
  final bool initialNotices;
  final ItineraryDeparturesCubit? itineraryDepartures;
  final DepartureV2Cubit? itineraryDeparturesV2;
  final bool noticesOnly;
  final VoidCallback? onClose;
  final VoidCallback? onMailbox;
  final ValueChanged<DepartureV2VehicleSelection>? onTripCompleted;
  final ValueChanged<double>? onHeightChanged;
  final ValueListenable<bool>? hostAlive;

  @override
  State<TrufiBolPanel> createState() => _TrufiBolPanelState();
}

class _TrufiBolPanelState extends State<TrufiBolPanel>
    with WidgetsBindingObserver {
  late final NearbyDeparturesCubit _nearby;
  late final TrufiBolNoticesV2Cubit _notices;
  VehicleTrackingCubit? _tracking;
  DepartureV2VehicleSelection? _trackedV2;
  StreamSubscription<TrufiBolLoadState<DepartureResponse>>? _trackingSub;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  late bool _showNotices;
  final _sheetController = DraggableScrollableController();
  TrufiBolRouteApproach? _approach;
  TrufiBolV2RouteDisplay? _v2RouteDisplay;
  TrufiBolApproachProgress? _approachProgress;
  int _geometryGeneration = 0;
  final Map<int, String> _variantLabels = {};
  bool _catalogRequested = false;
  bool _routeVisible = false;
  bool _foreground = true;
  bool _authorizationRequired = false;
  bool _locating = false;
  bool _locationFailed = false;
  LocationPermissionStatus? _permission;
  int _locationGeneration = 0;
  ModalRoute<dynamic>? _panelRoute;
  bool get _visible =>
      _routeVisible && _foreground && (widget.hostAlive?.value ?? true);

  @override
  void initState() {
    super.initState();
    _showNotices =
        widget.noticesOnly ||
        widget.initialNotices ||
        !widget.config.departuresEnabled;
    _nearby = NearbyDeparturesCubit(widget.config);
    _notices = TrufiBolNoticesV2Cubit(
      widget.config,
      updatePoint: _refreshNoticesPoint,
    );
    widget.locationService.addListener(_updateNoticesPoint);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    widget.hostAlive?.addListener(_hostChanged);
    _subscriptions.add(_nearby.stream.listen(_changed));
    final itinerary = widget.itineraryDepartures;
    if (itinerary != null) {
      _authorizationRequired = itinerary.state.authorizationRequired;
      _subscriptions.add(itinerary.stream.listen(_changed));
    }
    if (widget.itineraryDeparturesV2 case final v2?) {
      _subscriptions.add(
        v2.stream.listen((_) {
          if (!mounted) return;
          _syncV2Tracking();
          setState(() {});
          _publishLayers();
        }),
      );
    }
    _subscriptions.add(_notices.stream.listen(_changed));
    _syncV2Tracking();
  }

  static const _noticeFixLifetime = Duration(seconds: 120);
  LatLng? _noticePoint;
  bool _noticeUsesGps = false;
  bool _noticeUsedGps = false;
  LocationPermissionStatus? _noticePermission;
  Future<void>? _noticePermissionCheck;
  Future<LocationResult?>? _noticeLocationRequest;
  int? _noticeRequestGeneration;
  LocationResult? _noticeRenewedFix;
  int _noticeActivityGeneration = 0;
  Timer? _noticeFixExpiry;

  Future<void> _refreshNoticesPoint() async {
    final generation = _noticeActivityGeneration;
    final service = widget.locationService;
    await (_noticePermissionCheck ??= _checkNoticesPermission());
    if (!_acceptNoticeActivity(generation, service)) return;
    _updateNoticesPoint(force: true);
    if (_noticePermission != LocationPermissionStatus.granted ||
        service.lastPermissionStatus != LocationPermissionStatus.granted ||
        _validNoticeFix(_latestNoticeFix(service))) {
      return;
    }
    if (_noticeLocationRequest == null) {
      _noticeRequestGeneration = generation;
      _noticeLocationRequest = _requestNoticeLocation(service);
    }
    final request = _noticeLocationRequest!;
    final requestGeneration = _noticeRequestGeneration;
    LocationResult? fix;
    try {
      fix = await request.timeout(const Duration(seconds: 15));
    } catch (_) {
      return;
    }
    if (requestGeneration != generation ||
        !_acceptNoticeActivity(generation, service) ||
        service.lastPermissionStatus != LocationPermissionStatus.granted ||
        !_validNoticeFix(fix)) {
      return;
    }
    _noticeRenewedFix = fix;
    _updateNoticesPoint(force: true);
  }

  bool _acceptNoticeActivity(int generation, LocationService service) =>
      mounted &&
      _notices.active &&
      generation == _noticeActivityGeneration &&
      identical(service, widget.locationService);

  Future<LocationResult?> _requestNoticeLocation(LocationService service) {
    late final Future<LocationResult?> request;
    request = (() async {
      try {
        return await service.getCurrentLocation(
          timeout: const Duration(seconds: 15),
        );
      } catch (_) {
        return null;
      } finally {
        if (identical(_noticeLocationRequest, request)) {
          _noticeLocationRequest = null;
          _noticeRequestGeneration = null;
        }
      }
    })();
    return request;
  }

  bool _validNoticeFix(LocationResult? fix) {
    final timestamp = fix?.timestamp;
    final now = widget.config.clock();
    return fix != null &&
        timestamp != null &&
        !timestamp.isAfter(now) &&
        now.difference(timestamp) < _noticeFixLifetime &&
        validTrufiBolCoordinates(fix.latitude, fix.longitude);
  }

  LocationResult? _latestNoticeFix(LocationService service) {
    final current = service.currentLocation;
    final renewed = _noticeRenewedFix;
    if (!_validNoticeFix(current)) return renewed;
    if (!_validNoticeFix(renewed)) return current;
    return renewed!.timestamp!.isAfter(current!.timestamp!) ? renewed : current;
  }

  Future<void> _checkNoticesPermission() async {
    final service = widget.locationService;
    try {
      final permission = await service.checkPermission().timeout(
        const Duration(seconds: 5),
      );
      if (mounted && identical(service, widget.locationService)) {
        _noticePermission = permission;
      }
    } catch (_) {
      if (mounted && identical(service, widget.locationService)) {
        _noticePermission = LocationPermissionStatus.denied;
      }
    } finally {
      if (mounted && identical(service, widget.locationService)) {
        _noticePermissionCheck = null;
      }
    }
  }

  void _updateNoticesPoint({bool force = false}) {
    if (!_notices.active) return;
    _noticeFixExpiry?.cancel();
    final service = widget.locationService;
    final gps = _latestNoticeFix(service);
    final timestamp = gps?.timestamp;
    final now = widget.config.clock();
    final checkedPermission = service.lastPermissionStatus;
    final permission =
        checkedPermission != null &&
            checkedPermission != LocationPermissionStatus.granted
        ? checkedPermission
        : _noticePermission ?? checkedPermission;
    final useGps =
        permission == LocationPermissionStatus.granted && _validNoticeFix(gps);
    final area = widget.config.notices;
    LatLng? point;
    if (useGps) {
      _noticeUsedGps = true;
      point = LatLng(gps!.latitude, gps.longitude);
      _noticeFixExpiry = Timer(
        timestamp!.add(_noticeFixLifetime).difference(now),
        _updateNoticesPoint,
      );
    } else if (!_noticeUsedGps) {
      point =
          widget.noticesOrigin ??
          (area?.lat == null ? null : LatLng(area!.lat!, area.lon!));
    }
    if (point != null &&
        !validTrufiBolCoordinates(point.latitude, point.longitude)) {
      point = null;
    }
    if (!force &&
        useGps &&
        _noticeUsesGps &&
        _noticePoint != null &&
        point != null &&
        const Distance().as(LengthUnit.Meter, _noticePoint!, point) < 1000) {
      return;
    }
    final sourceChanged = _noticeUsesGps != useGps;
    _noticePoint = point;
    _noticeUsesGps = useGps;
    _notices.setPoint(point?.latitude, point?.longitude);
    if (sourceChanged && mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant TrufiBolPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.locationService != widget.locationService) {
      _noticeActivityGeneration++;
      _noticeRenewedFix = null;
      oldWidget.locationService.removeListener(_updateNoticesPoint);
      widget.locationService.addListener(_updateNoticesPoint);
      _noticePermission = null;
      _noticePermissionCheck = null;
      if (_notices.active) unawaited(_refreshNoticesPoint());
    }
    _updateNoticesPoint();
  }

  void _syncV2Tracking() {
    final selected = widget.itineraryDeparturesV2?.state.selectedVehicle;
    final previous = _trackedV2;
    final same =
        selected != null &&
        previous != null &&
        identical(selected.context.itinerary, previous.context.itinerary) &&
        selected.osm == previous.osm &&
        normalizeTrufiBolPlate(selected.vehicle.plate) ==
            normalizeTrufiBolPlate(previous.vehicle.plate);
    if (same) {
      if (selected.board.lat != previous.board.lat ||
          selected.board.lon != previous.board.lon ||
          !identical(
            selected.context.identity.geometry,
            previous.context.identity.geometry,
          )) {
        _prepareV2Approach(selected);
      }
      _trackedV2 = selected;
      return;
    }
    if (selected == null && previous == null) return;
    _geometryGeneration++;
    _approach = null;
    _v2RouteDisplay = null;
    _approachProgress = null;
    _trackingSub?.cancel();
    _trackingSub = null;
    _tracking?.close();
    _tracking = null;
    _trackedV2 = selected;
    if (selected != null) {
      _prepareV2Approach(selected);
      _tracking = VehicleTrackingCubit.fromV2(widget.config, selected);
      _trackingSub = _tracking!.stream.listen((state) {
        if (!mounted) return;
        setState(() {});
        _changed(state);
      });
      _applyActivity();
    }
  }

  void _prepareV2Approach(DepartureV2VehicleSelection selection) {
    _v2RouteDisplay = buildTrufiBolV2RouteDisplay(selection);
    _approach = _v2RouteDisplay?.approach ?? buildTrufiBolV2Approach(selection);
    _approachProgress = _approach == null
        ? null
        : TrufiBolApproachProgress(
            _approach!,
            main: _v2RouteDisplay?.main ?? selection.context.leg.decodedPoints,
            diagnostics: widget.config.diagnostics == null
                ? null
                : widget.config.reportDiagnostic,
          );
  }

  void _hostChanged() {
    if (widget.hostAlive?.value ?? true) return;
    _routeVisible = false;
    _locationGeneration++;
    _applyActivity();
    final route = _panelRoute;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.onClose == null &&
          route != null &&
          route.isActive) {
        route.navigator?.removeRoute(route);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _changed(TrufiBolLoadState<dynamic> state) {
    if (!mounted) return;
    if (state.authorizationRequired && !_authorizationRequired) {
      setState(() => _authorizationRequired = true);
      _applyActivity();
    }
    _publishLayers();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _panelRoute = ModalRoute.of(context);
    _routeVisible =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    _applyActivity();
    _publishLayers();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _applyActivity();
    _publishLayers();
  }

  void _applyActivity() {
    final enabled = _visible && !_authorizationRequired;
    if (widget.itineraryDepartures == null &&
        widget.itineraryDeparturesV2 == null &&
        enabled &&
        !_showNotices &&
        !_catalogRequested) {
      _catalogRequested = true;
      unawaited(_loadCatalog());
    }
    _nearby.setActive(
      widget.itineraryDepartures == null &&
          widget.itineraryDeparturesV2 == null &&
          enabled &&
          !_showNotices &&
          _tracking == null,
    );
    // HomeScreen owns itinerary activity across card/detail/panel/waiting.
    _tracking?.setActive(enabled && !_showNotices);
    final noticesActive =
        enabled &&
        _showNotices &&
        widget.config.repository is TrufiBolNoticesV2Repository;
    final activatingNotices = noticesActive && !_notices.active;
    if (!noticesActive && _notices.active) _noticeActivityGeneration++;
    _notices.setActive(noticesActive);
    if (activatingNotices) {
      // Revalidate a retained position even if the next HTTP read is not due.
      _updateNoticesPoint(force: true);
      unawaited(_refreshNoticesPoint());
    } else if (!noticesActive) {
      _noticeFixExpiry?.cancel();
    }
    if (widget.itineraryDepartures == null &&
        widget.itineraryDeparturesV2 == null &&
        enabled &&
        !_showNotices &&
        !_nearby.ready &&
        !_locating &&
        !_locationFailed) {
      unawaited(_locate());
    }
  }

  Future<void> _loadCatalog() async {
    try {
      final snapshot = await widget.config.repository.getRoutes();
      if (!mounted) return;
      final labels = <int, Set<String>>{};
      for (final route in snapshot.data) {
        labels
            .putIfAbsent(route.osmRouteId, () => {})
            .add(
              '${route.subline.isEmpty ? route.routeName : route.subline} · ${route.from} → ${route.to}',
            );
      }
      setState(() {
        for (final entry in labels.entries) {
          _variantLabels[entry.key] = entry.value.join(' / ');
        }
      });
    } catch (_) {
      // Optional labels: arrivals do not depend on catalogue availability.
    }
  }

  Future<void> _resolveGeometry(TrufiBolVehicleSelection selection) async {
    final generation = ++_geometryGeneration;
    _approach = null;
    _approachProgress = null;
    final itinerary = widget.itineraryDepartures;
    final planned = itinerary?.itinerary;
    final index = itinerary?.legIndex;
    try {
      TrufiBolRouteGeometry? geometry;
      try {
        geometry =
            widget.itineraryDepartures?.identity?.geometry ??
            await widget.config.geometryResolver?.resolve(selection.line.osm);
      } catch (_) {
        // A missing GTFS approach may still use validated route context.
      }
      if (!mounted ||
          generation != _geometryGeneration ||
          !identical(_tracking?.selection, selection) ||
          !identical(itinerary?.itinerary, planned) ||
          itinerary?.legIndex != index) {
        return;
      }
      String? gtfsRejection;
      final gtfsApproach = geometry != null && index != null && planned != null
          ? clipTrufiBolApproach(
              geometry,
              planned.legs[index],
              onRejected: (reason) => gtfsRejection = reason,
            )
          : null;
      double? approachLength(TrufiBolRouteApproach? value) {
        if (value == null || widget.config.diagnostics == null) return null;
        const distance = Distance();
        var metres = 0.0;
        for (final segment in value.segments) {
          for (var i = 1; i < segment.length; i++) {
            metres += distance(segment[i - 1], segment[i]);
          }
        }
        return metres;
      }

      widget.config.reportDiagnostic({
        'event': 'geometry',
        'source': 'gtfs',
        'accepted': gtfsApproach != null,
        'approachAvailable': gtfsApproach != null,
        'originalLength': approachLength(gtfsApproach),
        'lengthGeometry': 'validated_approach',
        'lengthMethod': 'vincenty_each_segment_rounded_metres',
        'continuityValidated': gtfsApproach != null,
        'reason': geometry == null
            ? 'unavailable'
            : gtfsApproach == null
            ? gtfsRejection ?? 'missing_planned_leg'
            : 'validated',
      });
      _approach = gtfsApproach;
      if (widget.config.gpsTrackingEnabled &&
          index != null &&
          planned != null) {
        try {
          final response = await widget.config.repository.getRouteGeometries(
            osm: selection.line.osm,
          );
          final direction = switch (selection.line.direction) {
            'outbound' => 0,
            'return' => 1,
            _ => -1,
          };
          final candidates = response.data.routes
              .where(
                (r) =>
                    r.osmRouteId == selection.line.osm &&
                    r.directionId == direction,
              )
              .toList();
          if (candidates.length == 1) {
            final candidate = TrufiBolRouteGeometry(
              attribution: response.data.attribution,
              points: [
                for (final point in candidates.single.points)
                  LatLng(point.$2, point.$1),
              ],
            );
            String? rejection;
            final approach = clipTrufiBolApproach(
              candidate,
              planned.legs[index],
              onRejected: (reason) => rejection = reason,
            );
            widget.config.reportDiagnostic({
              'event': 'geometry',
              'source': 'geojson',
              'accepted': approach != null,
              'approachAvailable': approach != null,
              'originalLength': approachLength(approach),
              'lengthGeometry': 'validated_approach',
              'lengthMethod': 'vincenty_each_segment_rounded_metres',
              'continuityValidated': approach != null,
              'selected': approach != null && gtfsApproach == null,
              'reason': approach == null ? rejection : 'validated',
            });
            if (approach != null &&
                gtfsApproach == null &&
                mounted &&
                generation == _geometryGeneration &&
                identical(_tracking?.selection, selection) &&
                identical(itinerary?.itinerary, planned) &&
                itinerary?.legIndex == index) {
              _approach = approach;
            }
          } else {
            widget.config.reportDiagnostic({
              'event': 'geometry',
              'source': 'geojson',
              'accepted': false,
              'reason': candidates.isEmpty
                  ? 'unavailable'
                  : 'multiple_candidates',
            });
          }
        } catch (_) {
          // Optional route context retains validated GTFS geometry.
          widget.config.reportDiagnostic({
            'event': 'geometry',
            'source': 'geojson',
            'accepted': false,
            'reason': 'resolution_failed',
          });
        }
      }
      if (!mounted ||
          generation != _geometryGeneration ||
          !identical(_tracking?.selection, selection) ||
          !identical(itinerary?.itinerary, planned) ||
          itinerary?.legIndex != index) {
        return;
      }
      if (_approach != null) {
        _approachProgress = TrufiBolApproachProgress(
          _approach!,
          diagnostics: widget.config.diagnostics == null
              ? null
              : widget.config.reportDiagnostic,
          main: index != null && planned != null
              ? planned.legs[index].decodedPoints
              : const [],
        );
      }
      _publishLayers();
    } catch (_) {
      // An optional host resolver cannot break the waiting session.
    }
  }

  Future<void> _locate() async {
    if (_locating || !_visible || _authorizationRequired) return;
    final generation = ++_locationGeneration;
    _nearby.setActive(false);
    _nearby.clearOrigin();
    setState(() {
      _locating = true;
      _locationFailed = false;
    });
    try {
      var permission = await widget.locationService.checkPermission();
      if (!mounted || !_visible || generation != _locationGeneration) return;
      if (permission == LocationPermissionStatus.denied) {
        permission = await widget.locationService.requestPermission();
      }
      if (!mounted || generation != _locationGeneration) return;
      _permission = permission;
      if (permission != LocationPermissionStatus.granted) {
        _locationFailed = true;
        return;
      }
      final location = await widget.locationService.getCurrentLocation();
      if (!mounted || generation != _locationGeneration) return;
      if (!_visible) return;
      if (location == null ||
          !validTrufiBolCoordinates(location.latitude, location.longitude)) {
        _locationFailed = true;
        return;
      }
      widget.onPassengerLocation(location);
      if (!_showNotices) {
        widget.onFocus(LatLng(location.latitude, location.longitude));
      }
      _nearby.setOrigin(location.latitude, location.longitude);
      _applyActivity();
    } catch (_) {
      if (mounted && generation == _locationGeneration) _locationFailed = true;
    } finally {
      if (mounted && generation == _locationGeneration) {
        setState(() => _locating = false);
      }
    }
  }

  void _select(TrufiBolVehicleSelection selection) {
    if (_authorizationRequired) return;
    _nearby.setActive(false);
    _trackingSub?.cancel();
    _tracking?.close();
    setState(() {
      final itinerary = widget.itineraryDepartures;
      _tracking = itinerary == null
          ? VehicleTrackingCubit(widget.config, selection)
          : VehicleTrackingCubit.fromItinerary(
              widget.config,
              selection,
              itinerary,
            );
      _trackingSub = _tracking!.stream.listen(_changed);
    });
    // The same sheet controller survives the view change. Start tracking at
    // its compact height even when arrivals were expanded manually.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tracking != null && _sheetController.isAttached) {
        _sheetController.jumpTo(_compactSheetSize(context));
      }
    });
    unawaited(_resolveGeometry(selection));
    widget.onFocus(LatLng(selection.lat, selection.lon));
    _applyActivity();
    _publishLayers();
  }

  void _changeSelection() {
    _geometryGeneration++;
    _approach = null;
    _approachProgress = null;
    _trackingSub?.cancel();
    _tracking?.close();
    setState(() => _tracking = null);
    if (_sheetController.isAttached) {
      _sheetController.jumpTo(_compactSheetSize(context));
    }
    _applyActivity();
    _publishLayers();
  }

  void _closePanel() {
    widget.itineraryDeparturesV2?.clearVehicleSelection();
    if (widget.onClose case final close?) {
      close();
    } else {
      Navigator.of(context).pop();
    }
  }

  void _publishLayers() {
    // Lifecycle/dependency notifications can run during build. Publish only
    // after the frame and compute from the current session, never old replies.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selectedV2 = _showNotices
          ? null
          : widget.itineraryDeparturesV2?.state.selectedVehicle;
      widget.onV2RouteDisplayChanged?.call(
        _visible ? selectedV2 : null,
        _visible && selectedV2 != null ? _v2RouteDisplay : null,
      );
      widget.onLayersChanged(
        _visible
            ? selectedV2 != null
                  ? buildTrufiBolV2SelectionLayers(
                      context: context,
                      selection: selectedV2,
                      gpsPosition: (_tracking?.gpsUnavailable ?? true)
                          ? null
                          : _tracking?.gpsPosition,
                      approach: _approachProgress?.display(
                        (_tracking?.gpsUnavailable ?? true)
                            ? null
                            : _tracking?.gpsPosition,
                        now: widget.config.clock(),
                      ),
                    )
                  : buildTrufiBolLayers(
                      context: context,
                      showBoardingMarkers: widget.itineraryDepartures == null,
                      lines: _showNotices
                          ? const []
                          : (widget.itineraryDepartures?.state.snapshot ??
                                        _nearby.state.snapshot)
                                    ?.data
                                    .lines ??
                                const [],
                      selection: _showNotices || _trackedV2 != null
                          ? null
                          : _tracking?.selection,
                      approach: _showNotices
                          ? null
                          : (_approachProgress?.display(
                                  (_tracking?.gpsUnavailable ?? true)
                                      ? null
                                      : _tracking?.gpsPosition,
                                  now: widget.config.clock(),
                                ) ??
                                (_approachProgress == null ? _approach : null)),
                      gpsPosition:
                          _showNotices || (_tracking?.gpsUnavailable ?? true)
                          ? null
                          : _tracking?.gpsPosition,
                      noticesV2: _showNotices
                          ? _notices.state.snapshot?.data.notices ?? const []
                          : const [],
                    )
            : const [],
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _noticeActivityGeneration++;
    _locationGeneration++;
    _geometryGeneration++;
    widget.locationService.removeListener(_updateNoticesPoint);
    _noticeFixExpiry?.cancel();
    _sheetController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.hostAlive?.removeListener(_hostChanged);
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _trackingSub?.cancel();
    _nearby.close();
    _tracking?.close();
    _notices.close();
    super.dispose();
  }

  Widget _locationStatus(HomeScreenLocalizations l10n) {
    final text = _locating
        ? l10n.trufiBolLocating
        : switch (_permission) {
            LocationPermissionStatus.denied => l10n.trufiBolPermissionDenied,
            LocationPermissionStatus.deniedForever =>
              l10n.trufiBolPermissionPermanent,
            LocationPermissionStatus.serviceDisabled =>
              l10n.trufiBolLocationDisabled,
            _ => l10n.trufiBolLocationError,
          };
    return Column(
      children: [
        if (_locating) const CircularProgressIndicator(),
        Text(text),
        if (!_locating)
          OutlinedButton(
            onPressed: () async {
              if (_permission == LocationPermissionStatus.deniedForever) {
                await widget.locationService.openAppSettings();
              } else if (_permission ==
                  LocationPermissionStatus.serviceDisabled) {
                await widget.locationService.openLocationSettings();
              }
              if (mounted) await _locate();
            },
            child: Text(l10n.trufiBolLocationAction),
          ),
      ],
    );
  }

  double _compactSheetSize(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) return .52;
    final size = MediaQuery.sizeOf(context);
    final targetHeight = _showNotices
        ? 300.0
        : widget.itineraryDeparturesV2?.state.selectedVehicle != null
        ? (size.width < 460 ? 300.0 : 260.0)
        : 210.0;
    return (targetHeight / size.height).clamp(.28, .62);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final selectedV2 = widget.itineraryDeparturesV2?.state.selectedVehicle;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final compactHeader =
        largeText ||
        MediaQuery.sizeOf(context).width <
            (_tracking != null || selectedV2 != null ? 380 : 340);
    final title = Text(
      _showNotices
          ? l10n.trufiBolNotices
          : _tracking != null || selectedV2 != null
          ? l10n.trufiBolWaiting
          : l10n.trufiBolArrivals,
      style: Theme.of(
        context,
      ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      maxLines: compactHeader ? null : 1,
      overflow: compactHeader ? null : TextOverflow.ellipsis,
    );
    final actions = <Widget>[
      if (!_showNotices && selectedV2 != null && widget.onMailbox != null)
        IconButton(
          tooltip: 'Buzón del pasajero',
          onPressed: widget.onMailbox,
          icon: const Icon(Icons.feedback_outlined),
        ),
      if (!_showNotices && widget.itineraryDeparturesV2 != null)
        BlocBuilder<DepartureV2Cubit, DepartureV2State>(
          bloc: widget.itineraryDeparturesV2,
          builder: (context, state) => IconButton(
            tooltip: l10n.trufiBolRefresh,
            onPressed: state.loading
                ? null
                : widget.itineraryDeparturesV2!.refresh,
            icon: const Icon(Icons.refresh),
          ),
        ),
      if (!_showNotices && widget.itineraryDeparturesV2 == null)
        BlocBuilder<
          TrufiBolPollingCubit<DepartureResponse>,
          TrufiBolLoadState<DepartureResponse>
        >(
          bloc: _tracking ?? widget.itineraryDepartures ?? _nearby,
          builder: (context, state) => IconButton(
            tooltip: l10n.trufiBolRefresh,
            onPressed:
                state.loading ||
                    state.authorizationRequired ||
                    _authorizationRequired
                ? null
                : (_tracking?.refreshTracking ??
                      widget.itineraryDepartures?.refresh ??
                      _nearby.refresh),
            icon: const Icon(Icons.refresh),
          ),
        ),
      if (_tracking != null && _trackedV2 == null && !_showNotices)
        IconButton(
          tooltip: l10n.trufiBolRecenter,
          onPressed: () => widget.onFocus(
            LatLng(_tracking!.selection.lat, _tracking!.selection.lon),
          ),
          icon: const Icon(Icons.center_focus_strong),
        ),
      IconButton(
        tooltip: l10n.trufiBolClose,
        onPressed: _closePanel,
        icon: const Icon(Icons.close),
      ),
    ];
    final back = !_showNotices
        ? IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: selectedV2 != null
                ? widget.itineraryDeparturesV2!.clearVehicleSelection
                : _tracking != null
                ? _changeSelection
                : _closePanel,
            icon: const Icon(Icons.arrow_back_rounded),
          )
        : null;
    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: compactHeader
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ?back,
                    Expanded(child: title),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(children: actions),
                ),
              ],
            )
          : Row(
              children: [
                ?back,
                Expanded(child: title),
                ...actions,
              ],
            ),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.noticesOnly &&
            widget.itineraryDepartures == null &&
            widget.itineraryDeparturesV2 == null &&
            widget.config.departuresEnabled &&
            widget.config.notices != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text(l10n.trufiBolArrivals),
                  selected: !_showNotices,
                  onSelected: (_) {
                    setState(() => _showNotices = false);
                    _applyActivity();
                    _publishLayers();
                  },
                ),
                ChoiceChip(
                  label: Text(l10n.trufiBolNotices),
                  selected: _showNotices,
                  onSelected: (_) {
                    setState(() => _showNotices = true);
                    _applyActivity();
                    _publishLayers();
                  },
                ),
              ],
            ),
          ),
        if (_authorizationRequired)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Semantics(
              liveRegion: true,
              child: Text(l10n.trufiBolUnauthorized),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: _showNotices
              ? BlocBuilder<
                  TrufiBolNoticesV2Cubit,
                  TrufiBolLoadState<NoticesV2Response>
                >(
                  bloc: _notices,
                  builder: (context, state) => TrufiBolNoticesV2Panel(
                    state: state,
                    onRefresh: _authorizationRequired
                        ? () {}
                        : _notices.refresh,
                    now: widget.config.clock(),
                    referencePoint: !_noticeUsesGps && _noticePoint != null,
                    locationUnavailable: _noticePoint == null,
                  ),
                )
              : _tracking != null && selectedV2 == null
              ? BlocBuilder<
                  VehicleTrackingCubit,
                  TrufiBolLoadState<DepartureResponse>
                >(
                  key: ObjectKey(_tracking),
                  bloc: _tracking!,
                  builder: (context, state) => VehicleTrackingPanel(
                    cubit: _tracking!,
                    state: state,
                    onChange: _changeSelection,
                    onStop: widget.onClose ?? () => Navigator.of(context).pop(),
                    showRefresh: false,
                  ),
                )
              : widget.itineraryDeparturesV2 != null
              ? selectedV2 != null
                    ? DepartureV2SelectedVehiclePanel(
                        cubit: widget.itineraryDeparturesV2!,
                        onStop: _closePanel,
                        tracking: _trackedV2 == null ? null : _tracking,
                        onTripCompleted: widget.onTripCompleted,
                      )
                    : ItineraryArrivalsV2(
                        cubit: widget.itineraryDeparturesV2!,
                        compact: false,
                        selectionEnabled: true,
                        onVehicleSelected: (selected) {
                          widget.onFocus(
                            LatLng(selected.board.lat, selected.board.lon),
                          );
                          if (_sheetController.isAttached) {
                            _sheetController.jumpTo(_compactSheetSize(context));
                          }
                        },
                      )
              : widget.itineraryDepartures != null
              ? ItineraryArrivals(
                  cubit: widget.itineraryDepartures!,
                  selectionEnabled: !_authorizationRequired,
                  showRefresh: false,
                  onSelect: _select,
                )
              : Column(
                  children: [
                    if (!_nearby.ready) _locationStatus(l10n),
                    if (_nearby.ready)
                      OutlinedButton.icon(
                        onPressed: _authorizationRequired ? null : _locate,
                        icon: const Icon(Icons.my_location),
                        label: Text(l10n.trufiBolSearchHere),
                      ),
                    if (_nearby.ready)
                      BlocBuilder<
                        NearbyDeparturesCubit,
                        TrufiBolLoadState<DepartureResponse>
                      >(
                        bloc: _nearby,
                        builder: (context, state) => NearbyDeparturesPanel(
                          clock: widget.config.clock,
                          currentState: () => _nearby.state,
                          state: state,
                          variantLabels: _variantLabels,
                          onRefresh: _nearby.refresh,
                          showRefresh: false,
                          onSelect: _authorizationRequired ? (_) {} : _select,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
    return PopScope(
      canPop: widget.onClose == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _closePanel();
        } else {
          _routeVisible = false;
          widget.itineraryDeparturesV2?.clearVehicleSelection();
          _applyActivity();
          _publishLayers();
        }
      },
      child: widget.onClose != null
          ? TrufiBottomSheet(
              controller: _sheetController,
              initialChildSize: _compactSheetSize(context),
              minChildSize: largeText
                  ? .35
                  : compactHeader
                  ? (124 / MediaQuery.sizeOf(context).height).clamp(.18, .28)
                  : .18,
              maxChildSize: .85,
              snap: true,
              snapSizes: [_compactSheetSize(context)],
              onHeightChanged: widget.onHeightChanged,
              header: header,
              child: content,
            )
          : SizedBox(
              height:
                  MediaQuery.sizeOf(context).height *
                  (_showNotices || largeText
                      ? .62
                      : _compactSheetSize(context)),
              child: Column(
                children: [
                  header,
                  Expanded(child: SingleChildScrollView(child: content)),
                ],
              ),
            ),
    );
  }
}
