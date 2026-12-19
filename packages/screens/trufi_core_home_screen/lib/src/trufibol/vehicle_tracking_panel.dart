import 'package:flutter/material.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart';
import '../../l10n/home_screen_localizations.dart';
import 'trufibol_polling_cubit.dart';
import 'trufibol_status.dart';
import 'vehicle_tracking_cubit.dart';
import 'nearby_departures_panel.dart';

class VehicleTrackingPanel extends StatelessWidget {
  const VehicleTrackingPanel({
    super.key,
    required this.cubit,
    required this.state,
    required this.onChange,
    this.onStop,
    this.showRefresh = true,
  });
  final VehicleTrackingCubit cubit;
  final TrufiBolLoadState<DepartureResponse> state;
  final VoidCallback onChange;
  final VoidCallback? onStop;
  final bool showRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final theme = Theme.of(context);
    final selection = cubit.selection;
    final vehicle = cubit.lastArrival;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TrufiBolPlate(
              plate: selection.vehicle.plate,
              prominent: true,
              simulated: cubit.gpsPosition?.simulated ?? false,
            ),
            TrufiBolEta(
              etaMin: vehicle.etaMin,
              available: !cubit.lastArrivalStale && !cubit.missing,
              prominent: true,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            RouteBadge(
              label: selection.line.line,
              color: theme.colorScheme.primary,
              variant: RouteBadgeVariant.chip,
            ),
            Text(selection.line.dest, style: theme.textTheme.titleSmall),
            Text(
              selection.line.lineType,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          selection.useOriginReference
              ? l10n.trufiBolReference
              : l10n.trufiBolBoarding,
          style: theme.textTheme.bodyMedium,
        ),
        if (!selection.useOriginReference &&
            selection.plannedBoardingPoint == null)
          if (selection.line.stop case final stop?)
            Text(
              l10n.trufiBolWalk(stop.distanceM.round(), stop.walkMin.ceil()),
            ),
        TrufiBolStatus(
          state: state,
          onRefresh: cubit.refresh,
          fetchedAt: cubit.lastSeenAt,
          stale: false,
          showRefresh: showRefresh,
        ),
        if (cubit.config.gpsTrackingEnabled && cubit.gpsUnavailable)
          Text(l10n.trufiBolLocationUnavailable),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton(
              onPressed: onChange,
              child: Text(l10n.trufiBolChange),
            ),
            if (onStop != null)
              FilledButton.tonal(
                onPressed: onStop,
                child: Text(l10n.trufiBolStopWaiting),
              ),
          ],
        ),
      ],
    );
  }
}
