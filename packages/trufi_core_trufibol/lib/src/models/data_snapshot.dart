import 'trufibol_exception.dart';

/// A cached value is never represented as a successful live refresh.
class DataSnapshot<T> {
  const DataSnapshot({
    required this.data,
    required this.fetchedAt,
    required this.expiresAt,
    this.fromCache = false,
    this.refreshError,
  });

  final T data;
  final DateTime fetchedAt;
  final DateTime expiresAt;
  final bool fromCache;
  final TrufiBolException? refreshError;

  bool isStaleAt(DateTime now) => !now.isBefore(expiresAt);

  DataSnapshot<T> cached({TrufiBolException? error}) => DataSnapshot(
    data: data,
    fetchedAt: fetchedAt,
    expiresAt: expiresAt,
    fromCache: true,
    refreshError: error,
  );
}
