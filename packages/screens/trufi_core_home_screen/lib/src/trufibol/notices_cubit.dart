import 'dart:async';

import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'home_screen_trufibol_config.dart';
import 'trufibol_polling_cubit.dart';

class TrufiBolNoticesCubit extends TrufiBolPollingCubit<NoticesResponse> {
  TrufiBolNoticesCubit(this.config)
    : super(interval: const Duration(minutes: 3), clock: config.clock);
  final HomeScreenTrufiBolConfig config;
  Timer? _validity;
  @override
  bool get ready {
    final area = config.notices;
    return area != null &&
        (area.municipio != null || area.department != null || area.lat != null);
  }

  @override
  Future<DataSnapshot<NoticesResponse>> read({required bool refresh}) {
    if (!ready) {
      throw StateError('V1 notices require an explicit area');
    }
    final area = config.notices!;
    return config.repository.getNotices(
      municipio: area.municipio,
      department: area.department,
      lat: area.lat,
      lon: area.lon,
      radiusKm: area.radiusKm,
      refresh: refresh,
    );
  }

  @override
  void setActive(bool value) {
    super.setActive(value);
    _scheduleValidity(state.snapshot);
  }

  @override
  void received(DataSnapshot<NoticesResponse> snapshot) =>
      _scheduleValidity(snapshot);

  // Local validity labels change at their boundary, without an API request.
  void _scheduleValidity(DataSnapshot<NoticesResponse>? snapshot) {
    _validity?.cancel();
    if (!active || isClosed || snapshot == null) return;
    final now = clock();
    final boundaries = [
      for (final notice in snapshot.data.notices) ...[
        if (notice.validFrom.isAfter(now)) notice.validFrom,
        if (notice.validTo != null && notice.validTo!.isAfter(now))
          notice.validTo!,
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
