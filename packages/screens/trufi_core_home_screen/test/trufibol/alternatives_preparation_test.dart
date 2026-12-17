import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/src/trufibol/alternatives_preparation.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_identity.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

import 'itinerary_integration_test.dart' show itinerary;

class FakeLocation extends LocationService {
  LocationPermissionStatus permission = LocationPermissionStatus.granted;
  LocationResult? fix = const LocationResult(latitude: -17.4, longitude: -66.2);
  LocationResult? tracked;
  bool fails = false;
  int reads = 0;
  @override
  LocationPermissionStatus? get lastPermissionStatus => permission;
  @override
  LocationResult? get currentLocation => tracked;
  @override
  Future<LocationResult?> getCurrentLocation({
    dynamic accuracy,
    Duration? timeout,
  }) async {
    reads++;
    if (fails) throw StateError('unavailable');
    return fix;
  }

  void update(LocationResult value) {
    tracked = value;
    notifyListeners();
  }

  void permissionChanged(LocationPermissionStatus value) {
    permission = value;
    notifyListeners();
  }
}

class FakeId implements DeviceIdService {
  bool fails = false;
  Completer<String>? delayed;
  @override
  Future<String> getDeviceId() async {
    if (fails) throw StateError('storage');
    if (delayed != null) return delayed!.future;
    return 'installation';
  }
}

class FakeResolver implements TrufiBolItineraryResolver {
  TrufiBolItineraryIdentity? identity = const TrufiBolItineraryIdentity(
    osm: 101,
  );
  Completer<TrufiBolItineraryIdentity?>? delayed;
  int calls = 0;
  @override
  Future<TrufiBolItineraryIdentity?> resolveLeg(Leg leg) {
    calls++;
    return delayed?.future ?? Future.value(identity);
  }
}

void main() {
  late FakeLocation location;
  late FakeId id;
  late FakeResolver resolver;
  late AlternativesPreparation preparation;
  setUp(() {
    location = FakeLocation();
    id = FakeId();
    resolver = FakeResolver();
    preparation = AlternativesPreparation(
      locationService: location,
      deviceIdService: id,
      resolver: resolver,
    );
  });
  tearDown(() {
    preparation.dispose();
    location.dispose();
  });

  test('remains inert until explicitly resumed and prepared', () async {
    await preparation.prepare(itinerary());
    preparation.resume();
    expect(resolver.calls, 0);
    expect(location.reads, 0);
    expect(preparation.status, AlternativesPreparationStatus.paused);
  });

  test('keeps user position separate from original boarding point', () async {
    final original = itinerary();
    preparation.resume();
    await preparation.prepare(original);
    expect(preparation.status, AlternativesPreparationStatus.ready);
    expect(preparation.context!.identity.osm, 101);
    expect(preparation.context!.userLocation, const LatLng(-17.4, -66.2));
    expect(preparation.context!.boardingPoint, const LatLng(-17.39, -66.15));
    expect(original.legs.first.fromPlace!.lat, -17.39);
    location.update(const LocationResult(latitude: -17.41, longitude: -66.21));
    expect(preparation.context, isNull);
    expect(
      preparation.status,
      AlternativesPreparationStatus.locationUnavailable,
    );
  });

  test(
    'reports absent route, permissions, missing location and storage errors',
    () async {
      final selected = itinerary();
      preparation.resume();
      resolver.identity = null;
      await preparation.prepare(selected);
      expect(
        preparation.status,
        AlternativesPreparationStatus.routeUnavailable,
      );
      resolver.identity = const TrufiBolItineraryIdentity(osm: 101);
      for (final status in [
        LocationPermissionStatus.denied,
        LocationPermissionStatus.deniedForever,
        LocationPermissionStatus.serviceDisabled,
      ]) {
        location.permission = status;
        await preparation.prepare(selected);
        expect(
          preparation.status,
          AlternativesPreparationStatus.locationUnavailable,
        );
        expect(preparation.permission, status);
      }
      location.permission = LocationPermissionStatus.granted;
      location.fix = null;
      await preparation.prepare(selected);
      expect(
        preparation.status,
        AlternativesPreparationStatus.locationUnavailable,
      );
      location.fails = true;
      await preparation.prepare(selected);
      expect(
        preparation.status,
        AlternativesPreparationStatus.locationUnavailable,
      );
      location.fails = false;
      location.fix = const LocationResult(latitude: -17.4, longitude: -66.2);
      id.fails = true;
      await preparation.prepare(selected);
      expect(
        preparation.status,
        AlternativesPreparationStatus.deviceIdUnavailable,
      );
    },
  );

  test(
    'deduplicates and discards results after pause or changed selection',
    () async {
      final selected = itinerary();
      preparation.resume();
      resolver.delayed = Completer();
      final first = preparation.prepare(selected);
      final duplicate = preparation.prepare(selected);
      expect(resolver.calls, 1);
      preparation.pause();
      resolver.delayed!.complete(const TrufiBolItineraryIdentity(osm: 101));
      await Future.wait([first, duplicate]);
      expect(preparation.status, AlternativesPreparationStatus.paused);
      expect(preparation.context, isNull);
      preparation.resume();
      resolver.delayed = Completer();
      final old = preparation.prepare(selected);
      final oldResolver = resolver.delayed!;
      resolver.delayed = null;
      await preparation.prepare(itinerary());
      oldResolver.complete(const TrufiBolItineraryIdentity(osm: 999));
      await old;
      expect(preparation.context!.identity.osm, 101);
      location.permissionChanged(LocationPermissionStatus.denied);
      expect(preparation.context, isNull);
    },
  );
  test('position changes invalidate in-flight preparation', () async {
    preparation.resume();
    id.delayed = Completer<String>();
    final pending = preparation.prepare(itinerary());
    await Future<void>.delayed(Duration.zero);
    location.update(const LocationResult(latitude: -17.41, longitude: -66.21));
    id.delayed!.complete('installation');
    await pending;
    expect(preparation.context, isNull);
    expect(
      preparation.status,
      AlternativesPreparationStatus.locationUnavailable,
    );
  });
}
