import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'support.dart';

void main() {
  test(
    'V2 notices use point, device header, 60 second cache and shared departure guard',
    () async {
      var now = DateTime.utc(2026, 12, 18, 12);
      final requests = <http.Request>[];
      final client = TrufiBolApiClient(
        config: TrufiBolConfig(
          authorizationProvider: () => testKey,
          deviceIdProvider: () => 'test-device',
          clock: () => now,
        ),
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'ok': true,
              'time': '2026-12-18T12:00:00Z',
              'municipio': {'id': 1, 'name': 'Cochabamba'},
              'avisos': [
                {
                  'id': 1,
                  'kind': 'mensaje',
                  'kind_label': 'Mensaje',
                  'title': 'Aviso',
                  'place': null,
                  'text': null,
                  'from': '2026-12-18',
                  'to': '2026-12-18',
                  'active': true,
                  'authority': 'Municipio',
                  'lat': null,
                  'lon': null,
                  'distance_m': null,
                },
              ],
            }),
            200,
          );
        }),
      );
      final repo = TrufiBolRepositoryImpl(client: client);
      addTearDown(() {
        repo.dispose();
        client.dispose();
      });
      final first = await repo.getNoticesV2(lat: -17.4, lon: -66.1);
      expect(requests.single.url.path, '/v2/avisos');
      expect(requests.single.url.queryParameters, {
        'lat': '-17.4',
        'lon': '-66.1',
      });
      expect(requests.single.headers['X-Device-Id'], 'test-device');
      expect(first.data.notices.single.validTo, DateTime.utc(2026, 12, 18, 4));
      expect(first.data.notices.single.lat, isNull);
      await repo.getNoticesV2(lat: -17.4, lon: -66.1, refresh: true);
      expect(requests.length, 1);
      await expectLater(
        client.get(TrufiBolEndpoint.departuresV2, {
          'lat': '-17.4',
          'lon': '-66.1',
          'osm': '1',
        }),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      now = now.add(const Duration(seconds: 59));
      await expectLater(
        repo.getNoticesV2(lat: -17.405, lon: -66.1),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      expect(requests.length, 1);
      now = now.add(const Duration(seconds: 1));
      await repo.getNoticesV2(lat: -17.405, lon: -66.1);
      expect(requests.last.url.queryParameters['lat'], '-17.405');
      expect(requests.length, 2);
    },
  );
  test('municipio null requires empty notices', () {
    final json = {
      'ok': true,
      'time': '2026-12-18T12:00:00Z',
      'municipio': null,
      'avisos': <Object>[],
    };
    expect(NoticesV2Response.fromJson(json).notices, isEmpty);
    expect(
      () => NoticesV2Response.fromJson({
        ...json,
        'avisos': [{}],
      }),
      throwsFormatException,
    );
  });
  test(
    'Retry-After blocks both V2 endpoints and rejects invalid parameters',
    () async {
      var now = DateTime.utc(2026, 12, 18, 12);
      var count = 0;
      final client = TrufiBolApiClient(
        config: TrufiBolConfig(
          authorizationProvider: () => testKey,
          clock: () => now,
        ),
        httpClient: MockClient((request) async {
          count++;
          return http.Response('', 429, headers: {'retry-after': '90'});
        }),
      );
      addTearDown(client.dispose);
      await expectLater(
        client.get(TrufiBolEndpoint.noticesV2, {
          'lat': '-17',
          'lon': '-66',
          'radius': '10',
        }),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
      await expectLater(
        client.get(TrufiBolEndpoint.noticesV2, {'lat': '-17', 'lon': '-66'}),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      now = now.add(const Duration(seconds: 30));
      await expectLater(
        client.get(TrufiBolEndpoint.departuresV2, {
          'lat': '-17',
          'lon': '-66',
          'osm': '1',
        }),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      expect(count, 1);
    },
  );
}
