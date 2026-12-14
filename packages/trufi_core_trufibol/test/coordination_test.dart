import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'support.dart';

void main() {
  test(
    '401 latches across endpoints and cached values until explicit reset',
    () async {
      var unauthorized = false;
      final h = Harness(
        handler: (request) async {
          if (unauthorized) return jsonResponse({}, status: 401);
          return jsonResponse(
            request.url.path == '/notices' ? noticesJson() : departureJson(),
          );
        },
      );
      addTearDown(h.dispose);
      await h.repository.getNotices();
      unauthorized = true;
      await expectLater(
        h.departures(),
        throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
      );
      h.advance(600);
      for (var i = 0; i < 25; i++) {
        await expectLater(
          h.departures(),
          throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
        );
      }
      await expectLater(
        h.repository.getNotices(),
        throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
      );
      expect(h.requests, hasLength(2));
      unauthorized = false;
      h.repository.resetAuthorization();
      expect((await h.departures()).data.ok, isTrue);
      expect(h.requests, hasLength(3));
    },
  );

  test(
    '401 latch also prevents returning a still-fresh cached notice',
    () async {
      final h = Harness(
        handler: (request) async => request.url.path == '/departure'
            ? jsonResponse({}, status: 401)
            : jsonResponse(noticesJson()),
      );
      addTearDown(h.dispose);
      await h.repository.getNotices();
      await expectLater(
        h.departures(),
        throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
      );
      await expectLater(
        h.repository.getNotices(),
        throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
      );
      expect(h.requests, hasLength(2));
    },
  );

  test('rotated authorization can proceed after rejected key', () async {
    final h = Harness(
      handler: (request) async => request.headers['X-Api-Key'] == testKey
          ? jsonResponse({}, status: 401)
          : jsonResponse(departureJson()),
    );
    addTearDown(h.dispose);
    await expectLater(
      h.departures(),
      throwsA(errorKind(TrufiBolErrorKind.unauthorized)),
    );
    h.key = otherTestKey;
    expect((await h.departures()).data.ok, isTrue);
  });

  for (final header in ['90', 'Mon, 14 Dec 2026 15:01:30 GMT']) {
    test(
      'Retry-After $header blocks manual, changed-query and notice requests',
      () async {
        var limited = true;
        final h = Harness(
          handler: (_) async => limited
              ? jsonResponse({}, status: 429, headers: {'retry-after': header})
              : jsonResponse(departureJson()),
        );
        addTearDown(h.dispose);
        await expectLater(
          h.departures(),
          throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
        );
        limited = false;
        h.advance(89);
        await expectLater(
          h.departures(refresh: true, osm: 10692381),
          throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
        );
        await expectLater(
          h.repository.getNotices(),
          throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
        );
        expect(h.requests, hasLength(1));
        h.advance(1);
        expect((await h.departures()).data.ok, isTrue);
        expect(h.requests, hasLength(2));
      },
    );
  }

  test('missing/invalid Retry-After defaults to 60 seconds', () async {
    final h = Harness(
      handler: (_) async =>
          jsonResponse({}, status: 429, headers: {'retry-after': 'invalid'}),
    );
    addTearDown(h.dispose);
    try {
      await h.departures();
      fail('must fail');
    } on TrufiBolException catch (error) {
      expect(error.retryAt, h.now.add(const Duration(seconds: 60)));
    }
  });

  test(
    'repeated server failures back off 15,30,60,120,240,300 seconds, then reset',
    () async {
      var status = 503;
      final h = Harness(
        handler: (_) async =>
            jsonResponse(status == 200 ? departureJson() : {}, status: status),
      );
      addTearDown(h.dispose);
      for (final delay in [15, 30, 60, 120, 240, 300, 300]) {
        final count = h.requests.length;
        try {
          await h.departures();
          fail('must fail');
        } on TrufiBolException catch (error) {
          expect(error.kind, TrufiBolErrorKind.server);
          expect(error.retryAt, h.now.add(Duration(seconds: delay)));
        }
        h.advance(delay - 1);
        await expectLater(
          h.departures(refresh: true),
          throwsA(isA<TrufiBolException>()),
        );
        expect(h.requests.length, count + 1);
        h.advance(1);
      }
      status = 200;
      await h.departures();
      h.advance(15);
      status = 503;
      final stale = await h.departures();
      expect(
        stale.refreshError!.retryAt,
        h.now.add(const Duration(seconds: 15)),
      );
      expect(stale.isStaleAt(h.now), isTrue);
    },
  );

  test(
    'two repositories sharing one client obey the same query guard',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      final other = TrufiBolRepositoryImpl(client: h.client);
      addTearDown(other.dispose);
      await h.departures();
      await expectLater(
        other.getDepartures(lat: -17.39207, lon: -66.15559),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      expect(h.requests, hasLength(1));
    },
  );

  test(
    'separate clients sharing coordinator also obey frequency protection',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      final client = TrufiBolApiClient(
        config: h.config,
        httpClient: h.transport,
        coordinator: h.client.coordinator,
      );
      final repository = TrufiBolRepositoryImpl(client: client);
      addTearDown(() {
        repository.dispose();
        client.dispose();
      });
      await h.departures();
      await expectLater(
        repository.getDepartures(lat: -17.39207, lon: -66.15559),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      expect(h.requests, hasLength(1));
    },
  );

  test(
    '600/minute conservative IP quota spans credentials and query variations',
    () async {
      final h = Harness();
      addTearDown(h.dispose);
      for (var i = 1; i <= 600; i++) {
        if (i == 301) h.key = otherTestKey;
        await h.departures(osm: i);
      }
      await expectLater(
        h.departures(osm: 601),
        throwsA(errorKind(TrufiBolErrorKind.rateLimited)),
      );
      expect(h.requests, hasLength(600));
      h.advance(60);
      await h.departures(osm: 601);
      expect(h.requests, hasLength(601));
    },
  );

  test(
    'timeout reports promptly, aborts transport, keeps serialization until cleanup',
    () {
      fakeAsync((async) {
        final pending = Completer<http.Response>();
        final h = Harness(
          handler: (request) => request.url.path == '/departure'
              ? pending.future
              : Future.value(jsonResponse(noticesJson())),
        );
        TrufiBolException? error;
        var noticeCompleted = false;
        h.departures().then<void>(
          (_) => fail('must time out'),
          onError: (Object e) {
            error = e as TrufiBolException;
          },
        );
        async.flushMicrotasks();
        expect(h.requests, hasLength(1));
        h.repository.getNotices().then<void>((_) {
          noticeCompleted = true;
        });
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();
        expect(error!.kind, TrufiBolErrorKind.timeout);
        expect(h.requests, hasLength(1));
        expect(noticeCompleted, isFalse);
        pending.complete(jsonResponse(departureJson()));
        async.flushMicrotasks();
        expect(h.requests, hasLength(2));
        expect(noticeCompleted, isTrue);
        h.dispose();
        expect(async.pendingTimers, isEmpty);
      });
    },
  );

  test('transport abort trigger is completed on timeout', () {
    fakeAsync((async) {
      final transport = _AbortObservingClient();
      final config = TrufiBolConfig(
        authorizationProvider: () => testKey,
        clock: () => DateTime.utc(2026),
        timeout: const Duration(seconds: 2),
      );
      final client = TrufiBolApiClient(config: config, httpClient: transport);
      TrufiBolException? error;
      client
          .get(TrufiBolEndpoint.routes, {})
          .then<void>(
            (_) => fail('must fail'),
            onError: (Object e) {
              error = e as TrufiBolException;
            },
          );
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 2));
      async.flushMicrotasks();
      expect(error!.kind, TrufiBolErrorKind.timeout);
      expect(transport.aborted, isTrue);
      transport.pending.completeError(http.RequestAbortedException());
      async.flushMicrotasks();
      client.dispose();
      transport.close();
    });
  });

  test(
    'client disposal aborts pending requests and does not close injected client',
    () {
      fakeAsync((async) {
        final transport = _AbortObservingClient();
        final client = TrufiBolApiClient(
          config: TrufiBolConfig(authorizationProvider: () => testKey),
          httpClient: transport,
        );
        TrufiBolException? error;
        client
            .get(TrufiBolEndpoint.routes, {})
            .then<void>(
              (_) => fail('must fail'),
              onError: (Object e) {
                error = e as TrufiBolException;
              },
            );
        async.flushMicrotasks();
        client.dispose();
        async.flushMicrotasks();
        expect(transport.aborted, isTrue);
        expect(transport.closed, isFalse);
        transport.pending.completeError(http.RequestAbortedException());
        async.flushMicrotasks();
        expect(error!.kind, TrufiBolErrorKind.disposed);
        transport.close();
      });
    },
  );
}

class _AbortObservingClient extends http.BaseClient {
  final pending = Completer<http.StreamedResponse>();
  bool aborted = false;
  bool closed = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final abortable = request as http.AbortableRequest;
    abortable.abortTrigger!.then((_) {
      aborted = true;
    });
    return pending.future;
  }

  @override
  void close() {
    closed = true;
  }
}
