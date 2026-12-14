enum TrufiBolErrorKind {
  invalidRequest,
  unauthorized,
  notFound,
  rateLimited,
  server,
  network,
  timeout,
  invalidResponse,
  disposed,
}

/// Deliberately excludes server bodies, request URLs and credentials.
class TrufiBolException implements Exception {
  const TrufiBolException(this.kind, {this.statusCode, this.retryAt});

  final TrufiBolErrorKind kind;
  final int? statusCode;
  final DateTime? retryAt;

  bool get allowsStale => switch (kind) {
    TrufiBolErrorKind.rateLimited ||
    TrufiBolErrorKind.server ||
    TrufiBolErrorKind.network ||
    TrufiBolErrorKind.timeout ||
    TrufiBolErrorKind.invalidResponse => true,
    _ => false,
  };

  @override
  String toString() => 'TrufiBolException(${kind.name}, status: $statusCode)';
}
