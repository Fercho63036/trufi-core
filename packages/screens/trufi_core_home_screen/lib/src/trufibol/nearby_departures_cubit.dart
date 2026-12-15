import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'home_screen_trufibol_config.dart';
import 'trufibol_polling_cubit.dart';

class NearbyDeparturesCubit extends TrufiBolPollingCubit<DepartureResponse> {
  NearbyDeparturesCubit(this.config)
    : super(interval: config.pollingInterval, clock: config.clock);

  final HomeScreenTrufiBolConfig config;
  @override
  bool get refreshAtExpiry => true;
  double? _lat;
  double? _lon;
  @override
  bool get ready => _lat != null;

  void clearOrigin() {
    _lat = null;
    _lon = null;
    resetQuery();
  }

  void setOrigin(double lat, double lon) {
    if (!validTrufiBolCoordinates(lat, lon)) {
      throw ArgumentError('Invalid passenger location');
    }
    _lat = lat;
    _lon = lon;
    resetQuery();
  }

  @override
  Future<DataSnapshot<DepartureResponse>> read({required bool refresh}) =>
      config.repository.getDepartures(
        lat: _lat!,
        lon: _lon!,
        radius: config.radius,
        refresh: refresh,
      );
}
