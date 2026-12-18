import 'dart:async';

import '../config/trufibol_config.dart';
import '../models/trufibol_exception.dart';

/// Share one instance across clients that use the same network/IP context.
/// Limits apply only to requests made through this coordinator, not other apps.
class TrufiBolRequestCoordinator {
  TrufiBolRequestCoordinator({TrufiBolClock? clock})
    : _clock = clock ?? DateTime.now;

  final TrufiBolClock _clock;
  Future<void> _tail = Future.value();
  final List<DateTime> _requests = [];
  final Map<String, List<DateTime>> _keyRequests = {};
  final Map<String, List<DateTime>> _mailboxSubmissions = {};
  final Map<String, DateTime> _queries = {};
  final Map<String, _Backoff> _backoff = {};
  final Set<String> _unauthorized = {};
  DateTime? _retryAt;

  /// Use only after the host explicitly renews or revalidates authorization.
  void resetAuthorization() => _unauthorized.clear();

  void checkAuthorization(String credential) {
    if (_unauthorized.contains(credential)) {
      throw const TrufiBolException(
        TrufiBolErrorKind.unauthorized,
        statusCode: 401,
      );
    }
  }

  Future<T> run<T>(Future<T> Function(TrufiBolRequestSlot) action) async {
    final previous = _tail;
    final release = Completer<void>();
    _tail = release.future;
    await previous;
    final slot = TrufiBolRequestSlot();
    try {
      return await action(slot);
    } finally {
      // A timeout must not start another request while the old transport is
      // still alive. The caller receives the timeout without awaiting cleanup.
      final transport = slot.transport;
      if (transport == null) {
        release.complete();
      } else {
        unawaited(transport.then((_) => release.complete()));
      }
    }
  }

  void checkAndRecord({
    required String query,
    required String endpointScope,
    required String? credential,
    required Duration minimumInterval,
    String? secondaryQuery,
    Duration? secondaryInterval,
    String? mailboxSubmissionScope,
    int mailboxSubmissionLimit = 10,
  }) {
    final now = _clock();
    if (credential != null && _unauthorized.contains(credential)) {
      throw const TrufiBolException(
        TrufiBolErrorKind.unauthorized,
        statusCode: 401,
      );
    }
    final globalRetry = _retryAt;
    if (globalRetry != null && now.isBefore(globalRetry)) {
      throw TrufiBolException(
        TrufiBolErrorKind.rateLimited,
        retryAt: globalRetry,
      );
    }
    final backoff = _backoff[endpointScope];
    if (backoff != null && now.isBefore(backoff.until)) {
      throw TrufiBolException(backoff.kind, retryAt: backoff.until);
    }
    _queries.removeWhere((_, until) => !now.isBefore(until));
    final primaryUntil = _queries[query];
    final secondaryUntil = secondaryQuery == null
        ? null
        : _queries[secondaryQuery];
    final until = primaryUntil == null
        ? secondaryUntil
        : secondaryUntil == null || primaryUntil.isAfter(secondaryUntil)
        ? primaryUntil
        : secondaryUntil;
    if (until != null) {
      throw TrufiBolException(TrufiBolErrorKind.rateLimited, retryAt: until);
    }
    final cutoff = now.subtract(const Duration(minutes: 1));
    _requests.removeWhere((time) => !time.isAfter(cutoff));
    for (final times in _keyRequests.values) {
      times.removeWhere((time) => !time.isAfter(cutoff));
    }
    _keyRequests.removeWhere((_, times) => times.isEmpty);
    final keyTimes = credential == null
        ? null
        : (_keyRequests[credential] ??= []);
    if (_requests.length >= 600 ||
        (keyTimes != null && keyTimes.length >= 1200)) {
      final first = _requests.length >= 600 ? _requests.first : keyTimes!.first;
      throw TrufiBolException(
        TrufiBolErrorKind.rateLimited,
        retryAt: first.add(const Duration(minutes: 1)),
      );
    }
    if (mailboxSubmissionScope != null) {
      final hourAgo = now.subtract(const Duration(hours: 1));
      for (final times in _mailboxSubmissions.values) {
        times.removeWhere((time) => !time.isAfter(hourAgo));
      }
      _mailboxSubmissions.removeWhere((_, times) => times.isEmpty);
      final times = _mailboxSubmissions.putIfAbsent(
        mailboxSubmissionScope,
        () => [],
      );
      if (times.length >= mailboxSubmissionLimit) {
        throw TrufiBolException(
          TrufiBolErrorKind.rateLimited,
          retryAt: times.first.add(const Duration(hours: 1)),
        );
      }
      times.add(now);
    }
    _requests.add(now);
    keyTimes?.add(now);
    _queries[query] = now.add(minimumInterval);
    if (secondaryQuery != null && secondaryInterval != null) {
      _queries[secondaryQuery] = now.add(secondaryInterval);
    }
  }

  void deferQuery(String query, Duration duration) {
    final until = _clock().add(duration);
    final previous = _queries[query];
    if (previous == null || until.isAfter(previous)) _queries[query] = until;
  }

  void rejectAuthorization(String credential) => _unauthorized.add(credential);

  void rateLimit(Duration duration) {
    final until = _clock().add(duration);
    if (_retryAt == null || until.isAfter(_retryAt!)) _retryAt = until;
  }

  DateTime fail(String scope, TrufiBolErrorKind kind) {
    final count = ((_backoff[scope]?.count ?? 0) + 1).clamp(1, 6);
    final seconds = (15 * (1 << (count - 1))).clamp(15, 300);
    final until = _clock().add(Duration(seconds: seconds));
    _backoff[scope] = _Backoff(count, until, kind);
    return until;
  }

  void success(String scope) => _backoff.remove(scope);
}

/// Internal transport lifetime accounting; not exported by the package barrel.
class TrufiBolRequestSlot {
  Future<void>? transport;

  void holdUntil<T>(Future<T> pending) {
    transport = pending.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
  }
}

class _Backoff {
  const _Backoff(this.count, this.until, this.kind);
  final int count;
  final DateTime until;
  final TrufiBolErrorKind kind;
}
