import '../models/data_snapshot.dart';
import '../models/notices_v2_response.dart';

abstract interface class TrufiBolNoticesV2Repository {
  Future<DataSnapshot<NoticesV2Response>> getNoticesV2({
    required double lat,
    required double lon,
    bool refresh = false,
  });
}
