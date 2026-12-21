import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

/// Presentation state only: the repository remains the sole cache/transport.
class TrufiBolLoadState<T> {
  const TrufiBolLoadState({
    this.snapshot,
    this.error,
    this.loading = false,
    this.stale = false,
    this.attempted = false,
  });

  final DataSnapshot<T>? snapshot;
  final TrufiBolException? error;
  final bool loading;
  final bool stale;
  final bool attempted;
  bool get authorizationRequired =>
      error?.kind == TrufiBolErrorKind.unauthorized;
  bool get permitsSelection =>
      error == null ||
      (error!.allowsStale && error!.kind != TrufiBolErrorKind.invalidResponse);
}

/// Internal copy for transitions that keep the snapshot and error unchanged.
/// The package entry point exports the state type, but not this extension.
extension TrufiBolLoadStateCopy<T> on TrufiBolLoadState<T> {
  TrufiBolLoadState<T> copyWith({
    bool? loading,
    bool? stale,
    bool? attempted,
  }) => TrufiBolLoadState<T>(
    snapshot: snapshot,
    error: error,
    loading: loading ?? this.loading,
    stale: stale ?? this.stale,
    attempted: attempted ?? this.attempted,
  );
}

/// One-shot UI scheduling, not transport retry/backoff. All reads go through
/// the injected repository and retain its guards, quota and Retry-After.
abstract class TrufiBolPollingCubit<T> extends Cubit<TrufiBolLoadState<T>> {
  TrufiBolPollingCubit({required this.interval, required this.clock})
    : super(const TrufiBolLoadState());

  final Duration interval;
  final TrufiBolClock clock;
  Timer? _poll;
  Timer? _expiry;
  bool _active = false;
  bool _busy = false;
  int _generation = 0;
  DateTime? _nextPollAt;
  DateTime? _queryRetryAt;

  /// Notices keep their interval even when the requested coordinates change.
  bool get preserveQueryInterval => false;
  bool get pollWithoutPoint => false;
  Future<void>? prepareRefresh() => null;

  void _rememberRetry(TrufiBolException? error) {
    final retry = error?.retryAt;
    if (preserveQueryInterval &&
        retry != null &&
        (_queryRetryAt == null || retry.isAfter(_queryRetryAt!))) {
      _queryRetryAt = retry;
    }
  }

  bool get ready => true;

  /// Arrivals can refresh at expiry; other resources retain their interval.
  bool get refreshAtExpiry => false;

  /// Invalidate a tracking session when it is stopped, without affecting
  /// other consumers that intentionally keep a paused request alive.
  bool get invalidateOnPause => false;
  bool get active => _active;
  Future<DataSnapshot<T>> read({required bool refresh});

  void setActive(bool value) {
    if (isClosed || _active == value) return;
    _active = value;
    if (!value && invalidateOnPause) {
      _generation++;
      if (preserveQueryInterval && state.loading) {
        emit(state.copyWith(loading: false));
      }
    }
    _poll?.cancel();
    _expiry?.cancel();
    if (value) {
      _updateExpiry();
      _resume();
    }
  }

  void _resume() {
    if (_busy) return;
    if (state.error?.kind == TrufiBolErrorKind.invalidRequest ||
        state.error?.kind == TrufiBolErrorKind.notFound ||
        state.error?.kind == TrufiBolErrorKind.disposed) {
      return;
    }
    if (_nextPollAt == null || !clock().isBefore(_nextPollAt!)) {
      unawaited(refresh());
    } else {
      _schedule();
    }
  }

  /// A new explicit query cannot inherit an old query's data.
  void resetQuery() {
    if (isClosed) return;
    _generation++;
    if (!preserveQueryInterval) _nextPollAt = null;
    _poll?.cancel();
    _expiry?.cancel();
    emit(
      TrufiBolLoadState(
        error:
            preserveQueryInterval &&
                (state.authorizationRequired || state.error?.retryAt != null)
            ? state.error
            : null,
      ),
    );
    if (_active) _resume();
  }

  Future<void> refresh() async {
    if (isClosed ||
        !_active ||
        (!ready && !pollWithoutPoint) ||
        _busy ||
        state.authorizationRequired) {
      return;
    }
    final retryAt = _queryRetryAt ?? state.error?.retryAt;
    if (preserveQueryInterval &&
        _nextPollAt != null &&
        clock().isBefore(_nextPollAt!)) {
      if (!(_poll?.isActive ?? false)) _schedule();
      return;
    }
    if (retryAt != null && clock().isBefore(retryAt)) {
      // A blocked manual tap must not postpone an already scheduled retry.
      if (!(_poll?.isActive ?? false)) _schedule();
      return;
    }
    _poll?.cancel();
    _busy = true;
    try {
      final preparation = prepareRefresh();
      if (preparation != null) await preparation;
    } catch (_) {
      _busy = false;
      if (!isClosed && _active) {
        emit(
          const TrufiBolLoadState(
            error: TrufiBolException(TrufiBolErrorKind.invalidResponse),
            attempted: true,
          ),
        );
        _nextPollAt = clock().add(interval);
        _schedule();
      }
      return;
    }
    if (isClosed || !_active || !ready || state.authorizationRequired) {
      _busy = false;
      if (!isClosed && _active) {
        if (!ready && pollWithoutPoint) _nextPollAt = clock().add(interval);
        _schedule();
      }
      return;
    }
    final generation = _generation;
    final previous = state.snapshot;
    final attempted = state.attempted;
    emit(
      state.copyWith(
        loading: true,
        stale: previous?.isStaleAt(clock()) ?? false,
        attempted: true,
      ),
    );
    try {
      final snapshot = await read(refresh: attempted);
      _rememberRetry(snapshot.refreshError);
      if (!_accept(generation)) return;
      received(snapshot);
      emit(
        TrufiBolLoadState(
          snapshot: snapshot,
          error: snapshot.refreshError,
          stale: snapshot.isStaleAt(clock()),
          attempted: true,
        ),
      );
    } on TrufiBolException catch (error) {
      _rememberRetry(error);
      if (!_accept(generation)) return;
      emit(
        TrufiBolLoadState(
          snapshot: previous,
          error: error,
          stale: previous?.isStaleAt(clock()) ?? false,
          attempted: true,
        ),
      );
    } catch (_) {
      if (!_accept(generation)) return;
      emit(
        TrufiBolLoadState(
          snapshot: previous,
          error: const TrufiBolException(TrufiBolErrorKind.invalidResponse),
          stale: previous?.isStaleAt(clock()) ?? false,
          attempted: true,
        ),
      );
    } finally {
      _busy = false;
      // A lifecycle pause does not abandon the query. Account for its pending
      // attempt even while hidden, without starting another one. Only a query
      // reset or close invalidates that reply. Notices retain the deadline
      // across coordinate changes and lifecycle invalidation.
      if (!isClosed && (generation == _generation || preserveQueryInterval)) {
        _nextPollAt = clock().add(interval);
        final snapshot = state.snapshot;
        if (refreshAtExpiry &&
            state.error == null &&
            snapshot != null &&
            snapshot.expiresAt.isAfter(clock()) &&
            snapshot.expiresAt.isBefore(_nextPollAt!)) {
          _nextPollAt = snapshot.expiresAt;
        }
      }
      if (!isClosed && _active) {
        if (generation != _generation && !preserveQueryInterval) {
          unawaited(refresh());
        } else {
          _updateExpiry();
          _schedule();
        }
      }
    }
  }

  bool _accept(int generation) => !isClosed && generation == _generation;

  /// Hook for feature-specific selection; never invoked for obsolete replies.
  void received(DataSnapshot<T> snapshot) {}

  void _schedule() {
    _poll?.cancel();
    if (!_active ||
        (!ready && !pollWithoutPoint) ||
        isClosed ||
        state.authorizationRequired) {
      return;
    }
    final retry = _queryRetryAt ?? state.error?.retryAt;
    var delay = _nextPollAt?.difference(clock()) ?? interval;
    if (delay.isNegative) delay = Duration.zero;
    if (retry != null && retry.difference(clock()) > delay) {
      delay = retry.difference(clock());
    }
    if (state.error?.kind == TrufiBolErrorKind.invalidRequest ||
        state.error?.kind == TrufiBolErrorKind.notFound ||
        state.error?.kind == TrufiBolErrorKind.disposed) {
      return;
    }
    _poll = Timer(delay, () => unawaited(refresh()));
  }

  DateTime? get presentationExpiresAt => state.snapshot?.expiresAt;

  void _updateExpiry() {
    _expiry?.cancel();
    final deadline = presentationExpiresAt;
    if (deadline == null || !_active || isClosed) return;
    final stale = !clock().isBefore(deadline);
    if (stale != state.stale) {
      emit(state.copyWith(stale: stale));
    }
    if (!stale) {
      _expiry = Timer(deadline.difference(clock()), _updateExpiry);
    }
  }

  @override
  Future<void> close() {
    _generation++;
    _active = false;
    _poll?.cancel();
    _expiry?.cancel();
    return super.close();
  }
}
