import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'departure_v2_cubit.dart';

bool sameTrufiBolV2TrackedVehicle(
  DepartureV2VehicleSelection selected,
  DepartureV2VehicleSelection previous,
) =>
    identical(selected.context.itinerary, previous.context.itinerary) &&
    selected.osm == previous.osm &&
    normalizeTrufiBolPlate(selected.vehicle.plate) ==
        normalizeTrufiBolPlate(previous.vehicle.plate);

bool trufiBolV2ApproachNeedsRefresh(
  DepartureV2VehicleSelection selected,
  DepartureV2VehicleSelection previous,
) =>
    selected.board.lat != previous.board.lat ||
    selected.board.lon != previous.board.lon ||
    !identical(
      selected.context.identity.geometry,
      previous.context.identity.geometry,
    );
