import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import '../../l10n/home_screen_localizations.dart';
import 'departure_v2_cubit.dart';
import 'nearby_departures_panel.dart';
import 'vehicle_tracking_cubit.dart';

int _remainingEta(double etaMin, DateTime fetchedAt, DateTime now) {
  final elapsed = now.difference(fetchedAt).inMilliseconds.clamp(0, 1 << 53);
  return (etaMin - elapsed / 60000).clamp(0, double.infinity).ceil();
}

class ItineraryArrivalsV2 extends StatefulWidget {
  const ItineraryArrivalsV2({
    super.key,
    required this.cubit,
    this.onOpen,
    this.compact = true,
    this.selectionEnabled = false,
    this.onVehicleSelected,
  });
  final DepartureV2Cubit cubit;
  final VoidCallback? onOpen;
  final bool compact;
  final bool selectionEnabled;
  final ValueChanged<DepartureV2VehicleSelection>? onVehicleSelected;

  @override
  State<ItineraryArrivalsV2> createState() => _ItineraryArrivalsV2State();
}

class _ItineraryArrivalsV2State extends State<ItineraryArrivalsV2> {
  Timer? _expiry;
  Timer? _countdown;
  StreamSubscription<DepartureV2State>? _subscription;
  @override
  void initState() {
    super.initState();
    _listen();
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _listen() {
    _subscription = widget.cubit.stream.listen(_schedule);
    _schedule(widget.cubit.state);
  }

  void _schedule(DepartureV2State state) {
    _expiry?.cancel();
    final now = widget.cubit.clock();
    DateTime? next;
    for (final route in state.routes.values) {
      final expiry = route.snapshot.expiresAt;
      if (expiry.isAfter(now) && (next == null || expiry.isBefore(next))) {
        next = expiry;
      }
    }
    if (next != null) {
      _expiry = Timer(next.difference(now), () {
        if (!mounted) return;
        setState(() {});
        _schedule(widget.cubit.state);
      });
    }
  }

  @override
  void didUpdateWidget(covariant ItineraryArrivalsV2 oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cubit != widget.cubit) {
      _expiry?.cancel();
      _subscription?.cancel();
      _listen();
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _countdown?.cancel();
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<DepartureV2Cubit, DepartureV2State>(
    bloc: widget.cubit,
    builder: (context, state) {
      final l10n = HomeScreenLocalizations.of(context);
      final children = <Widget>[
        if (widget.compact)
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.trufiBolVehicleWait,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: l10n.trufiBolRefresh,
                onPressed: state.loading ? null : widget.cubit.refresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        if (state.loading)
          LinearProgressIndicator(semanticsLabel: l10n.trufiBolLoading),
        if (state.error != null)
          Text(switch (state.error!.kind) {
            TrufiBolErrorKind.unauthorized => l10n.trufiBolUnauthorized,
            TrufiBolErrorKind.rateLimited => l10n.trufiBolRateLimited,
            TrufiBolErrorKind.notFound => l10n.trufiBolNotFound,
            _ => l10n.trufiBolError,
          }),
        for (final route in widget.cubit.activeRoutes.values) ...[
          if (route.result.error != null)
            Text(l10n.trufiBolNotFound)
          else ...[
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                RouteBadge(
                  label: route.result.line ?? '',
                  color: Theme.of(context).colorScheme.primary,
                  variant: RouteBadgeVariant.chip,
                ),
                if (route.result.to != null)
                  Text(
                    route.result.to!,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
              ],
            ),
            if (route.isStaleAt(widget.cubit.clock())) Text(l10n.trufiBolStale),
            if (route.hasNoVehicles) Text(l10n.trufiBolEmpty),
            for (final vehicle in route.result.next)
              if (!widget.selectionEnabled)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      TrufiBolPlate(plate: vehicle.plate),
                      TrufiBolEta(
                        etaMin: _remainingEta(
                          vehicle.etaMin,
                          route.snapshot.fetchedAt,
                          widget.cubit.clock(),
                        ),
                        available: !route.isStaleAt(widget.cubit.clock()),
                      ),
                    ],
                  ),
                )
              else
                Card(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TrufiBolPlate(plate: vehicle.plate),
                        TrufiBolEta(
                          etaMin: _remainingEta(
                            vehicle.etaMin,
                            route.snapshot.fetchedAt,
                            widget.cubit.clock(),
                          ),
                          available: !route.isStaleAt(widget.cubit.clock()),
                        ),
                        FilledButton(
                          onPressed:
                              widget.cubit.canSelectVehicle(route, vehicle)
                              ? () {
                                  if (widget.cubit.selectVehicle(
                                    route,
                                    vehicle,
                                  )) {
                                    widget.onVehicleSelected?.call(
                                      widget.cubit.state.selectedVehicle!,
                                    );
                                  }
                                }
                              : null,
                          child: Text(l10n.trufiBolSelect),
                        ),
                      ],
                    ),
                  ),
                ),
            if (route.snapshot.data.walk case final walk?)
              Text(
                l10n.trufiBolWalk(walk.distanceM.round(), walk.walkMin.ceil()),
              ),
          ],
        ],
        if (widget.onOpen != null && widget.cubit.activeRoutes.isNotEmpty)
          TextButton.icon(
            onPressed: widget.onOpen,
            icon: const Icon(Icons.departure_board),
            label: Text(l10n.trufiBolViewArrivals),
          ),
      ];
      final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      );
      return widget.compact
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(8),
              ),
              child: content,
            )
          : content;
    },
  );
}

class DepartureV2SelectedVehiclePanel extends StatefulWidget {
  const DepartureV2SelectedVehiclePanel({
    super.key,
    required this.cubit,
    required this.onStop,
    this.tracking,
    this.onTripCompleted,
  });

  final DepartureV2Cubit cubit;
  final VoidCallback onStop;
  final VehicleTrackingCubit? tracking;
  final ValueChanged<DepartureV2VehicleSelection>? onTripCompleted;

  @override
  State<DepartureV2SelectedVehiclePanel> createState() =>
      _DepartureV2SelectedVehiclePanelState();
}

class _DepartureV2SelectedVehiclePanelState
    extends State<DepartureV2SelectedVehiclePanel> {
  Timer? _expiry;
  Timer? _countdown;
  StreamSubscription<DepartureV2State>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = widget.cubit.stream.listen(_schedule);
    _schedule(widget.cubit.state);
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _schedule(DepartureV2State state) {
    _expiry?.cancel();
    final expiry = state.selectedVehicle?.snapshot.expiresAt;
    if (expiry != null && expiry.isAfter(widget.cubit.clock())) {
      _expiry = Timer(expiry.difference(widget.cubit.clock()), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _countdown?.cancel();
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<DepartureV2Cubit, DepartureV2State>(
        bloc: widget.cubit,
        builder: (context, state) {
          final selected = state.selectedVehicle;
          if (selected == null) return const SizedBox.shrink();
          final l10n = HomeScreenLocalizations.of(context);
          final stale = selected.isStaleAt(widget.cubit.clock());
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TrufiBolPlate(plate: selected.vehicle.plate, prominent: true),
                  TrufiBolEta(
                    etaMin: _remainingEta(
                      selected.vehicle.etaMin,
                      selected.snapshot.fetchedAt,
                      widget.cubit.clock(),
                    ),
                    available: !stale && !selected.missing,
                    prominent: true,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  RouteBadge(
                    label: selected.result.line ?? '',
                    color: Theme.of(context).colorScheme.primary,
                    variant: RouteBadgeVariant.chip,
                  ),
                  if (selected.result.to case final to?) Text(to),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(
                    Icons.place_outlined,
                    size: 20,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(l10n.trufiBolBoarding)),
                ],
              ),
              if (selected.snapshot.data.walk case final walk?)
                Text(
                  l10n.trufiBolWalk(
                    walk.distanceM.round(),
                    walk.walkMin.ceil(),
                  ),
                ),
              if (widget.tracking != null &&
                  widget.tracking!.config.gpsTrackingEnabled &&
                  widget.tracking!.gpsUnavailable)
                Text(l10n.trufiBolLocationUnavailable),
              if (selected.missing) Text(l10n.trufiBolNotFound),
              if (stale) Text(l10n.trufiBolStale),
              if (widget.onTripCompleted != null)
                FilledButton(
                  onPressed: () => widget.onTripCompleted!(selected),
                  child: const Text('Finalicé mi viaje'),
                ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: widget.cubit.clearVehicleSelection,
                    child: Text(l10n.trufiBolChange),
                  ),
                  FilledButton.tonal(
                    onPressed: widget.onStop,
                    child: Text(l10n.trufiBolStopWaiting),
                  ),
                ],
              ),
            ],
          );
        },
      );
}
