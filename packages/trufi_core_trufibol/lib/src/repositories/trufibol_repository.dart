import '../models/data_snapshot.dart';
import '../models/gps_geojson.dart';
import '../models/departure_response.dart';
import '../models/notices_response.dart';
import '../models/trufibol_route.dart';

abstract interface class TrufiBolRepository {
  Future<DataSnapshot<DepartureResponse>> getDepartures({
    required double lat,
    required double lon,
    int? radius,
    int? osm,
    int? lineId,
    bool refresh = false,
  });

  Future<DataSnapshot<TrufiBolGpsSnapshot>> getVehiclePositions({
    required int osm,
    bool refresh = false,
  });

  Future<DataSnapshot<TrufiBolRouteGeometries>> getRouteGeometries({
    required int osm,
    bool refresh = false,
  });

  Future<DataSnapshot<List<TrufiBolRoute>>> getRoutes({bool refresh = false});

  Future<DataSnapshot<NoticesResponse>> getNotices({
    int? municipio,
    int? department,
    double? lat,
    double? lon,
    double? radiusKm,
    bool refresh = false,
  });

  /// Clears private values and explicitly unlocks a rejected authorization.
  void resetAuthorization();

  void dispose();
}
