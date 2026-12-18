import '../config/trufibol_config.dart';
import '../models/data_snapshot.dart';
import '../models/trufibol_exception.dart';

/// Internal bounded cache, with per-query in-flight request coalescing.
class ResourceCache {
  ResourceCache(this.clock, this.maxEntries);
  final TrufiBolClock clock;
  final int maxEntries;
  final Map<String, Object> _values = {};
  final Map<String, Object> _pending = {};
  int _generation = 0;

  Future<DataSnapshot<T>> read<T>({
    required String key,
    required Duration ttl,
    required Future<T> Function() fetch,
    required bool refresh,
    Duration Function(T data)? ttlFor,
  }) {
    final old = _values[key] as DataSnapshot<T>?;
    if (!refresh && old != null && !old.isStaleAt(clock())) {
      return Future.value(old.cached());
    }
    final pending = _pending[key] as Future<DataSnapshot<T>>?;
    if (pending != null) return pending;
    final generation = _generation;
    final future = _load<T>(old, ttl, fetch, ttlFor).then((value) {
      if (generation == _generation && !value.fromCache) {
        _values.remove(key);
        _values[key] = value;
        while (_values.length > maxEntries) {
          _values.remove(_values.keys.first);
        }
      }
      return value;
    });
    _pending[key] = future;
    // Do not discard an in-flight request added after a clear/rotation.
    return future.whenComplete(() {
      if (identical(_pending[key], future)) _pending.remove(key);
    });
  }

  Future<DataSnapshot<T>> _load<T>(
    DataSnapshot<T>? old,
    Duration ttl,
    Future<T> Function() fetch,
    Duration Function(T data)? ttlFor,
  ) async {
    try {
      final data = await fetch();
      final now = clock();
      return DataSnapshot(
        data: data,
        fetchedAt: now,
        expiresAt: now.add(ttlFor?.call(data) ?? ttl),
      );
    } on TrufiBolException catch (error) {
      if (old != null && error.allowsStale) return old.cached(error: error);
      rethrow;
    } on FormatException {
      const error = TrufiBolException(TrufiBolErrorKind.invalidResponse);
      if (old != null) return old.cached(error: error);
      throw error;
    }
  }

  void clear() {
    _generation++;
    _values.clear();
    _pending.clear();
  }
}
