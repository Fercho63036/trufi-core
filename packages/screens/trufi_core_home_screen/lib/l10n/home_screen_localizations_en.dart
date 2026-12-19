// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'home_screen_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class HomeScreenLocalizationsEn extends HomeScreenLocalizations {
  HomeScreenLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get menuHome => 'Home';

  @override
  String get searchOrigin => 'Select origin';

  @override
  String get searchDestination => 'Select destination';

  @override
  String get selectLocations => 'Select origin and destination to find routes';

  @override
  String get noRoutesFound =>
      'No public transit routes found for this trip. This may be due to the selected time or lack of coverage between these points. Try a different time or destination.';

  @override
  String get noRoutesFoundShort => 'No routes found for this trip';

  @override
  String get errorNoRoutes => 'Error loading routes';

  @override
  String get originDestinationTooClose =>
      'You are very close to your destination. Walking is the fastest option.';

  @override
  String durationMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String durationHoursMinutes(int hours, int minutes) {
    return '${hours}h ${minutes}min';
  }

  @override
  String distanceMeters(int meters) {
    return '$meters m';
  }

  @override
  String distanceKilometers(String km) {
    return '$km km';
  }

  @override
  String get walk => 'Walk';

  @override
  String transfers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transfers',
      one: '1 transfer',
      zero: 'No transfers',
    );
    return '$_temp0';
  }

  @override
  String departureAt(String time) {
    return 'Departure at $time';
  }

  @override
  String arrivalAt(String time) {
    return 'Arrival at $time';
  }

  @override
  String get yourLocation => 'Your Location';

  @override
  String get chooseOnMap => 'Choose on Map';

  @override
  String get confirmLocation => 'Confirm Location';

  @override
  String get selectedLocation => 'Selected Location';

  @override
  String get setAsOrigin => 'Set as Origin';

  @override
  String get setAsDestination => 'Set as Destination';

  @override
  String get shareRoute => 'Share route';

  @override
  String shareRouteTitle(String appName) {
    return '$appName - Shared route';
  }

  @override
  String shareRouteOrigin(String location) {
    return 'Origin: $location';
  }

  @override
  String shareRouteDestination(String location) {
    return 'Destination: $location';
  }

  @override
  String shareRouteDate(String date) {
    return 'Date: $date';
  }

  @override
  String shareRouteTimes(String departure, String arrival) {
    return 'Departure: $departure → Arrival: $arrival';
  }

  @override
  String shareRouteDuration(String duration) {
    return 'Duration: $duration';
  }

  @override
  String shareRouteItinerary(String summary) {
    return 'Route: $summary';
  }

  @override
  String get shareRouteOpenInApp => 'Open in app:';

  @override
  String get tripDetails => 'Trip Details';

  @override
  String get departure => 'Departure';

  @override
  String get arrival => 'Arrival';

  @override
  String get totalDistance => 'Distance';

  @override
  String get walking => 'Walking';

  @override
  String get tripSteps => 'Trip Steps';

  @override
  String get towards => 'Towards';

  @override
  String get stops => 'stops';

  @override
  String get bike => 'Bike';

  @override
  String get train => 'Train';

  @override
  String get transfersLabel => 'Transfers';

  @override
  String operatedBy(String agency) {
    return 'Operated by $agency';
  }

  @override
  String get viewFares => 'View fares';

  @override
  String co2Emissions(String grams) {
    return '${grams}g CO₂';
  }

  @override
  String get locationPermissionTitle => 'Location Permission';

  @override
  String get locationPermissionDeniedMessage =>
      'Location permission is permanently denied. Please enable it in your device settings to use this feature.';

  @override
  String get locationDisabledTitle => 'Location Disabled';

  @override
  String get locationDisabledMessage =>
      'Location services are disabled on your device. Please enable them to use this feature.';

  @override
  String get buttonCancel => 'Cancel';

  @override
  String get buttonOpenSettings => 'Open Settings';

  @override
  String get buttonApply => 'Apply';

  @override
  String get searchForRoute => 'Search for a route';

  @override
  String get searchForRouteHint =>
      'Enter origin and destination to find routes';

  @override
  String get tooltipShare => 'Share';

  @override
  String get tooltipClose => 'Close';

  @override
  String get leaveNow => 'Leave now';

  @override
  String get departAt => 'Depart at...';

  @override
  String departAtTime(String time) {
    return 'Depart $time';
  }

  @override
  String get arriveBy => 'Arrive by...';

  @override
  String arriveByTime(String time) {
    return 'Arrive by $time';
  }

  @override
  String get today => 'Today';

  @override
  String get tomorrow => 'Tomorrow';

  @override
  String tomorrowWithTime(String time) {
    return 'Tomorrow $time';
  }

  @override
  String get whenDoYouWantToTravel => 'When do you want to travel?';

  @override
  String routesFound(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count routes found',
      one: '1 route found',
    );
    return '$_temp0';
  }

  @override
  String get monthJan => 'Jan';

  @override
  String get monthFeb => 'Feb';

  @override
  String get monthMar => 'Mar';

  @override
  String get monthApr => 'Apr';

  @override
  String get monthMay => 'May';

  @override
  String get monthJun => 'Jun';

  @override
  String get monthJul => 'Jul';

  @override
  String get monthAug => 'Aug';

  @override
  String get monthSep => 'Sep';

  @override
  String get monthOct => 'Oct';

  @override
  String get monthNov => 'Nov';

  @override
  String get monthDec => 'Dec';

  @override
  String get buttonGo => 'Go';

  @override
  String get buttonDetails => 'Details';

  @override
  String get buttonTryAgain => 'Try again';

  @override
  String get buttonReset => 'Reset';

  @override
  String get routeSettings => 'Route Settings';

  @override
  String get wheelchairAccessible => 'Wheelchair accessible';

  @override
  String get wheelchairAccessibleOn => 'Routes avoid stairs and steep slopes';

  @override
  String get wheelchairAccessibleOff => 'Include all routes';

  @override
  String get walkingSpeed => 'Walking speed';

  @override
  String get speedSlow => 'Slow';

  @override
  String get speedNormal => 'Normal';

  @override
  String get speedFast => 'Fast';

  @override
  String get maxWalkDistance => 'Maximum walking distance';

  @override
  String get noLimit => 'No limit';

  @override
  String get transportModes => 'Transport modes';

  @override
  String get modeTransit => 'Transit';

  @override
  String get modeBicycle => 'Bicycle';

  @override
  String get exitNavigation => 'Exit Navigation';

  @override
  String get exitNavigationTitle => 'Exit Navigation?';

  @override
  String get exitNavigationMessage =>
      'Are you sure you want to stop navigating this route?';

  @override
  String get buttonExit => 'Exit';

  @override
  String get arrivedMessage => 'You have arrived!';

  @override
  String get buttonRetry => 'Retry';

  @override
  String get buttonSettings => 'Settings';

  @override
  String get findingRoutes => 'Finding routes...';

  @override
  String departsAt(String time) {
    return 'Departs $time';
  }

  @override
  String get routingProvider => 'Routing Provider';

  @override
  String get autoFallback => 'Auto fallback';

  @override
  String get autoFallbackDescription =>
      'Try online first, use offline if it fails';

  @override
  String get engineOnlineName => 'Online';

  @override
  String get engineOnlineDescription =>
      'OpenTripPlanner 2.8. Real-time routing with detailed walking directions.';

  @override
  String get engineOfflineName => 'Offline';

  @override
  String get engineOfflineDescription =>
      'GTFS-based routing. Works without internet.';

  @override
  String get limitationRequiresInternet => 'Requires internet';

  @override
  String get limitationSlower => 'Slower response';

  @override
  String get limitationNoWalkingRoute => 'No walking route on map';

  @override
  String get estimatedTimesDisclaimer =>
      'Travel times are estimated and may vary due to traffic';

  @override
  String get liveVehiclesTitle => 'Live buses';

  @override
  String get liveVehiclesSubtitle =>
      'Show the live position of buses on the map';

  @override
  String get liveVehiclesEnable => 'Enable';

  @override
  String get liveVehiclesStateOn => 'On';

  @override
  String get liveVehiclesStateOff => 'Off';

  @override
  String get liveVehicleTitle => 'Live bus';

  @override
  String liveVehicleRouteTitle(String route) {
    return 'Route $route';
  }

  @override
  String get liveVehicleLiveBadge => 'LIVE';

  @override
  String liveVehicleSpeed(int speed) {
    return '$speed km/h';
  }

  @override
  String liveVehicleUpdatedSeconds(int seconds) {
    return 'Updated $seconds s ago';
  }

  @override
  String liveVehicleUpdatedMinutes(int minutes) {
    return 'Updated $minutes min ago';
  }

  @override
  String get placeOrigin => 'Origin';

  @override
  String get placeDestination => 'Destination';

  @override
  String providerNoOptions(String provider) {
    return 'The \"$provider\" provider has no configurable options.';
  }

  @override
  String get resolvingLocation => 'Finding place name…';

  @override
  String get copiedToClipboard => 'Copied';

  @override
  String get saveRoute => 'Save route';

  @override
  String get saveRouteName => 'Route name';

  @override
  String get buttonSave => 'Save';

  @override
  String routeSaved(String routeName) {
    return 'Route saved as \"$routeName\"';
  }

  @override
  String routeAlreadySaved(String routeName) {
    return 'This route is already saved as \"$routeName\"';
  }

  @override
  String etaArrivesIn(int minutes) {
    return 'Arrives in ~$minutes min';
  }

  @override
  String get etaUnavailable => 'Live ETA unavailable';

  @override
  String get etaLoading => 'Checking live ETA…';

  @override
  String get etaRefresh => 'Refresh';

  @override
  String etaRefreshCooldown(int seconds) {
    return 'Refresh available in $seconds s';
  }

  @override
  String etaUpdated(String time) {
    return 'Updated $time';
  }

  @override
  String get errorNoConnection =>
      'No internet connection. Check your connection and try again.';

  @override
  String get errorPlanFailed =>
      'We couldn\'t search for routes. Please try again.';

  @override
  String get etaNoneNearby => 'No buses nearby right now';

  @override
  String get liveDataTooltip => 'Live';

  @override
  String liveVehicleHeadsign(String headsign) {
    return 'Towards $headsign';
  }

  @override
  String outsideServiceArea(String name) {
    return 'You are outside $name';
  }

  @override
  String showServiceArea(String name) {
    return 'See $name';
  }

  @override
  String get outsideServiceAreaUnnamed => 'You are outside the service area';

  @override
  String get showServiceAreaUnnamed => 'See the service area';

  @override
  String get trufiBolArrivals => 'Upcoming arrivals';

  @override
  String get trufiBolNotices => 'Transport notices';

  @override
  String get trufiBolClose => 'Close';

  @override
  String get trufiBolRefresh => 'Refresh';

  @override
  String trufiBolPlate(String plate) {
    return 'Plate: $plate';
  }

  @override
  String get trufiBolLocationUnavailable => 'Location temporarily unavailable';

  @override
  String get trufiBolUnavailable => 'Arrival temporarily unavailable';

  @override
  String get trufiBolLoading => 'Updating arrivals';

  @override
  String trufiBolUpdated(String date) {
    return 'Last checked: $date';
  }

  @override
  String get trufiBolStale => 'Last available estimate';

  @override
  String get trufiBolUnauthorized => 'We could not access arrivals.';

  @override
  String get trufiBolRateLimited => 'Update pending.';

  @override
  String get trufiBolNotFound => 'No new information.';

  @override
  String get trufiBolError => 'We could not update arrivals.';

  @override
  String trufiBolRetryAfter(String date) {
    return 'Next attempt no earlier than $date (Bolivia).';
  }

  @override
  String get trufiBolEmpty => 'No nearby vehicles.';

  @override
  String get trufiBolOutbound => 'Outbound';

  @override
  String get trufiBolReturn => 'Return';

  @override
  String trufiBolVariant(String osm) {
    return 'OSM variant $osm';
  }

  @override
  String trufiBolWalk(int meters, int minutes) {
    return '≈ $meters m · $minutes min walk';
  }

  @override
  String get trufiBolNoStop => 'No confirmed boarding point.';

  @override
  String get trufiBolArriving => 'Arriving (estimated)';

  @override
  String trufiBolEta(int minutes) {
    return 'Estimated arrival in $minutes min';
  }

  @override
  String get trufiBolReachable =>
      'The query estimates you might reach the point on foot; this is not guaranteed.';

  @override
  String get trufiBolUnreachable =>
      'The query estimates you would not reach the point before this vehicle.';

  @override
  String get trufiBolReachUnknown =>
      'No estimate of whether you can catch this vehicle.';

  @override
  String get trufiBolSimulated => 'Simulated test vehicle (SIM).';

  @override
  String get trufiBolUseReference => 'Wait using this location as a reference';

  @override
  String get trufiBolSelect => 'Wait for this vehicle';

  @override
  String get trufiBolReference => 'Your reference · boarding unconfirmed';

  @override
  String get trufiBolBoarding => 'Boarding point on the map';

  @override
  String get trufiBolExactReference =>
      'Updates at the chosen fixed point, without radius (street tolerance ±15 m). A different point requires a new selection.';

  @override
  String get trufiBolMissing => 'No new information.';

  @override
  String get trufiBolEstimate =>
      'ETA is an estimate. Vehicle GPS positions are unavailable; the walking catchability estimate is not updated here either.';

  @override
  String get trufiBolChange => 'Change vehicle or point';

  @override
  String get trufiBolNoNotices => 'No notices reported for these filters.';

  @override
  String get trufiBolNoticeBlock => 'Road block';

  @override
  String get trufiBolNoticeDetour => 'Detour';

  @override
  String get trufiBolNoticeMarket => 'Street market';

  @override
  String get trufiBolNoticeWorks => 'Roadworks';

  @override
  String get trufiBolNoticeEvent => 'Event';

  @override
  String get trufiBolNoticeMessage => 'Message';

  @override
  String get trufiBolNoticeOther => 'Other';

  @override
  String get trufiBolExpired => 'Validity ended';

  @override
  String get trufiBolUpcoming => 'Upcoming';

  @override
  String get trufiBolActive => 'Active';

  @override
  String trufiBolValidFrom(String date) {
    return 'From $date (Bolivia)';
  }

  @override
  String trufiBolValidTo(String date) {
    return 'Until $date (Bolivia)';
  }

  @override
  String get trufiBolOpenEnded => 'No known end date';

  @override
  String get trufiBolLocating => 'Getting passenger location…';

  @override
  String get trufiBolPermissionDenied => 'Location permission denied.';

  @override
  String get trufiBolPermissionPermanent =>
      'Location permission blocked. You can enable it in app settings.';

  @override
  String get trufiBolLocationDisabled => 'Device location is disabled.';

  @override
  String get trufiBolLocationError =>
      'We could not get your location. Please try again.';

  @override
  String get trufiBolLocationAction => 'Enable location or retry';

  @override
  String get trufiBolSearchHere => 'Search from my current location';

  @override
  String get trufiBolWaiting => 'Waiting for your trufi';

  @override
  String get trufiBolStopWaiting => 'Stop waiting';

  @override
  String get trufiBolYouAreHere => 'You are here';

  @override
  String get trufiBolRecenter => 'Recenter waiting point';

  @override
  String get trufiBolNoticesReferencePoint =>
      'Notices for the reference location';

  @override
  String get trufiBolNoticesError => 'We could not update notices.';

  @override
  String get trufiBolNoticesLoading => 'Updating notices';

  @override
  String get trufiBolNoticesStale => 'Last available information';

  @override
  String trufiBolAlternative(int number) {
    return 'Route option $number';
  }

  @override
  String get trufiBolVehicleWait => 'Vehicle wait';

  @override
  String get trufiBolViewArrivals => 'View upcoming arrivals';
}
