import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'support.dart';

const typesJson = {
  'kinds': [
    {'code': 'reclamo', 'label': 'Reclamo'},
    {'code': 'calificacion', 'label': 'Calificación'},
  ],
  'reclamo_types': [
    {'code': 'desvio', 'label': 'Desvío'},
  ],
  'rating_aspects': [],
};
const receiptJson = {
  'ok': true,
  'ticket': 'TICKET123',
  'kind': 'reclamo',
  'type': 'desvio',
  'match': {
    'level': 'probable',
    'line': '111',
    'candidates': ['123ABC'],
  },
  'gps_check': 'sin_datos',
  'delivered_to_organisation': false,
};
void main() {
  late DateTime now;
  late List<http.Request> requests;
  late TrufiBolApiClient client;
  late TrufiBolRepositoryImpl repo;
  Future<http.Response> Function(http.Request)? override;
  setUp(() {
    now = DateTime.utc(2026, 12, 18, 12);
    requests = [];
    override = null;
    client = TrufiBolApiClient(
      config: TrufiBolConfig(
        authorizationProvider: () => testKey,
        deviceIdProvider: () => 'mock-device',
        clock: () => now,
      ),
      httpClient: MockClient((request) async {
        requests.add(request);
        if (override != null) return override!(request);
        if (request.url.path.endsWith('/tipos')) return jsonResponse(typesJson);
        if (request.method == 'POST') return jsonResponse(receiptJson);
        return jsonResponse({
          'ok': true,
          'ticket': 'TICKET123',
          'kind': 'reclamo',
          'status': 'en_revision',
          'created': '2026-12-18T12:00:00Z',
        });
      }),
    );
    repo = TrufiBolRepositoryImpl(client: client);
  });
  tearDown(() {
    repo.dispose();
    client.dispose();
  });
  test(
    'types cache, authentication, POST privacy, ticket, independent departure guard',
    () async {
      final types = await Future.wait([
        repo.getMailboxTypes(),
        repo.getMailboxTypes(),
      ]);
      expect(types.first.data.kinds.single.code, 'reclamo');
      expect(requests.length, 1);
      await client.get(TrufiBolEndpoint.departuresV2, {
        'lat': '-17',
        'lon': '-66',
        'osm': '1',
      });
      final result = await repo.submitMailbox(
        MailboxReport(
          kind: 'reclamo',
          type: 'desvio',
          osm: 42,
          plate: '123ABC',
          name: 'private',
          phone: '70000000',
        ),
      );
      expect(result.candidates, ['123ABC']);
      final post = requests.last;
      expect(post.url.path, '/v2/buzon');
      expect(post.method, 'POST');
      expect(post.headers['X-Api-Key'], testKey);
      expect(post.headers['X-Device-Id'], 'mock-device');
      expect(post.headers['Content-Type'], contains('application/json'));
      expect(jsonDecode(post.body), {
        'kind': 'reclamo',
        'type': 'desvio',
        'osm': 42,
        'plate': '123ABC',
        'wants_reply': false,
      });
      expect(
        (await repo.getMailboxTicket(result.ticket)).status,
        'en_revision',
      );
      expect(requests.last.url.path, '/v2/buzon/TICKET123');
      now = now.add(const Duration(minutes: 59));
      await repo.getMailboxTypes();
      expect(requests.where((r) => r.url.path.endsWith('/tipos')).length, 1);
      now = now.add(const Duration(minutes: 1));
      await repo.getMailboxTypes();
      expect(requests.where((r) => r.url.path.endsWith('/tipos')).length, 2);
    },
  );
  test('validation, trace and optional contact', () async {
    final types = (await repo.getMailboxTypes()).data;
    final point = MailboxTracePoint(
      now.subtract(const Duration(seconds: 20)),
      -17,
      -66,
    );
    final json = MailboxReport(
      kind: 'reclamo',
      type: 'desvio',
      trace: [point],
      wantsReply: true,
      phone: '70000000',
      ts: now,
    ).toJson(now, types);
    expect(json['trace'], [point.toJson()]);
    expect(json['contact'], {'phone': '70000000'});
    expect(json.containsKey('ts'), false);
    for (final report in [
      MailboxReport(kind: 'reclamo'),
      MailboxReport(kind: 'calificacion'),
      MailboxReport(kind: 'reclamo', type: 'desvio', text: 'x' * 2001),
      MailboxReport(
        kind: 'reclamo',
        type: 'desvio',
        trace: [
          MailboxTracePoint(now.subtract(const Duration(minutes: 4)), 0, 0),
        ],
      ),
      MailboxReport(kind: 'reclamo', type: 'desvio', lat: 91, lon: 0),
    ]) {
      await expectLater(
        repo.submitMailbox(report),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
    }
    expect(requests.length, 1);
  });
  test(
    'POST body includes consented coordinates and ISO trace timestamps',
    () async {
      final point = MailboxTracePoint(
        now.subtract(const Duration(seconds: 20)),
        -17.1,
        -66.1,
      );
      await repo.submitMailbox(
        MailboxReport(
          kind: 'reclamo',
          type: 'desvio',
          lat: point.lat,
          lon: point.lon,
          trace: [point],
        ),
      );
      final body = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(body['lat'], -17.1);
      expect(body['lon'], -66.1);
      expect(body['trace'], [
        {'ts': point.ts.toUtc().toIso8601String(), 'lat': -17.1, 'lon': -66.1},
      ]);
      expect(body.containsKey('ts'), false);
      await repo.submitMailbox(
        MailboxReport(
          kind: 'reclamo',
          type: 'desvio',
          ts: point.ts,
          lat: point.lat,
          lon: point.lon,
        ),
      );
      final pointBody = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(pointBody['lat'], -17.1);
      expect(pointBody['lon'], -66.1);
      expect(pointBody['ts'], point.ts.toUtc().toIso8601String());
      expect(pointBody.containsKey('trace'), false);
      final posts = requests
          .where((request) => request.method == 'POST')
          .length;
      await expectLater(
        repo.submitMailbox(
          MailboxReport(
            kind: 'reclamo',
            type: 'desvio',
            trace: [point],
            lat: 91,
            lon: -66.1,
          ),
        ),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
      await expectLater(
        repo.submitMailbox(
          MailboxReport(
            kind: 'reclamo',
            type: 'desvio',
            trace: List.filled(41, point),
            lat: point.lat,
            lon: point.lon,
          ),
        ),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
      expect(
        requests.where((request) => request.method == 'POST').length,
        posts,
      );
    },
  );
  test('hourly device limit and Retry-After', () async {
    final report = MailboxReport(kind: 'reclamo', type: 'desvio');
    for (var i = 0; i < 10; i++) {
      await repo.submitMailbox(report);
    }
    await expectLater(
      repo.submitMailbox(report),
      throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
    );
    expect(requests.where((r) => r.method == 'POST').length, 10);
    now = now.add(const Duration(hours: 1));
    await repo.getMailboxTypes();
    override = (_) async => jsonResponse(
      {'ok': false},
      status: 429,
      headers: {'retry-after': '120'},
    );
    await expectLater(
      repo.submitMailbox(report),
      throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
    );
    final count = requests.length;
    now = now.add(const Duration(seconds: 119));
    await expectLater(
      repo.submitMailbox(report),
      throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
    );
    expect(requests.length, count);
    now = now.add(const Duration(seconds: 1));
    override = null;
    await repo.submitMailbox(report);
  });
  test(
    '409 and 413 are definitive POST failures without automatic retry',
    () async {
      await repo.getMailboxTypes();
      final report = MailboxReport(
        kind: 'calificacion',
        plate: '123ABC',
        rating: MailboxRating(stars: 4),
      );
      for (final status in [409, 413]) {
        override = (request) async => jsonResponse({
          'ok': false,
          'error': status == 409
              ? 'already rated this vehicle today'
              : 'body too large',
        }, status: status);
        final postsBefore = requests.where((r) => r.method == 'POST').length;
        await expectLater(
          repo.submitMailbox(report),
          throwsA(
            isA<TrufiBolException>()
                .having(
                  (error) => error.kind,
                  'kind',
                  TrufiBolErrorKind.invalidRequest,
                )
                .having((error) => error.statusCode, 'statusCode', status),
          ),
        );
        expect(
          requests.where((r) => r.method == 'POST').length,
          postsBefore + 1,
        );
      }
    },
  );
  test('oversized UTF-8 body is rejected before transport', () async {
    await repo.getMailboxTypes();
    final requestCount = requests.length;
    await expectLater(
      repo.submitMailbox(
        MailboxReport(
          kind: 'reclamo',
          type: 'desvio',
          wantsReply: true,
          name: 'ñ' * (1024 * 1024 + 1),
        ),
      ),
      throwsA(
        isA<TrufiBolException>()
            .having(
              (error) => error.kind,
              'kind',
              TrufiBolErrorKind.invalidRequest,
            )
            .having((error) => error.statusCode, 'statusCode', 413),
      ),
    );
    expect(requests.length, requestCount);
  });
  test(
    'duplicate in-flight POST, malformed receipt and wrong ticket',
    () async {
      await repo.getMailboxTypes();
      final pending = Completer<http.Response>();
      override = (_) => pending.future;
      final report = MailboxReport(kind: 'reclamo', type: 'desvio');
      final first = repo.submitMailbox(report);
      await expectLater(
        repo.submitMailbox(report),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
      pending.complete(jsonResponse({'ok': true}));
      await expectLater(
        first,
        throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
      );
      override = null;
      await expectLater(
        repo.getMailboxTicket('OTHER'),
        throwsA(errorKind(TrufiBolErrorKind.invalidResponse)),
      );
      await expectLater(
        repo.getMailboxTicket('../tipos'),
        throwsA(errorKind(TrufiBolErrorKind.invalidRequest)),
      );
    },
  );
}
