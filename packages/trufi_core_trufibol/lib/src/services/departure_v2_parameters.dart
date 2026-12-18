import '../models/trufibol_exception.dart';

/// Shared validation for both repository and direct HTTP consumers.
void validateDepartureV2Parameters(Map<String, String> params) {
  Never invalid() =>
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
  if (params.keys.any(
    (key) => !const {'lat', 'lon', 'osm', 'from_lat', 'from_lon'}.contains(key),
  )) {
    invalid();
  }
  void coordinates(String latKey, String lonKey) {
    final lat = double.tryParse(params[latKey] ?? '');
    final lon = double.tryParse(params[lonKey] ?? '');
    if (lat == null ||
        lon == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat < -90 ||
        lat > 90 ||
        lon < -180 ||
        lon > 180) {
      invalid();
    }
  }

  coordinates('lat', 'lon');
  if (params.containsKey('from_lat') || params.containsKey('from_lon')) {
    coordinates('from_lat', 'from_lon');
  }
  final ids = (params['osm'] ?? '').split(',');
  if (ids.isEmpty || ids.length > 20) invalid();
  for (final text in ids) {
    final id = int.tryParse(text);
    if (!RegExp(r'^\d+$').hasMatch(text) ||
        id == null ||
        id <= 0 ||
        id > 9007199254740991) {
      invalid();
    }
  }
}
