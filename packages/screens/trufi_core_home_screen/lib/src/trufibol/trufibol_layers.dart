import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart';

import '../../l10n/home_screen_localizations.dart';
import 'vehicle_tracking_cubit.dart';
import 'trufibol_route_approach.dart';
import 'home_screen_trufibol_config.dart';

/// Static validated route and boarding/reference points; never vehicle positions.
List<TrufiLayer> buildTrufiBolLayers({
  required BuildContext context,
  List<DepartureLine> lines = const [],
  TrufiBolVehicleSelection? selection,
  TrufiBolRouteApproach? approach,
  // The itinerary already supplies its own boarding marker.
  bool showBoardingMarkers = true,
  List<TransportNotice> notices = const [],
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
    if (selection != null && approach != null && approach.segments.isNotEmpty)
      TrufiLayer(
        id: 'trufibol-route-approach',
        layerLevel: 999,
        lines: [
          for (var i = 0; i < approach.segments.length; i++)
            TrufiLine(
              id: 'trufibol-approach-${selection.line.osm}-$i',
              position: approach.segments[i],
              color: (parseGtfsColor(approach.color) ?? colors.primary)
                  .withValues(alpha: .35),
              lineWidth: 3,
            ),
        ],
      ),
    if (boarding.isNotEmpty)
      TrufiLayer(id: 'trufibol-boarding', markers: boarding, layerLevel: 2100),
    if (notices.any(
      (n) =>
          n.lat != null &&
          n.lon != null &&
          validTrufiBolCoordinates(n.lat!, n.lon!),
    ))
      TrufiLayer(
        id: 'trufibol-notices',
        layerLevel: 2101,
        markers: [
          for (final notice in notices)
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
