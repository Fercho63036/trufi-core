import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../../l10n/home_screen_localizations.dart';
import 'itinerary_departures_cubit.dart';
import 'nearby_departures_panel.dart';
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart';
import 'trufibol_polling_cubit.dart';
import 'trufibol_status.dart';
import 'vehicle_tracking_cubit.dart';

/// The same query is rendered in a selected card, its detail and the sheet.
class ItineraryArrivals extends StatelessWidget {
  const ItineraryArrivals({
    super.key,
    required this.cubit,
    this.onOpen,
    this.onSelect,
    this.selectionEnabled = true,
    this.showRefresh = true,
  });
  final ItineraryDeparturesCubit cubit;
  final VoidCallback? onOpen;
  final ValueChanged<TrufiBolVehicleSelection>? onSelect;
  final bool selectionEnabled;
  final bool showRefresh;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<
        ItineraryDeparturesCubit,
        TrufiBolLoadState<DepartureResponse>
      >(
        bloc: cubit,
        builder: (context, state) {
          if (!cubit.ready) return const SizedBox.shrink();
          final l10n = HomeScreenLocalizations.of(context);
          final snapshot = state.snapshot;
          final lines = snapshot?.data.lines ?? const <DepartureLine>[];
          final vehicles = [
            for (final line in lines)
              for (final vehicle in line.next) (line, vehicle),
          ]..sort((a, b) => a.$2.etaMin.compareTo(b.$2.etaMin));
          final content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onSelect == null || showRefresh)
                Row(
                  children: [
                    if (onSelect == null)
                      Expanded(
                        child: Text(
                          l10n.trufiBolVehicleWait,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      )
                    else
                      const Spacer(),
                    if (showRefresh)
                      IconButton(
                        tooltip: l10n.trufiBolRefresh,
                        onPressed: state.loading || state.authorizationRequired
                            ? null
                            : cubit.refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                  ],
                ),
              if (onSelect == null && vehicles.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TrufiBolPlate(plate: vehicles.first.$2.plate),
                    TrufiBolEta(
                      etaMin: vehicles.first.$2.etaMin,
                      available:
                          !state.stale &&
                          !snapshot!.isStaleAt(cubit.config.clock()),
                    ),
                  ],
                ),
              ],
              TrufiBolStatus(
                state: state,
                onRefresh: cubit.refresh,
                showRefresh: false,
                stale: vehicles.isEmpty ? null : false,
              ),
              if (snapshot != null && vehicles.isEmpty && !state.loading)
                Text(l10n.trufiBolEmpty),
              if (onOpen != null)
                TextButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.departure_board),
                  label: Text(l10n.trufiBolViewArrivals),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              if (onSelect != null && snapshot != null)
                for (final (line, vehicle) in vehicles)
                  Card(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              RouteBadge(
                                label: line.line,
                                color: Theme.of(context).colorScheme.primary,
                                variant: RouteBadgeVariant.chip,
                              ),
                              Text(
                                line.dest,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ],
                          ),
                          VehicleArrivalCard(
                            line: line,
                            vehicle: vehicle,
                            plannedBoarding: true,
                            enabled:
                                selectionEnabled &&
                                !state.stale &&
                                state.permitsSelection &&
                                !snapshot.isStaleAt(cubit.config.clock()),
                            etaAvailable:
                                !state.stale &&
                                !snapshot.isStaleAt(cubit.config.clock()),
                            onSelect: () {
                              if (!selectionEnabled ||
                                  !cubit.ready ||
                                  snapshot.isStaleAt(cubit.config.clock()) ||
                                  !cubit.state.permitsSelection ||
                                  !identical(cubit.state.snapshot, snapshot)) {
                                return;
                              }
                              onSelect!(
                                TrufiBolVehicleSelection(
                                  line: line,
                                  vehicle: vehicle,
                                  source: snapshot,
                                  useOriginReference: false,
                                  plannedBoardingPoint: cubit.boardingPoint,
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          );
          if (onSelect != null) return content;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(8),
            ),
            child: content,
          );
        },
      );
}
