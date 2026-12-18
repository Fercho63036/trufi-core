import '../models/data_snapshot.dart';
import '../models/departure_v2_response.dart';

/// Independent V2 capability. Existing V1 implementers remain source compatible.
abstract interface class TrufiBolDeparturesV2Repository {
  /// lat/lon are the selected origin. fromLat/fromLon are optional current GPS
  /// coordinates, supplied together. Does not read GPS or fall back to V1.
  Future<DataSnapshot<DepartureV2Response>> getDeparturesV2({
    required double lat,
    required double lon,
    required List<int> osm,
    double? fromLat,
    double? fromLon,
    bool refresh = false,
  });
}
