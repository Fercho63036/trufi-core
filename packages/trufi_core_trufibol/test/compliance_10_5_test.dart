import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'support.dart';

void main() {
  test('notices accepts only documented filters and uses API key header', () async {
    final h = Harness();
    addTearDown(h.dispose);
    final filters = {
      'municipio': '1',
      'department': '3',
      'lat': '-17.39',
      'lon': '-66.15',
      'radius_km': '5',
    };
    await h.client.get(TrufiBolEndpoint.notices, filters);
    expect(h.requests.single.url.queryParameters, filters);
    expect(h.requests.single.headers['X-Api-Key'], testKey);
    for (final key in ['radius', 'osm', 'line_id', 'unknown', 'key']) {
      await expectLater(
        h.client.get(TrufiBolEndpoint.notices, {key: '1'}),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
    }
    expect(h.requests, hasLength(1));
  });
  for (final status in [405, 414]) {
    test('HTTP $status is permanent', () async {
      final h = Harness(handler: (_) async => jsonResponse({}, status: status));
      addTearDown(h.dispose);
      await expectLater(
        h.client.get(TrufiBolEndpoint.departures, {'lat': '0', 'lon': '0'}),
        throwsA(
          isA<TrufiBolException>()
              .having((e) => e.kind, 'kind', TrufiBolErrorKind.invalidRequest)
              .having((e) => e.statusCode, 'status', status)
              .having((e) => e.allowsStale, 'stale', false),
        ),
      );
    });
  }
  test('client validates coordinates before transport', () async {
    final h = Harness();
    addTearDown(h.dispose);
    for (final params in [
      {'lat': '91', 'lon': '0'},
      {'lat': '0', 'lon': '-181'},
      {'lat': 'NaN', 'lon': '0'},
      {'lat': '0'},
    ]) {
      await expectLater(
        h.client.get(TrufiBolEndpoint.notices, params),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
    }
    expect(h.requests, isEmpty);
  });
  test('radius is normalized for transport and coordination', () async {
    final h = Harness();
    addTearDown(h.dispose);
    await h.client.get(TrufiBolEndpoint.departures, {
      'lat': '90',
      'lon': '-180',
      'radius': '1',
    });
    expect(h.requests.single.url.queryParameters['radius'], '50');
    await expectLater(
      h.client.get(TrufiBolEndpoint.departures, {
        'lat': '90',
        'lon': '-180',
        'radius': '50',
      }),
      throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
    );
    h.advance(15);
    await h.client.get(TrufiBolEndpoint.departures, {
      'lat': '90',
      'lon': '-180',
      'radius': '1001',
    });
    expect(h.requests.last.url.queryParameters['radius'], '1000');
  });
  test(
    'rejects overlong URLs and credentials in parameters without transport',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      final base = 'https://api.trufibol.com/notices?municipio=';
      await h.client.get(TrufiBolEndpoint.notices, {
        'municipio': 'x' * (2048 - base.length),
      });
      expect(h.requests.single.url.toString().length, 2048);
      for (final value in [
        'x' * (2049 - base.length),
        testKey,
        'tb_0123456789abcdef0123456789abcdef01234567',
      ]) {
        await expectLater(
          h.client.get(TrufiBolEndpoint.notices, {'municipio': value}),
          throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
        );
      }
      expect(h.requests, hasLength(1));
    },
  );
  test('rejects a credential accidentally included in the base path', () async {
    final h = Harness();
    addTearDown(h.dispose);
    final client = TrufiBolApiClient(
      config: TrufiBolConfig(
        authorizationProvider: () => testKey,
        baseUri: Uri.https('example.test', '/$testKey'),
      ),
      httpClient: h.transport,
    );
    addTearDown(client.dispose);
    await expectLater(
      client.get(TrufiBolEndpoint.routes, {}),
      throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
    );
    expect(h.requests, isEmpty);
  });
}
