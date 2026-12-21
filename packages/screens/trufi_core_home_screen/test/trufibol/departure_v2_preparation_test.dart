import 'dart:async';
import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_home_screen/src/trufibol/alternatives_preparation.dart';
import 'package:trufi_core_home_screen/src/trufibol/departure_v2_preparation.dart';
import 'package:trufi_core_home_screen/src/trufibol/itinerary_identity.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

import 'alternatives_preparation_test.dart' show FakeId, FakeLocation;
import 'itinerary_integration_test.dart'
    show itinerary, transit, identityResolver;

class Resolver implements TrufiBolItineraryResolver {
  final calls = <Leg>[];
  final ids = HashMap<Leg, int?>.identity();
  Completer<TrufiBolItineraryIdentity?>? delayed;
  @override
  Future<TrufiBolItineraryIdentity?> resolveLeg(Leg leg) async {
    calls.add(leg);
    if (delayed != null) return delayed!.future;
    if (!ids.containsKey(leg)) throw StateError('unresolved');
    final id = ids[leg];
    return id == null ? null : TrufiBolItineraryIdentity(osm: id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeLocation location;
  late FakeId id;
  late Resolver resolver;
  late AlternativesPreparation alternatives;
  late DepartureV2Preparation preparation;
  const origin = LatLng(-17.5, -66.3);
  setUp(() {
    location = FakeLocation();
    id = FakeId();
    resolver = Resolver();
    alternatives = AlternativesPreparation(
      locationService: location,
      deviceIdService: id,
      resolver: resolver,
    );
    preparation = DepartureV2Preparation(alternatives);
  });
  tearDown(() {
    alternatives.dispose();
    location.dispose();
  });

  Future<void> ready() async {
    final selected = itinerary();
    resolver.ids[selected.legs.first] = 101;
    alternatives.resume();
    await alternatives.prepare(selected);
    resolver.calls.clear();
  }

  test('inactive preparation does no resolving or location reads', () async {
    expect(
      await preparation.prepare(itineraries: [itinerary()], origin: origin),
      isNull,
    );
    expect(location.reads, 0);
    expect(resolver.calls, isEmpty);
  });

  test(
    'selection uses caller coordinates and resolver without preparation',
    () async {
      final first = itinerary();
      final duplicate = itinerary();
      final last = itinerary();
      resolver.ids[first.legs.first] = 101;
      resolver.ids[duplicate.legs.first] = 101;
      resolver.ids[last.legs.first] = 102;
      location.permission = LocationPermissionStatus.denied;
      id.fails = true;
      const passenger = LatLng(-17.41, -66.21);

      final batches = await preparation.prepareSelection(
        itineraries: [first, duplicate, last],
        origin: origin,
        userLocation: passenger,
      );

      expect(batches, hasLength(1));
      expect(batches.single.origin, origin);
      expect(batches.single.userLocation, passenger);
      expect(batches.single.osm, [101, 102]);
      expect(batches.single.contexts[101]!.itinerary, same(first));
      expect(batches.single.routeContexts.map((c) => c.itinerary), [
        first,
        duplicate,
        last,
      ]);
      expect(resolver.calls, [
        first.legs.first,
        duplicate.legs.first,
        last.legs.first,
      ]);
      expect(alternatives.status, AlternativesPreparationStatus.paused);
      expect(alternatives.context, isNull);
      expect(preparation.alternatives, same(alternatives));
      expect(location.reads, 0);
    },
  );

  test('selection instances retain the alternatives dependency', () async {
    final selection = DepartureV2Preparation(alternatives);

    expect(selection.alternatives, same(alternatives));
    expect(
      await selection.prepare(itineraries: [itinerary()], origin: origin),
      isNull,
    );
    expect(alternatives.status, AlternativesPreparationStatus.paused);
    expect(resolver.calls, isEmpty);
    expect(location.reads, 0);
  });

  test('selection matches batches across preparation instances', () async {
    final first = itinerary();
    final duplicate = itinerary();
    final last = itinerary();
    resolver.ids[first.legs.first] = 101;
    resolver.ids[duplicate.legs.first] = 101;
    resolver.ids[last.legs.first] = 102;
    const passenger = LatLng(-17.41, -66.21);
    final candidates = [first, duplicate, last];
    final legacy = await preparation.prepareSelection(
      itineraries: candidates,
      origin: origin,
      userLocation: passenger,
    );
    resolver.calls.clear();

    final secondPreparation = DepartureV2Preparation(alternatives);
    expect(secondPreparation.alternatives, same(alternatives));
    final direct = await secondPreparation.prepareSelection(
      itineraries: candidates,
      origin: origin,
      userLocation: passenger,
    );

    expect(direct, hasLength(legacy.length));
    expect(direct.single.origin, legacy.single.origin);
    expect(direct.single.userLocation, legacy.single.userLocation);
    expect(direct.single.osm, legacy.single.osm);
    expect(direct.single.contexts[101]!.itinerary, same(first));
    expect(direct.single.routeContexts.map((c) => c.itinerary), [
      first,
      duplicate,
      last,
    ]);
    expect(resolver.calls, [
      first.legs.first,
      duplicate.legs.first,
      last.legs.first,
    ]);
    expect(location.reads, 0);
  });

  test('selection validates coordinates before resolving', () async {
    final candidate = itinerary();
    await expectLater(
      preparation.prepareSelection(
        itineraries: [candidate],
        origin: const LatLng(91, 0),
      ),
      throwsArgumentError,
    );
    await expectLater(
      preparation.prepareSelection(
        itineraries: [candidate],
        origin: origin,
        userLocation: const LatLng(0, 181),
      ),
      throwsArgumentError,
    );
    expect(resolver.calls, isEmpty);
    expect(location.reads, 0);
  });

  test(
    'deduplicates by directional OSM and snapshots common coordinates',
    () async {
      await ready();
      final routes = List.generate(43, (_) => itinerary());
      for (var i = 0; i < routes.length; i++) {
        resolver.ids[routes[i].legs.first] = i < 41 ? i + 1 : 1;
      }
      final batches = (await preparation.prepare(
        itineraries: routes,
        origin: origin,
      ))!;
      expect(batches.map((b) => b.osm.length), [20, 20, 1]);
      expect(batches.expand((b) => b.osm), List.generate(41, (i) => i + 1));
      for (final batch in batches) {
        expect(batch.origin, origin);
        expect(batch.userLocation, const LatLng(-17.4, -66.2));
        expect(() => batch.osm.add(99), throwsUnsupportedError);
      }
      expect(location.reads, 1); // Only the existing explicit preparation.
      expect(() => batches.clear(), throwsUnsupportedError);
    },
  );

  test(
    'resolves only first transit leg and skips incompatible routes',
    () async {
      await ready();
      final first = transit(ids: ['outbound']);
      final transfer = transit(ids: ['return']);
      final invalid = transit();
      final missing = transit();
      final broken = transit();
      final candidates = [
        itinerary(legs: [first, transfer]),
        itinerary(legs: [invalid]),
        itinerary(legs: [missing]),
        itinerary(legs: [broken]),
        itinerary(legs: []),
      ];
      resolver.ids[candidates[0].legs.first] = 101;
      resolver.ids[candidates[0].legs.last] = 102;
      resolver.ids[candidates[1].legs.first] = 0;
      resolver.ids[candidates[2].legs.first] = null;
      final batches = (await preparation.prepare(
        itineraries: candidates,
        origin: origin,
      ))!;
      expect(batches.single.osm, [101]);
      expect(resolver.calls, isNot(contains(transfer)));
      expect(
        await preparation.prepare(itineraries: [], origin: origin),
        isEmpty,
      );
    },
  );

  test(
    'existing validated resolver preserves both directions of the same line',
    () async {
      final validated = AlternativesPreparation(
        locationService: location,
        deviceIdService: id,
        resolver: identityResolver(),
      );
      addTearDown(validated.dispose);
      final outbound = itinerary(
        legs: [
          transit(ids: ['trip-a']),
        ],
      );
      final inbound = itinerary(
        legs: [
          transit(ids: ['trip-b'], shapeId: 'shape-b'),
        ],
      );
      validated.resume();
      await validated.prepare(outbound);
      final batches = await DepartureV2Preparation(
        validated,
      ).prepare(itineraries: [outbound, inbound, outbound], origin: origin);
      expect(batches!.single.osm, [101, 102]);
    },
  );

  test(
    'changed location invalidates pending batch and invalid origin is rejected',
    () async {
      await ready();
      await expectLater(
        preparation.prepare(itineraries: [], origin: const LatLng(91, 0)),
        throwsArgumentError,
      );
      resolver.delayed = Completer();
      final pending = preparation.prepare(
        itineraries: [itinerary()],
        origin: origin,
      );
      location.update(
        const LocationResult(latitude: -17.42, longitude: -66.22),
      );
      resolver.delayed!.complete(const TrufiBolItineraryIdentity(osm: 101));
      expect(await pending, isNull);
      expect(location.reads, 1);
    },
  );

  test(
    'pause invalidates pending resolutions without additional work',
    () async {
      await ready();
      resolver.delayed = Completer();
      final pending = preparation.prepare(
        itineraries: [itinerary(), itinerary()],
        origin: origin,
      );
      alternatives.pause();
      resolver.delayed!.complete(const TrufiBolItineraryIdentity(osm: 101));
      expect(await pending, isNull);
      expect(resolver.calls, hasLength(1));
      expect(location.reads, 1);
    },
  );

  test(
    'provider reuses supplied service and persistent installation storage',
    () async {
      final supplied = trufiBolDeviceIdProvider(service: id);
      expect(await supplied(), 'installation');
      id.fails = true;
      await expectLater(supplied(), throwsStateError);
      SharedPreferences.setMockInitialValues({
        'trufi.device_id': 'persisted-installation',
      });
      final provider = trufiBolDeviceIdProvider();
      expect(await provider(), 'persisted-installation');
      expect(await trufiBolDeviceIdProvider()(), 'persisted-installation');
      SharedPreferences.setMockInitialValues({});
      final generated = await trufiBolDeviceIdProvider()();
      expect(generated, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(await trufiBolDeviceIdProvider()(), generated);
      expect(
        (await SharedPreferences.getInstance()).getString('trufi.device_id'),
        generated,
      );
    },
  );
}
