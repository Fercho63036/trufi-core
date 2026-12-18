import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../../l10n/home_screen_localizations.dart';
import 'vehicle_tracking_cubit.dart';
import 'departure_v2_cubit.dart';
import 'trufibol_route_approach.dart';
import 'home_screen_trufibol_config.dart';

/// Static validated route and boarding/reference points; never vehicle positions.
List<TrufiLayer> buildTrufiBolLayers({
  required BuildContext context,
  List<DepartureLine> lines = const [],
  TrufiBolVehicleSelection? selection,
  TrufiBolRouteApproach? approach,
  TrufiBolVehiclePosition? gpsPosition,
  // The itinerary already supplies its own boarding marker.
  bool showBoardingMarkers = true,
  List<TransportNotice> notices = const [],
  List<NoticeV2> noticesV2 = const [],
}) {
  final l10n = HomeScreenLocalizations.of(context);
  final colors = Theme.of(context).colorScheme;
  TrufiMarker marker(
    String id,
    double lat,
    double lon,
    IconData icon,
    Color color,
    String label,
  ) => TrufiMarker(
    id: id,
    position: LatLng(lat, lon),
    allowOverlap: true,
    imageCacheKey: 'trufibol_${icon.codePoint}_${color.toARGB32()}',
    widget: Semantics(
      label: label,
      child: Icon(icon, color: color, size: 30),
    ),
  );
  final boarding = <TrufiMarker>[];
  if (showBoardingMarkers && selection != null) {
    boarding.add(
      marker(
        'trufibol-selected-reference',
        selection.lat,
        selection.lon,
        selection.useOriginReference ? Icons.place_outlined : Icons.hail,
        colors.primary,
        selection.useOriginReference
            ? l10n.trufiBolReference
            : l10n.trufiBolBoarding,
      ),
    );
  } else if (showBoardingMarkers) {
    for (var i = 0; i < lines.length; i++) {
      final stop = lines[i].stop;
      if (stop != null && validTrufiBolCoordinates(stop.lat, stop.lon)) {
        boarding.add(
          marker(
            'trufibol-boarding-${lines[i].osm}-$i',
            stop.lat,
            stop.lon,
            Icons.hail,
            colors.primary,
            l10n.trufiBolBoarding,
          ),
        );
      }
    }
  }
  return [
    if (gpsPosition != null && selection != null)
      TrufiLayer(
        id: 'trufibol-selected-vehicle',
        layerLevel: 2001,
        markers: [
          TrufiMarker(
            id: 'trufibol-vehicle-${selection.line.osm}-${normalizeTrufiBolPlate(selection.vehicle.plate)}',
            position: LatLng(gpsPosition.lat, gpsPosition.lon),
            widget: Semantics(
              label:
                  '${selection.vehicle.plate}${gpsPosition.simulated ? ' SIM' : ''}',
              child: VehiclePositionMarker(
                color: colors.primary,
                heading: gpsPosition.course ?? 0,
              ),
            ),
            size: const Size(44, 44),
            layerLevel: 2001,
            imageCacheKey:
                'trufibol_vehicle_${colors.primary.toARGB32()}_${((gpsPosition.course ?? 0) / 15).round()}',
            allowOverlap: false,
          ),
        ],
      ),
    if (selection != null && approach != null && approach.segments.isNotEmpty)
      TrufiLayer(
        id: 'trufibol-route-approach',
        layerLevel: 999,
        lines: [
          for (var i = 0; i < approach.segments.length; i++)
            TrufiLine(
              id: 'trufibol-approach-${selection.line.osm}-$i',
              position: approach.segments[i],
              color: const Color(0xFF7E57C2).withValues(alpha: .45),
              lineWidth: 3,
            ),
        ],
      ),
    if (boarding.isNotEmpty)
      TrufiLayer(id: 'trufibol-boarding', markers: boarding, layerLevel: 2100),
    if ([
      ...notices.map((n) => (id: n.id, lat: n.lat, lon: n.lon, title: n.title)),
      ...noticesV2.map(
        (n) => (id: n.id, lat: n.lat, lon: n.lon, title: n.title),
      ),
    ].any(
      (n) =>
          n.lat != null &&
          n.lon != null &&
          validTrufiBolCoordinates(n.lat!, n.lon!),
    ))
      TrufiLayer(
        id: 'trufibol-notices',
        layerLevel: 2101,
        markers: [
          for (final notice in [
            ...notices.map(
              (n) => (id: n.id, lat: n.lat, lon: n.lon, title: n.title),
            ),
            ...noticesV2.map(
              (n) => (id: n.id, lat: n.lat, lon: n.lon, title: n.title),
            ),
          ])
            if (notice.lat != null &&
                notice.lon != null &&
                validTrufiBolCoordinates(notice.lat!, notice.lon!))
              marker(
                'trufibol-notice-${notice.id}',
                notice.lat!,
                notice.lon!,
                Icons.warning_amber_rounded,
                colors.tertiary,
                notice.title,
              ),
        ],
      ),
  ];
}

/// V2 selection has its own source model; no V1 line or vehicle is fabricated.
List<TrufiLayer> buildTrufiBolV2SelectionLayers({
  required BuildContext context,
  required DepartureV2VehicleSelection selection,
  TrufiBolRouteApproach? approach,
  TrufiBolVehiclePosition? gpsPosition,
}) {
  final colors = Theme.of(context).colorScheme;
  return [
    if (gpsPosition != null)
      TrufiLayer(
        id: 'trufibol-selected-vehicle',
        layerLevel: 2001,
        markers: [
          TrufiMarker(
            id: 'trufibol-vehicle-${selection.osm}-${normalizeTrufiBolPlate(selection.vehicle.plate)}',
            position: LatLng(gpsPosition.lat, gpsPosition.lon),
            widget: Semantics(
              label:
                  '${selection.vehicle.plate}${gpsPosition.simulated ? " SIM" : ""}',
              child: VehiclePositionMarker(
                color: colors.primary,
                heading: gpsPosition.course ?? 0,
              ),
            ),
            size: const Size(44, 44),
            layerLevel: 2001,
            imageCacheKey:
                'trufibol_vehicle_${colors.primary.toARGB32()}_${((gpsPosition.course ?? 0) / 15).round()}',
            allowOverlap: false,
          ),
        ],
      ),
    if (approach != null && approach.segments.isNotEmpty)
      TrufiLayer(
        id: 'trufibol-route-approach',
        layerLevel: 999,
        lines: [
          for (var i = 0; i < approach.segments.length; i++)
            TrufiLine(
              id: 'trufibol-approach-${selection.osm}-$i',
              position: approach.segments[i],
              color: const Color(0xFF7E57C2).withValues(alpha: .45),
              lineWidth: 3,
            ),
        ],
      ),
    TrufiLayer(
      id: 'trufibol-boarding',
      layerLevel: 2100,
      markers: [
        TrufiMarker(
          id: 'trufibol-selected-reference',
          position: LatLng(selection.board.lat, selection.board.lon),
          allowOverlap: true,
          imageCacheKey:
              'trufibol_${Icons.hail.codePoint}_${colors.primary.toARGB32()}',
          widget: Semantics(
            label: HomeScreenLocalizations.of(context).trufiBolBoarding,
            child: Icon(Icons.hail, color: colors.primary, size: 30),
          ),
        ),
      ],
    ),
  ];
}
