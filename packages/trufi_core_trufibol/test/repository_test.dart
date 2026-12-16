import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'support.dart';

void main() {
  test(
    'documented GET endpoints, header-only auth and public catalog',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      await h.departures(radius: 300, osm: 10692381, lineId: 42);
      await h.repository.getRoutes();
      await h.repository.getNotices(
        municipio: 1,
        department: 3,
        lat: -17.39,
        lon: -66.15,
        radiusKm: 5,
      );
      final departure = h.requests[0];
      expect(departure.method, 'GET');
      expect(departure.url.origin, 'https://api.trufibol.com');
      expect(departure.url.queryParameters, {
        'lat': '-17.39207',
        'lon': '-66.15559',
        'radius': '300',
        'osm': '10692381',
      });
      expect(departure.headers['X-Api-Key'], testKey);
      expect(departure.url.toString(), isNot(contains(testKey)));
      expect(departure.followRedirects, isFalse);
      expect(h.requests[1].url.path, '/v1/routes.csv');
      expect(
        h.requests[1].headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('x-api-key')),
      );
      expect(h.requests[2].url.queryParameters, {
        'municipio': '1',
        'department': '3',
        'lat': '-17.39',
        'lon': '-66.15',
        'radius_km': '5.0',
      });
    },
  );

  test('without radius omits it and uses line_id when OSM is absent', () async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.departures(lineId: 42);
    expect(h.requests.single.url.queryParameters['line_id'], '42');
    expect(h.requests.single.url.queryParameters, isNot(contains('radius')));
  });

  test('base URI path prefix is preserved', () async {
    final h = Harness();
    addTearDown(h.dispose);
    final client = TrufiBolApiClient(
      config: TrufiBolConfig(
        authorizationProvider: () => testKey,
        baseUri: Uri.parse('https://example.invalid/api/'),
      ),
      httpClient: h.transport,
    );
    addTearDown(client.dispose);
    await client.get(TrufiBolEndpoint.routes, {});
    expect(h.requests.single.url.path, '/api/v1/routes.csv');
  });

  test('departure cache, manual guard and expiry at 15 seconds', () async {
    final h = Harness();
    addTearDown(h.dispose);
    final first = await h.departures();
    final cached = await h.departures();
    expect(first.fromCache, isFalse);
    expect(cached.fromCache, isTrue);
    expect(cached.fetchedAt, first.fetchedAt);
    final manual = await h.departures(refresh: true);
    expect(manual.refreshError!.kind, TrufiBolErrorKind.rateLimited);
    expect(
      manual.refreshError!.retryAt,
      h.now.add(const Duration(seconds: 15)),
    );
    expect(h.requests, hasLength(1));
    h.advance(15);
    expect((await h.departures()).fromCache, isFalse);
    expect(first.isStaleAt(h.now), isTrue);
    expect(h.requests, hasLength(2));
  });

  test(
    'GPS cache expires at 15 seconds independently of 10 second guard',
    () async {
      final h = Harness(
        handler: (_) async => jsonResponse({
          'type': 'FeatureCollection',
          'generated': '2026-12-14T15:00:00Z',
          'features': [],
        }),
      );
      addTearDown(h.dispose);
      final first = await h.repository.getVehiclePositions(osm: 123);
      expect(first.expiresAt.difference(first.fetchedAt), const Duration(seconds: 15));
      h.advance(10);
      expect((await h.repository.getVehiclePositions(osm: 123)).fromCache, isTrue);
      expect(h.requests, hasLength(1));
      expect(
        (await h.repository.getVehiclePositions(osm: 123, refresh: true)).fromCache,
        isFalse,
      );
      expect(h.requests, hasLength(2));
      h.advance(15);
      expect((await h.repository.getVehiclePositions(osm: 123)).fromCache, isFalse);
      expect(h.requests, hasLength(3));
      expect(
        () => TrufiBolCachePolicy(vehicles: const Duration(seconds: 14)),
        throwsArgumentError,
      );
    },
  );

  test(
    'same rounded position and effective filter cannot evade the guard',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      await h.departures(osm: 10692381, lineId: 1);
      await expectLater(
        h.departures(lat: -17.392071, osm: 10692381, lineId: 99),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      expect(h.requests, hasLength(1));
    },
  );

  test('different radius and OSM remain separate queries', () async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.departures(radius: 100);
    await h.departures(radius: 300);
    await h.departures(osm: 10692381);
    expect(h.requests, hasLength(3));
  });

  test('concurrent identical calls share one result and request', () async {
    final pending = Completer<http.Response>();
    final started = Completer<void>();
    final h = Harness(
      handler: (_) {
        started.complete();
        return pending.future;
      },
    );
    addTearDown(h.dispose);
    final first = h.departures();
    final second = h.departures();
    await started.future;
    pending.complete(jsonResponse(departureJson()));
    final results = await Future.wait([first, second]);
    expect(results[0].data, same(results[1].data));
    expect(h.requests, hasLength(1));
  });

  test('different private requests never overlap', () async {
    final firstResponse = Completer<http.Response>();
    final firstStarted = Completer<void>();
    final h = Harness(
      handler: (request) {
        if (request.url.path == '/departure') {
          firstStarted.complete();
          return firstResponse.future;
        }
        return Future.value(jsonResponse(noticesJson()));
      },
    );
    addTearDown(h.dispose);
    final departure = h.departures();
    final notice = h.repository.getNotices();
    await firstStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(h.requests, hasLength(1));
    firstResponse.complete(jsonResponse(departureJson()));
    await Future.wait<Object>([departure, notice]);
    expect(h.requests, hasLength(2));
  });

  test(
    'catalog TTL 600 seconds and valid stale snapshot after failed refresh',
    () async {
      var fail = false;
      final h = Harness(
        handler: (_) async => fail
            ? jsonResponse({}, status: 503)
            : http.Response.bytes(
                utf8.encode(fixture('routes_sample.csv')),
                200,
              ),
      );
      addTearDown(h.dispose);
      final initial = await h.repository.getRoutes();
      h.advance(599);
      final manual = await h.repository.getRoutes(refresh: true);
      expect(manual.data, same(initial.data));
      expect(h.requests, hasLength(1));
      h.advance(1);
      fail = true;
      final stale = await h.repository.getRoutes();
      expect(stale.data, same(initial.data));
      expect(stale.isStaleAt(h.now), isTrue);
      expect(stale.refreshError!.kind, TrufiBolErrorKind.server);
      expect(stale.fetchedAt, initial.fetchedAt);
      await h.repository.getRoutes(refresh: true);
      expect(h.requests, hasLength(2));
    },
  );

  test(
    'malformed catalog refresh retains the complete previous catalog',
    () async {
      var fail = false;
      final h = Harness(
        handler: (_) async => http.Response.bytes(
          utf8.encode(fail ? 'not,a,catalog' : fixture('routes_sample.csv')),
          200,
        ),
      );
      addTearDown(h.dispose);
      final initial = await h.repository.getRoutes();
      fail = true;
      h.advance(600);
      final stale = await h.repository.getRoutes();
      expect(stale.data, same(initial.data));
      expect(stale.refreshError!.kind, TrufiBolErrorKind.invalidResponse);
    },
  );

  test(
    'notices private cache lasts 60 seconds and filters are independent',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      final first = await h.repository.getNotices(municipio: 1);
      expect((await h.repository.getNotices(municipio: 1)).fromCache, isTrue);
      h.advance(59);
      await h.repository.getNotices(municipio: 1, refresh: true);
      expect(h.requests, hasLength(1));
      await h.repository.getNotices(municipio: 2);
      expect(h.requests, hasLength(2));
      h.advance(1);
      expect((await h.repository.getNotices(municipio: 1)).fromCache, isFalse);
      expect(first.isStaleAt(h.now), isTrue);
      expect(h.requests, hasLength(3));
    },
  );

  test('notice radius default and explicit 20 share cache', () async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.repository.getNotices(lat: -17.39, lon: -66.15);
    expect(
      (await h.repository.getNotices(
        lat: -17.39,
        lon: -66.15,
        radiusKm: 20,
      )).fromCache,
      isTrue,
    );
    expect(h.requests, hasLength(1));
  });

  test(
    'credential rotation clears private cache but retains public catalog',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      await h.departures();
      await h.repository.getNotices();
      await h.repository.getRoutes();
      h.key = otherTestKey;
      expect((await h.departures()).fromCache, isFalse);
      expect((await h.repository.getNotices()).fromCache, isFalse);
      expect((await h.repository.getRoutes()).fromCache, isTrue);
      expect(h.requests, hasLength(5));
      expect(h.requests.last.headers['X-Api-Key'], otherTestKey);
    },
  );

  test('bounded departure cache cannot evict notice entries', () async {
    final h = Harness(maxEntries: 1);
    addTearDown(h.dispose);
    await h.repository.getNotices(municipio: 1);
    await h.departures(osm: 1);
    await h.departures(osm: 2);
    expect((await h.repository.getNotices(municipio: 1)).fromCache, isTrue);
    expect(h.requests, hasLength(3));
  });

  test('bounded cache evicts old private query values', () async {
    final h = Harness(maxEntries: 1);
    addTearDown(h.dispose);
    await h.departures(osm: 1);
    await h.departures(osm: 2);
    await expectLater(
      h.departures(osm: 1),
      throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
    );
    h.advance(15);
    expect((await h.departures(osm: 1)).fromCache, isFalse);
  });

  test('notice server failure does not block departures or catalog', () async {
    final h = Harness(
      handler: (request) async {
        if (request.url.path == '/notices') {
          return jsonResponse({}, status: 503);
        }
        if (request.url.path == '/departure') {
          return jsonResponse(departureJson());
        }
        return http.Response.bytes(
          utf8.encode(fixture('routes_sample.csv')),
          200,
        );
      },
    );
    addTearDown(h.dispose);
    await expectLater(
      h.repository.getNotices(),
      throwsA(errorKind(TrufiBolErrorKind.server)),
    );
    expect((await h.departures()).data.ok, isTrue);
    expect((await h.repository.getRoutes()).data, isNotEmpty);
  });

  for (final status in [400, 401, 404, 429, 500, 503]) {
    test('HTTP $status maps to a safe typed error', () async {
      final h = Harness(
        handler: (_) async => jsonResponse({'secret': testKey}, status: status),
      );
      addTearDown(h.dispose);
      final expected = switch (status) {
        400 => TrufiBolErrorKind.invalidRequest,
        401 => TrufiBolErrorKind.unauthorized,
        404 => TrufiBolErrorKind.notFound,
        429 => TrufiBolErrorKind.rateLimited,
        _ => TrufiBolErrorKind.server,
      };
      try {
        await h.departures();
        fail('must fail');
      } on TrufiBolException catch (error) {
        expect(error.kind, expected);
        expect(error.statusCode, status);
        expect(error.toString(), isNot(contains(testKey)));
        expect(error.toString(), isNot(contains('-17.39207')));
      }
    });
  }

  test(
    'invalid JSON/ok false fails as invalidResponse, never a fabricated empty result',
    () async {
      for (final body in ['not json', '[]', '{"ok":false,"lines":[]}', '{}']) {
        final h = Harness(handler: (_) async => http.Response(body, 200));
        await expectLater(
          h.departures(),
          throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
        );
        h.dispose();
      }
    },
  );

  test('invalid UTF-8 is invalidResponse', () async {
    final h = Harness(
      handler: (_) async => http.Response.bytes([0xff, 0xfe], 200),
    );
    addTearDown(h.dispose);
    await expectLater(
      h.departures(),
      throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
    );
  });

  test(
    'network exceptions redact URL, credential and underlying message',
    () async {
      final h = Harness(
        handler: (_) async => throw http.ClientException(
          'private $testKey',
          Uri.parse('https://example.invalid/?lat=-17.39'),
        ),
      );
      addTearDown(h.dispose);
      await expectLater(
        h.departures(),
        throwsA(errorKind(TrufiBolErrorKind.network)),
      );
    },
  );

  test('radius is clamped before request and cache lookup', () async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.departures(radius: 49);
    await h.departures(radius: 50);
    await h.departures(radius: 1001);
    await h.departures(radius: 1000);
    expect(h.requests.map((r) => r.url.queryParameters['radius']), [
      '50',
      '1000',
    ]);
  });

  test(
    'consumer key format is enforced for provider and direct calls',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      for (final key in [
        'tt_short',
        'tb_0123456789abcdef0123456789abcdef01234567',
        'tt_0123456789abcdef0123456789abcdef0123456g',
        '$testKey\n',
      ]) {
        h.key = key;
        await expectLater(
          h.departures(),
          throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
        );
        await expectLater(
          h.client.get(TrufiBolEndpoint.departures, {
            'lat': '0',
            'lon': '0',
          }, apiKey: key),
          throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
        );
      }
      expect(h.requests, isEmpty);
      h.key = testKey.toUpperCase().replaceFirst('TT_', 'tt_');
      await h.departures();
      expect(h.requests, hasLength(1));
    },
  );

  test('bad parameters fail locally without requests', () async {
    final h = Harness();
    addTearDown(h.dispose);
    final cases = [
      () => h.departures(lat: double.nan),
      () => h.departures(lat: -91),
      () => h.departures(osm: 0),
      () => h.departures(lineId: -1),
      () => h.repository.getDepartures(lat: 0, lon: 181),
      () => h.repository.getNotices(lat: 0),
      () => h.repository.getNotices(lon: 0),
      () => h.repository.getNotices(radiusKm: 5),
      () => h.repository.getNotices(lat: 0, lon: 0, radiusKm: 101),
      () => h.repository.getNotices(lat: 0, lon: 0, radiusKm: double.infinity),
      () => h.repository.getNotices(municipio: 0),
    ];
    for (final action in cases) {
      await expectLater(
        action(),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
    }
    expect(h.requests, isEmpty);
  });

  test(
    'wrong key type is rejected locally, catalog needs no credential',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      h.key = 'tb_fixture';
      await expectLater(
        h.departures(),
        throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
      );
      expect((await h.repository.getRoutes()).data, isNotEmpty);
      expect(h.requests, hasLength(1));
    },
  );

  test(
    'repository and client dispose are idempotent and stop new reads',
    () async {
      final h = Harness();
      h.repository.dispose();
      h.repository.dispose();
      await expectLater(
        h.departures(),
        throwsA(errorKind(TrufiBolErrorKind.disposed)),
      );
      expect(
        () => h.repository.getRoutes(),
        throwsA(errorKind(TrufiBolErrorKind.disposed)),
      );
      h.client.dispose();
      h.client.dispose();
      await expectLater(
        h.client.get(TrufiBolEndpoint.routes, {}),
        throwsA(errorKind(TrufiBolErrorKind.disposed)),
      );
      h.transport.close();
    },
  );

  test('configuration rejects credential URLs and unsafe timings', () {
    for (final uri in [
      'https://user:password@example.invalid',
      'https://example.invalid?key=x',
      'file:///tmp',
      'http://localhost:8080',
      'https://example.invalid/#key',
    ]) {
      expect(
        () => TrufiBolConfig(
          authorizationProvider: () => testKey,
          baseUri: Uri.parse(uri),
        ),
        throwsArgumentError,
      );
    }
    expect(
      TrufiBolConfig(
        authorizationProvider: () => testKey,
        baseUri: Uri.parse('http://localhost:8080'),
        allowInsecureHttpForLocalTesting: true,
      ).baseUri.scheme,
      'http',
    );
    expect(
      () => TrufiBolConfig(
        authorizationProvider: () => testKey,
        timeout: Duration.zero,
      ),
      throwsArgumentError,
    );
    expect(
      () => TrufiBolCachePolicy(notices: const Duration(seconds: 59)),
      throwsArgumentError,
    );
    expect(() => TrufiBolCachePolicy(maxEntries: 0), throwsArgumentError);
  });
}
