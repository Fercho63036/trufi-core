import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

const origin = TrufiLatLng(-17.3935, -66.157);
final now = DateTime.parse('2026-12-12T11:25:26-04:00');

http.Response answer(
  Object data, {
  int status = 200,
  Map<String, String>? headers,
}) => http.Response(jsonEncode(data), status, headers: headers ?? const {});

void main() {
  test('deduplicates departures and parses a verified relation', () async {
    var calls = 0;
    final transport = MockClient((request) async {
      calls++;
      expect(request.url.path, '/api/trufibol/departure');
      expect(request.url.queryParameters['osm'], '123');
      expect(request.headers.containsKey('X-Api-Key'), isFalse);
      return answer({
        'ok': true,
        'time': now.toIso8601String(),
        'lines': [
          {
            'osm': 123,
            'line_id': 34,
            'line': '8',
            'line_type': 'Micro',
            'dest': 'Centro',
            'direction': 'outbound',
            'eta_min': 3,
            'time': '11:28',
            'next': [
              {'eta_min': 3, 'plate': '123SIM', 'time': '11:28'},
            ],
          },
        ],
      });
    });
    final client = TrufiBolClient(
      baseUrl: Uri.parse('https://planner.test/api'),
      client: transport,
      now: () => now,
    );
    final answers = await Future.wait([
      client.departures(position: origin, osm: 123),
      client.departures(position: origin, osm: 123),
    ]);
    expect(calls, 1);
    expect(answers.first.lines.single.vehicles.single.plate, '123SIM');
    await client.departures(position: origin, osm: 123);
    expect(calls, 1);
  });

  test(
    'retains rate limit retry and never returns it as an empty result',
    () async {
      var calls = 0;
      final client = TrufiBolClient(
        baseUrl: Uri.parse('https://planner.test/api'),
        now: () => now,
        client: MockClient((_) async {
          calls++;
          return answer({}, status: 429, headers: {'retry-after': '30'});
        }),
      );
      for (var i = 0; i < 2; i++) {
        await expectLater(
          client.departures(position: origin),
          throwsA(
            isA<TrufiBolException>().having(
              (e) => e.retryAfter,
              'retryAfter',
              const Duration(seconds: 30),
            ),
          ),
        );
      }
      expect(calls, 1);
    },
  );

  test('parses notices without location and an empty list', () async {
    var calls = 0;
    final client = TrufiBolClient(
      baseUrl: Uri.parse('https://planner.test/api'),
      client: MockClient((_) async {
        calls++;
        return answer({
          'ok': true,
          'time': now.toIso8601String(),
          'notices': calls == 1
              ? [
                  {
                    'id': 17,
                    'kind': 'obra',
                    'title': 'Obra',
                    'place': null,
                    'text': null,
                    'lat': null,
                    'lon': null,
                    'valid_from': now.toIso8601String(),
                    'valid_to': null,
                    'active': true,
                    'authority': 'Municipio',
                    'municipio_id': 1,
                    'municipio': 'Cochabamba',
                    'department_id': 3,
                    'department': 'Cochabamba',
                  },
                ]
              : [],
        });
      }),
    );
    expect(
      (await client.notices(position: origin)).notices.single.position,
      isNull,
    );
    expect((await client.notices(department: 3)).notices, isEmpty);
  });

  test('provider skips missing, ambiguous and unverified routes', () async {
    var calls = 0;
    final client = TrufiBolClient(
      baseUrl: Uri.parse('https://planner.test/api'),
      client: MockClient((_) async {
        calls++;
        return answer({'ok': true, 'time': now.toIso8601String(), 'lines': []});
      }),
    );
    final provider = TrufiBolEtaProvider(
      client: client,
      resolveRoute: (route, direction) => route == 'verified' ? 123 : null,
    );
    final result = await provider.fetchEtas(
      const VehicleEtaRequest(
        origin: origin,
        routeIds: {'verified', 'unknown', 'missing'},
        boardingPoints: {'verified': origin, 'unknown': origin},
        ambiguousRouteIds: {'verified'},
      ),
    );
    expect(result.etas, isEmpty);
    expect(calls, 0);
    await provider.fetchEtas(
      const VehicleEtaRequest(
        origin: origin,
        routeIds: {'verified'},
        boardingPoints: {'verified': origin},
      ),
    );
    expect(calls, 1);
  });
  test(
    'keeps distinct boardings and marks unresolved ones unavailable',
    () async {
      const first = VehicleEtaBoarding(
        routeId: '1:7',
        position: origin,
        directionId: 0,
      );
      const second = VehicleEtaBoarding(
        routeId: '1:7',
        position: TrufiLatLng(-17.4, -66.1),
        directionId: 1,
      );
      const unknown = VehicleEtaBoarding(routeId: 'unknown', position: origin);
      const missing = VehicleEtaBoarding(routeId: '1:7', directionId: 0);
      var calls = 0;
      final client = TrufiBolClient(
        baseUrl: Uri.parse('https://planner.test/api'),
        client: MockClient((request) async {
          calls++;
          final osm = int.parse(request.url.queryParameters['osm']!);
          return answer({
            'ok': true,
            'time': now.toIso8601String(),
            'lines': osm == 123
                ? [
                    {
                      'osm': 123,
                      'line_id': 34,
                      'line': '8',
                      'line_type': 'Micro',
                      'dest': 'Centro',
                      'direction': 'outbound',
                      'eta_min': 3,
                      'time': '11:28',
                      'next': <Object>[],
                    },
                  ]
                : <Object>[],
          });
        }),
      );
      final provider = TrufiBolEtaProvider(
        client: client,
        resolveRoute: (route, direction) => route == 'unknown'
            ? null
            : direction == 0
            ? 123
            : 456,
      );
      final result = await provider.fetchEtas(
        VehicleEtaRequest(
          origin: origin,
          routeIds: const {'1:7', 'unknown'},
          boardings: {first, second, unknown, missing},
        ),
      );
      expect(calls, 2);
      expect(result.etasByBoarding![first]!.eta, const Duration(minutes: 3));
      expect(result.etasByBoarding!.containsKey(second), isTrue);
      expect(result.etasByBoarding![second], isNull);
      expect(result.unavailableBoardings, {unknown, missing});
    },
  );
}
