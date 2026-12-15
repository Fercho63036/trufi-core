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
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.trufiBolVehicleWait,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (onSelect == null && vehicles.isNotEmpty) ...[
                TrufiBolPlate(plate: vehicles.first.$2.plate),
                TrufiBolEta(
                  etaMin: vehicles.first.$2.etaMin,
                  available:
                      !state.stale &&
                      !snapshot!.isStaleAt(cubit.config.clock()),
                ),
              ],
              TrufiBolStatus(
                state: state,
                onRefresh: cubit.refresh,
                showRefresh: showRefresh,
                stale: vehicles.isEmpty ? null : false,
              ),
              if (snapshot != null && vehicles.isEmpty && !state.loading)
                Text(l10n.trufiBolEmpty),
              if (onOpen != null)
                TextButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.departure_board),
                  label: Text(l10n.trufiBolViewArrivals),
                ),
              if (onSelect != null && snapshot != null)
                for (final (line, vehicle) in vehicles)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              RouteBadge(
                                label: line.line,
                                color: Theme.of(context).colorScheme.primary,
                                variant: RouteBadgeVariant.chip,
                              ),
                              Text(line.dest),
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
        },
      );
}
