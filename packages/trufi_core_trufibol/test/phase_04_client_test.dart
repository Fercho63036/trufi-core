import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'support.dart';

void main() {
  test('request validation precedes authorization and device lookup', () async {
    final events = <String>[];
    final client = TrufiBolApiClient(
      config: TrufiBolConfig(
        authorizationProvider: () {
          events.add('authorization');
          return testKey;
        },
        deviceIdProvider: () {
          events.add('device');
          return 'test-device';
        },
      ),
      httpClient: MockClient((_) async {
        events.add('transport');
        return jsonResponse({});
      }),
    );
    addTearDown(client.dispose);

    await expectLater(
      client.get(TrufiBolEndpoint.noticesV2, {'lat': '91', 'lon': '0'}),
      throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
    );
    expect(events, isEmpty);

    await client.get(TrufiBolEndpoint.noticesV2, {'lat': '0', 'lon': '0'});
    expect(events, ['authorization', 'device', 'transport']);
  });

  test('HTTP 201 on GET remains an invalid response', () async {
    final h = Harness(handler: (_) async => jsonResponse({}, status: 201));
    addTearDown(h.dispose);
    await expectLater(
      h.client.get(TrufiBolEndpoint.departures, {'lat': '0', 'lon': '0'}),
      throwsA(
        isA<TrufiBolException>()
            .having(
              (error) => error.kind,
              'kind',
              TrufiBolErrorKind.invalidResponse,
            )
            .having((error) => error.statusCode, 'status', 201),
      ),
    );
    expect(h.requests.single.method, 'GET');
  });
}
