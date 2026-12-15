import 'package:flutter/material.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart';
import '../../l10n/home_screen_localizations.dart';
import 'trufibol_polling_cubit.dart';
import 'trufibol_status.dart';
import 'vehicle_tracking_cubit.dart';

class VehicleTrackingPanel extends StatelessWidget {
  const VehicleTrackingPanel({
    super.key,
    required this.cubit,
    required this.state,
    required this.onChange,
    this.onStop,
  });
  final VehicleTrackingCubit cubit;
  final TrufiBolLoadState<DepartureResponse> state;
  final VoidCallback onChange;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final selection = cubit.selection;
    final vehicle = cubit.lastArrival;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            RouteBadge(
              label: selection.line.line,
              color: Theme.of(context).colorScheme.primary,
              variant: RouteBadgeVariant.chip,
            ),
            Text(
              selection.line.dest,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
        Text(
          '${selection.line.lineType} · ${l10n.trufiBolPlate(selection.vehicle.plate)}',
        ),
        Text(
          cubit.lastArrivalStale || cubit.missing
              ? l10n.trufiBolUnavailable
              : vehicle.etaMin == 0
              ? l10n.trufiBolArriving
              : l10n.trufiBolEta(vehicle.etaMin),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Text(
          selection.useOriginReference
              ? l10n.trufiBolReference
              : l10n.trufiBolBoarding,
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
        ),
        if (cubit.config.gpsTrackingEnabled && cubit.gpsUnavailable)
          Text(l10n.trufiBolLocationUnavailable),
        if (vehicle.plate.endsWith('SIM') ||
            (cubit.gpsPosition?.simulated ?? false))
          Text(l10n.trufiBolSimulated),
        Wrap(
          spacing: 8,
          runSpacing: 8,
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
