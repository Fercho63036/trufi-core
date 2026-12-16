import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

// Synthetic credential, valid only for MockClient tests.
const testKey = 'tt_0123456789abcdef0123456789abcdef01234567';
const otherTestKey = 'tt_abcdef0123456789abcdef0123456789abcdef01';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();
Map<String, dynamic> departureJson() =>
    jsonDecode(fixture('departure_postman.json')) as Map<String, dynamic>;

Map<String, dynamic> noticesJson() => {
  'ok': true,
  'time': '2026-12-14T10:55:08-04:00',
  'notices': [
    {
      'id': 17,
      'kind': 'bloqueo',
      'title': 'Obra en vía pública',
      'place': null,
      'text': null,
      'lat': null,
      'lon': null,
      'valid_from': '2026-12-14T08:00:00-04:00',
      'valid_to': null,
      'active': true,
      'authority': 'Autoridad de prueba',
      'municipio_id': 1,
      'municipio': 'Cochabamba',
      'department_id': 3,
      'department': 'Cochabamba',
    },
    {
      'id': 18,
      'kind': 'evento',
      'title': 'Evento futuro',
      'place': 'Plaza',
      'text': 'Texto original de la autoridad',
      'lat': -17.38,
      'lon': -66.20,
      'valid_from': '2026-12-17T08:00:00-04:00',
      'valid_to': '2026-12-17T20:00:00-04:00',
      'active': false,
      'authority': 'Autoridad de prueba',
      'municipio_id': 1,
      'municipio': 'Cochabamba',
      'department_id': 3,
      'department': 'Cochabamba',
    },
  ],
};

http.Response jsonResponse(
  Object data, {
  int status = 200,
  Map<String, String>? headers,
}) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
);

Matcher errorKind(TrufiBolErrorKind kind) =>
    isA<TrufiBolException>().having((error) => error.kind, 'kind', kind);

class Harness {
  Harness({
    Future<http.Response> Function(http.Request)? handler,
    int maxEntries = 128,
  }) {
    config = TrufiBolConfig(
      authorizationProvider: () => key,
      clock: () => now,
      cachePolicy: TrufiBolCachePolicy(maxEntries: maxEntries),
    );
    transport = MockClient((request) async {
      requests.add(request);
      if (handler != null) return handler(request);
      if (request.url.path.endsWith('routes.csv')) {
        return http.Response.bytes(
          utf8.encode(fixture('routes_sample.csv')),
          200,
        );
      }
      return jsonResponse(
        request.url.path == '/notices' ? noticesJson() : departureJson(),
      );
    });
    client = TrufiBolApiClient(config: config, httpClient: transport);
    repository = TrufiBolRepositoryImpl(client: client);
  }
  DateTime now = DateTime.utc(2026, 12, 14, 15);
  String key = testKey;
  final List<http.Request> requests = [];
  late final TrufiBolConfig config;
  late final MockClient transport;
  late final TrufiBolApiClient client;
  late final TrufiBolRepositoryImpl repository;
  void advance(int seconds) => now = now.add(Duration(seconds: seconds));
  Future<DataSnapshot<DepartureResponse>> departures({
    bool refresh = false,
    double lat = -17.39207,
    int? osm,
    int? radius,
    int? lineId,
  }) => repository.getDepartures(
    lat: lat,
    lon: -66.15559,
    refresh: refresh,
    osm: osm,
    radius: radius,
    lineId: lineId,
  );
  void dispose() {
    repository.dispose();
    client.dispose();
    transport.close();
  }
}
