import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'support.dart' show testKey, otherTestKey, errorKind;

Map<String, dynamic> payload({int update = 15}) => {
  'ok': true,
  'time': '2026-12-18T12:00:00Z',
  'origin': {'lat': -17.4, 'lon': -66.1},
  'next_update_s': update,
  'results': [
    {
      'osm': 1,
      'line': '111',
      'ramal': 'Ramal',
      'from': 'A',
      'to': 'B',
      'board': {'lat': -17.401, 'lon': -66.101, 'distance_m': 12},
      'next': [
        {
          'plate': 'TEST1',
          'eta_min': 4,
          'eta_time': '08:04',
          'distance_m': 1200,
          'leave_in_min': -1,
          'reachable': false,
        },
        {
          'plate': 'TEST2',
          'eta_min': 90,
          'eta_time': '09:30',
          'distance_m': 30000,
        },
      ],
    },
    {'osm': 2, 'error': 'unknown_osm'},
  ],
  'walk': {'distance_m': 320, 'walk_min': 5},
};

class V2Harness {
  DateTime now = DateTime.utc(2026, 12, 18, 12);
  String key = testKey;
  int deviceReads = 0;
  final requests = <http.Request>[];
  late final TrufiBolApiClient client;
  late final TrufiBolRepositoryImpl repository;
  V2Harness({http.Response Function(http.Request)? handler, Duration? ttl}) {
    client = TrufiBolApiClient(
      config: TrufiBolConfig(
        authorizationProvider: () => key,
        deviceIdProvider: () {
          deviceReads++;
          return 'installation-test-id';
        },
        clock: () => now,
        cachePolicy: TrufiBolCachePolicy(
          departures: ttl ?? const Duration(seconds: 15),
        ),
      ),
      httpClient: MockClient((request) async {
        requests.add(request);
        return handler?.call(request) ??
            http.Response(jsonEncode(payload()), 200);
      }),
    );
    repository = TrufiBolRepositoryImpl(client: client);
    addTearDown(() {
      repository.dispose();
      client.dispose();
    });
  }
  Future<DataSnapshot<DepartureV2Response>> read({
    List<int> osm = const [1, 2],
    double lat = -17.4,
    double? fromLat,
    double? fromLon,
    bool refresh = false,
  }) => repository.getDeparturesV2(
    lat: lat,
    lon: -66.1,
    osm: osm,
    fromLat: fromLat,
    fromLon: fromLon,
    refresh: refresh,
  );
  void advance(int seconds) => now = now.add(Duration(seconds: seconds));
}

void main() {
  test(
    'V2 request preserves selected origin and independent GPS, headers and two vehicles',
    () async {
      final h = V2Harness();
      final snapshot = await h.read(fromLat: -17.5, fromLon: -66.2);
      final request = h.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/v2/departure');
      expect(request.url.queryParameters, {
        'lat': '-17.4',
        'lon': '-66.1',
        'osm': '1,2',
        'from_lat': '-17.5',
        'from_lon': '-66.2',
      });
      expect(request.headers['X-Api-Key'], testKey);
      expect(request.headers['X-Device-Id'], 'installation-test-id');
      expect(request.url.toString(), isNot(contains(testKey)));
      expect(snapshot.data.results.first.next, hasLength(2));
      expect(snapshot.data.results.first.next.first.leaveInMin, -1);
      expect(snapshot.data.results.first.next.first.reachable, false);
      expect(snapshot.data.results[1].error, 'unknown_osm');
      expect(snapshot.data.results[1].board, isNull);
      expect(snapshot.data.walk!.walkMin, 5);
    },
  );

  test(
    '1 and 20 OSM accepted, optional GPS omitted, installation ID reused',
    () async {
      final h = V2Harness(
        handler: (request) {
          final body = payload();
          body['results'] = request.url.queryParameters['osm']!
              .split(',')
              .map((id) => {'osm': int.parse(id), 'error': 'unknown_osm'})
              .toList();
          return http.Response(jsonEncode(body), 200);
        },
      );
      await h.read(osm: [1]);
      h.advance(15);
      await h.read(osm: List.generate(20, (i) => i + 1));
      expect(
        h.requests.last.url.queryParameters['osm']!.split(','),
        hasLength(20),
      );
      expect(
        h.requests.first.url.queryParameters.keys,
        unorderedEquals(['lat', 'lon', 'osm']),
      );
      expect(h.deviceReads, 1);
    },
  );

  test(
    'invalid OSM, coordinates and incomplete GPS rejected before transport',
    () async {
      final h = V2Harness();
      for (final ids in [
        <int>[],
        [0],
        [-1],
        [9007199254740992],
        List.generate(21, (i) => i + 1),
      ]) {
        await expectLater(
          h.read(osm: ids),
          throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
        );
      }
      for (final lat in [double.nan, double.infinity, 91.0]) {
        await expectLater(
          h.read(lat: lat),
          throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
        );
      }
      await expectLater(
        h.read(fromLat: -17),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
      await expectLater(
        h.read(fromLon: -66),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
      expect(h.requests, isEmpty);
    },
  );

  test('direct client rejects legacy parameters and missing OSM', () async {
    final h = V2Harness();
    for (final extra in [
      {'radius': '300'},
      {'line_id': '42'},
      <String, String>{},
    ]) {
      await expectLater(
        h.client.get(TrufiBolEndpoint.departuresV2, {
          'lat': '-17.4',
          'lon': '-66.1',
          ...extra,
        }),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
    }
    await expectLater(
      h.client.get(TrufiBolEndpoint.departuresV2, {
        'lat': '-17.4',
        'lon': '-66.1',
        'osm': '1',
        'radius': '300',
      }),
      throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
    );
    expect(h.requests, isEmpty);
  });

  test(
    'cache, coalescing and next_update_s prevent premature refresh for changed queries',
    () async {
      final h = V2Harness(
        handler: (_) => http.Response(jsonEncode(payload(update: 40)), 200),
      );
      final snapshots = await Future.wait([h.read(), h.read()]);
      expect(h.requests, hasLength(1));
      expect(snapshots.first.expiresAt, h.now.add(const Duration(seconds: 40)));
      expect((await h.read()).fromCache, true);
      h.advance(16);
      await expectLater(
        h.read(osm: [3], lat: -17.6),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      final stale = await h.read(refresh: true);
      expect(stale.refreshError!.kind, TrufiBolErrorKind.rateLimited);
      h.advance(24);
      expect((await h.read()).fromCache, false);
      expect(h.requests, hasLength(2));
    },
  );

  test('server interval below 15 never bypasses minimum', () async {
    final h = V2Harness(
      handler: (_) => http.Response(jsonEncode(payload(update: 1)), 200),
    );
    final snapshot = await h.read();
    expect(snapshot.expiresAt, h.now.add(const Duration(seconds: 15)));
    h.advance(14);
    await expectLater(
      h.read(osm: [3]),
      throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
    );
  });

  test(
    'empty results are incomplete but next empty is a valid route',
    () async {
      final empty = payload()..['results'] = [];
      final h = V2Harness(
        handler: (_) => http.Response(jsonEncode(empty), 200),
      );
      await expectLater(
        h.read(),
        throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
      );
      final route = payload();
      (route['results'] as List).first['next'] = [];
      final valid = V2Harness(
        handler: (_) => http.Response(jsonEncode(route), 200),
      );
      expect((await valid.read()).data.results.first.next, isEmpty);
      expect((await valid.read()).data.results.last.error, 'unknown_osm');
    },
  );

  for (final ids in [
    [1],
    [1, 2, 3],
    [2, 1],
    [1, 1],
    [1, 3],
  ]) {
    test(
      'rejects inconsistent results $ids without retry or caching',
      () async {
        final body = payload();
        body['results'] = ids
            .map((id) => {'osm': id, 'error': 'unknown_osm'})
            .toList();
        final h = V2Harness(
          handler: (_) => http.Response(jsonEncode(body), 200),
        );
        await expectLater(
          h.read(),
          throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
        );
        h.advance(15);
        await expectLater(
          h.read(),
          throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
        );
        expect(h.requests, hasLength(2));
      },
    );
  }

  test(
    'inconsistent refresh preserves valid data with explicit error',
    () async {
      var body = payload();
      final h = V2Harness(handler: (_) => http.Response(jsonEncode(body), 200));
      await h.read();
      h.advance(15);
      body = payload()..['results'] = [];
      final stale = await h.read();
      expect(stale.fromCache, true);
      expect(stale.data.results, hasLength(2));
      expect(stale.refreshError!.kind, TrufiBolErrorKind.invalidResponse);
      expect(h.requests, hasLength(2));
    },
  );

  test('malformed V2 never falls back to V1', () async {
    final h = V2Harness(
      handler: (_) => http.Response('{"ok":true,"lines":[]}', 200),
    );
    await expectLater(
      h.read(),
      throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
    );
    expect(h.requests.map((r) => r.url.path), ['/v2/departure']);
    final three = payload();
    final vehicles = (three['results'] as List).first['next'] as List;
    vehicles.add(vehicles.first);
    expect(() => DepartureV2Response.fromJson(three), throwsFormatException);
  });

  for (final status in [400, 401, 405, 414, 429, 500, 503]) {
    test('HTTP $status preserves typed error and never falls back', () async {
      final h = V2Harness(
        handler: (_) => http.Response(
          'temporary error',
          status,
          headers: {'retry-after': '45'},
        ),
      );
      final kind = switch (status) {
        401 => TrufiBolErrorKind.unauthorized,
        429 => TrufiBolErrorKind.rateLimited,
        500 || 503 => TrufiBolErrorKind.server,
        _ => TrufiBolErrorKind.invalidRequest,
      };
      await expectLater(h.read(), throwsA(errorKind(kind)));
      if (status == 429) {
        h.advance(20);
        await expectLater(
          h.read(osm: [3]),
          throwsA(
            isA<TrufiBolException>().having(
              (e) => e.retryAt,
              'retryAt',
              DateTime.utc(2026, 12, 18, 12, 0, 45),
            ),
          ),
        );
      }
      if (status == 401) {
        h.advance(20);
        await expectLater(h.read(), throwsA(errorKind(kind)));
      }
      expect(h.requests, hasLength(1));
    });
  }

  test('Retry-After HTTP date is honored', () async {
    final h = V2Harness(
      handler: (_) => http.Response(
        '',
        429,
        headers: {'retry-after': 'Fri, 18 Dec 2026 12:01:00 GMT'},
      ),
    );
    await expectLater(
      h.read(),
      throwsA(
        isA<TrufiBolException>().having(
          (e) => e.retryAt,
          'retryAt',
          h.now.add(const Duration(seconds: 60)),
        ),
      ),
    );
  });

  test(
    'invalid consumer key rejected locally and cache isolated on rotation',
    () async {
      final h = V2Harness();
      h.key = 'tb_invalid';
      await expectLater(
        h.read(),
        throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
      );
      expect(h.requests, isEmpty);
      h.key = testKey;
      await h.read();
      h.advance(15);
      h.key = otherTestKey;
      expect((await h.read()).fromCache, false);
      expect(h.requests.last.headers['X-Api-Key'], otherTestKey);
    },
  );

  test('GPS coordinates participate in cache identity', () async {
    final h = V2Harness();
    await h.read(fromLat: -17.5, fromLon: -66.2);
    h.advance(15);
    expect((await h.read(fromLat: -17.6, fromLon: -66.2)).fromCache, false);
    expect(h.requests, hasLength(2));
  });

  test(
    'shared coordinator enforces device interval across clients and credentials',
    () async {
      final h = V2Harness();
      await h.read();
      final second = TrufiBolApiClient(
        config: TrufiBolConfig(
          authorizationProvider: () => otherTestKey,
          deviceIdProvider: () => 'installation-test-id',
          clock: () => h.now,
        ),
        coordinator: h.client.coordinator,
        httpClient: MockClient((_) async => throw StateError('must not send')),
      );
      addTearDown(second.dispose);
      await expectLater(
        second.get(TrufiBolEndpoint.departuresV2, {
          'lat': '-17',
          'lon': '-66',
          'osm': '3',
        }),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
    },
  );

  test(
    'optional device ID omitted; failed provider can recover without sending',
    () async {
      final requests = <http.Request>[];
      final transport = MockClient((r) async {
        requests.add(r);
        return http.Response(jsonEncode(payload()), 200);
      });
      addTearDown(transport.close);
      final client = TrufiBolApiClient(
        config: TrufiBolConfig(authorizationProvider: () => testKey),
        httpClient: transport,
      );
      addTearDown(client.dispose);
      final params = {'lat': '-17', 'lon': '-66', 'osm': '1'};
      await client.get(TrufiBolEndpoint.departuresV2, params);
      expect(
        requests.single.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('x-device-id')),
      );
      var failed = true;
      final withDevice = TrufiBolApiClient(
        config: TrufiBolConfig(
          authorizationProvider: () => testKey,
          deviceIdProvider: () {
            if (failed) throw StateError('storage');
            return 'persistent-id';
          },
        ),
        httpClient: transport,
      );
      addTearDown(withDevice.dispose);
      await expectLater(
        withDevice.get(TrufiBolEndpoint.departuresV2, params),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
      expect(requests, hasLength(1));
      failed = false;
      await withDevice.get(TrufiBolEndpoint.departuresV2, params);
      expect(requests.last.headers['X-Device-Id'], 'persistent-id');
    },
  );

  test(
    'malformed or empty HTTP 200 is invalid; stale server errors remain explicit',
    () async {
      for (final body in ['', 'invalid json', '{"ok":false}']) {
        final h = V2Harness(handler: (_) => http.Response(body, 200));
        await expectLater(
          h.read(),
          throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
        );
      }
      var status = 200;
      final h = V2Harness(
        handler: (_) => http.Response(jsonEncode(payload()), status),
      );
      await h.read();
      h.advance(15);
      status = 503;
      final stale = await h.read();
      expect(stale.fromCache, true);
      expect(stale.isStaleAt(h.now), true);
      expect(stale.refreshError!.kind, TrufiBolErrorKind.server);
    },
  );
}
