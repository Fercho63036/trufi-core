import 'package:flutter/material.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart';

import '../../l10n/home_screen_localizations.dart';
import 'trufibol_polling_cubit.dart';
import 'home_screen_trufibol_config.dart';
import 'trufibol_status.dart';
import 'vehicle_tracking_cubit.dart';

class NearbyDeparturesPanel extends StatelessWidget {
  const NearbyDeparturesPanel({
    super.key,
    required this.state,
    required this.onRefresh,
    required this.onSelect,
    this.variantLabels = const {},
    this.clock,
    this.currentState,
    this.showRefresh = true,
  });
  final TrufiBolLoadState<DepartureResponse> state;
  final VoidCallback onRefresh;
  final ValueChanged<TrufiBolVehicleSelection> onSelect;
  final Map<int, String> variantLabels;
  final TrufiBolClock? clock;
  final TrufiBolLoadState<DepartureResponse> Function()? currentState;
  final bool showRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final theme = Theme.of(context);
    final snapshot = state.snapshot;
    // Names are presentation only: different OSM relations never merge.
    final groups = <(int, String), List<DepartureLine>>{};
    for (final line in snapshot?.data.lines ?? <DepartureLine>[]) {
      groups.putIfAbsent((line.osm, line.direction), () => []).add(line);
    }
    String? variantLabel(DepartureLine line) {
      final label = variantLabels[line.osm];
      if (label != null) return label;
      final peers =
          groups.values
              .map((g) => g.first)
              .where(
                (other) =>
                    other.line == line.line &&
                    other.dest == line.dest &&
                    other.direction == line.direction,
              )
              .map((l) => l.osm)
              .toList()
            ..sort();
      return peers.length > 1
          ? l10n.trufiBolAlternative(peers.indexOf(line.osm) + 1)
          : null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrufiBolStatus(
          state: state,
          onRefresh: onRefresh,
          showRefresh: showRefresh,
          stale:
              groups.values.any(
                (lines) => lines.any((line) => line.next.isNotEmpty),
              )
              ? false
              : null,
        ),
        if (snapshot != null &&
            snapshot.data.lines.every((l) => l.next.isEmpty))
          Text(l10n.trufiBolEmpty),
        for (final lines in groups.values)
          Card(
            color: theme.colorScheme.surfaceContainerHigh,
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RouteBadge(
                        label: lines.first.line,
                        color: Theme.of(context).colorScheme.primary,
                        variant: RouteBadgeVariant.chip,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          lines.first.dest,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${lines.first.lineType} · ${lines.first.direction == 'outbound'
                        ? l10n.trufiBolOutbound
                        : lines.first.direction == 'return'
                        ? l10n.trufiBolReturn
                        : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (variantLabel(lines.first) case final label?) Text(label),
                  for (final line in lines) ...[
                    if (hasTrufiBolBoardingPoint(line))
                      Text(
                        l10n.trufiBolWalk(
                          line.stop!.distanceM.round(),
                          line.stop!.walkMin.ceil(),
                        ),
                      )
                    else
                      Text(l10n.trufiBolNoStop),
                    for (final vehicle in line.next)
                      VehicleArrivalCard(
                        line: line,
                        vehicle: vehicle,
                        enabled:
                            !state.stale &&
                            state.permitsSelection &&
                            !snapshot!.isStaleAt((clock ?? DateTime.now)()),
                        etaAvailable:
                            !state.stale &&
                            !snapshot!.isStaleAt((clock ?? DateTime.now)()),
                        onSelect: () {
                          final current = currentState?.call() ?? state;
                          if (!current.permitsSelection ||
                              current.stale ||
                              !identical(current.snapshot, snapshot) ||
                              snapshot!.isStaleAt((clock ?? DateTime.now)())) {
                            return;
                          }
                          onSelect(
                            TrufiBolVehicleSelection(
                              line: line,
                              vehicle: vehicle,
                              source: snapshot,
                              useOriginReference: !hasTrufiBolBoardingPoint(
                                line,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class VehicleArrivalCard extends StatelessWidget {
  const VehicleArrivalCard({
    super.key,
    required this.line,
    required this.vehicle,
    required this.onSelect,
    this.enabled = true,
    this.plannedBoarding = false,
    this.etaAvailable = true,
  });
  final DepartureLine line;
  final VehicleArrival vehicle;
  final VoidCallback onSelect;
  final bool enabled;
  final bool plannedBoarding;
  final bool etaAvailable;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TrufiBolPlate(plate: vehicle.plate),
          TrufiBolEta(etaMin: vehicle.etaMin, available: etaAvailable),
          FilledButton(
            onPressed: enabled ? onSelect : null,
            child: Text(
              (plannedBoarding || hasTrufiBolBoardingPoint(line))
                  ? l10n.trufiBolSelect
                  : l10n.trufiBolUseReference,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared presentation for the unchanged API plate value.
class TrufiBolPlate extends StatelessWidget {
  const TrufiBolPlate({
    super.key,
    required this.plate,
    this.simulated = false,
    this.prominent = false,
  });
  final String plate;
  final bool simulated;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: prominent ? 16 : 8,
            vertical: prominent ? 8 : 4,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            border: Border.all(color: theme.colorScheme.outline),
            borderRadius: BorderRadius.circular(prominent ? 8 : 4),
          ),
          child: Text(
            HomeScreenLocalizations.of(context).trufiBolPlate(plate),
            style:
                (prominent
                        ? theme.textTheme.headlineSmall
                        : theme.textTheme.labelLarge)
                    ?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
          ),
        ),
        if (simulated && !plate.endsWith('SIM'))
          Text(
            'SIM',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

class TrufiBolEta extends StatelessWidget {
  const TrufiBolEta({
    super.key,
    required this.etaMin,
    required this.available,
    this.prominent = false,
  });
  final int etaMin;
  final bool available;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final l10n = HomeScreenLocalizations.of(context);
    final theme = Theme.of(context);
    final style =
        (prominent ? theme.textTheme.titleMedium : theme.textTheme.bodyMedium)
            ?.copyWith(
              color: available
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurfaceVariant,
            );
    if (!available || etaMin == 0) {
      return Text(
        !available ? l10n.trufiBolUnavailable : l10n.trufiBolArriving,
        style: style,
      );
    }
    final label = l10n.trufiBolEta(etaMin);
    final minutes = '$etaMin';
    final index = label.indexOf(minutes);
    if (index < 0) return Text(label, style: style);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: label.substring(0, index)),
          TextSpan(
            text: minutes,
            style:
                (prominent
                        ? theme.textTheme.headlineSmall
                        : theme.textTheme.titleMedium)
                    ?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
          ),
          TextSpan(text: label.substring(index + minutes.length)),
        ],
      ),
    );
  }
}
