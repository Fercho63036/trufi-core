import 'package:trufi_core_utils/trufi_core_utils.dart';

import 'home_screen_trufibol_config.dart';

bool validTrufiBolNoticeFix(
  LocationResult? fix,
  DateTime Function() clock,
  Duration lifetime,
) {
  final timestamp = fix?.timestamp;
  final now = clock();
  return fix != null &&
      timestamp != null &&
      !timestamp.isAfter(now) &&
      now.difference(timestamp) < lifetime &&
      validTrufiBolCoordinates(fix.latitude, fix.longitude);
}

LocationResult? latestTrufiBolNoticeFix(
  LocationResult? current,
  LocationResult? renewed,
  DateTime Function() clock,
  Duration lifetime,
) {
  if (!validTrufiBolNoticeFix(current, clock, lifetime)) return renewed;
  if (!validTrufiBolNoticeFix(renewed, clock, lifetime)) return current;
  return renewed!.timestamp!.isAfter(current!.timestamp!) ? renewed : current;
}
