import 'dart:async';

import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'home_screen_trufibol_config.dart';
import 'trufibol_polling_cubit.dart';

class TrufiBolNoticesV2Cubit extends TrufiBolPollingCubit<NoticesV2Response> {
  TrufiBolNoticesV2Cubit(this.config, {this.updatePoint})
    : super(interval: const Duration(seconds: 60), clock: config.clock);
  final HomeScreenTrufiBolConfig config;
  final Future<void> Function()? updatePoint;
  @override
  bool get preserveQueryInterval => true;
  @override
  bool get pollWithoutPoint =>
      updatePoint != null && config.repository is TrufiBolNoticesV2Repository;
  @override
  Future<void>? prepareRefresh() => updatePoint?.call();
  Timer? _validity;
  double? _lat, _lon;
  @override
  bool get invalidateOnPause => true;
  @override
  bool get ready =>
      _lat != null &&
      _lon != null &&
      config.repository is TrufiBolNoticesV2Repository;

  void setPoint(double? lat, double? lon) {
    if (_lat == lat && _lon == lon) return;
    _validity?.cancel();
    _lat = lat;
    _lon = lon;
    resetQuery();
  }

  @override
  Future<DataSnapshot<NoticesV2Response>> read({required bool refresh}) =>
      (config.repository as TrufiBolNoticesV2Repository).getNoticesV2(
        lat: _lat!,
        lon: _lon!,
        refresh: refresh,
      );

  @override
  void setActive(bool value) {
    super.setActive(value);
    _scheduleValidity(state.snapshot);
  }

  @override
  void received(DataSnapshot<NoticesV2Response> snapshot) =>
      _scheduleValidity(snapshot);

  // Local validity labels change at their boundary, without an API request.
  void _scheduleValidity(DataSnapshot<NoticesV2Response>? snapshot) {
    _validity?.cancel();
    if (!active || isClosed || snapshot == null) return;
    final now = clock();
    final boundaries = [
      for (final notice in snapshot.data.notices) ...[
        if (notice.validFrom.isAfter(now)) notice.validFrom,
        if (notice.validTo != null &&
            notice.validTo!.add(const Duration(days: 1)).isAfter(now))
          notice.validTo!.add(const Duration(days: 1)),
      ],
    ]..sort();
    if (boundaries.isEmpty) return;
    _validity = Timer(boundaries.first.difference(now), () {
      if (isClosed || !active) return;
      emit(
        TrufiBolLoadState(
          snapshot: state.snapshot,
          error: state.error,
          loading: state.loading,
          stale: state.snapshot?.isStaleAt(clock()) ?? false,
          attempted: state.attempted,
        ),
      );
      _scheduleValidity(state.snapshot);
    });
  }

  @override
  Future<void> close() {
    _validity?.cancel();
    return super.close();
  }
}
