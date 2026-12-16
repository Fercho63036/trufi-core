import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_approach_progress.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_route_approach.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

LatLng p(double x, [double y = 0]) => LatLng(y / 111195, x / 111195);
TrufiBolVehiclePosition gps(double x, int second, [double y = 0]) =>
    TrufiBolVehiclePosition(
      plate: '1',
      osmRouteId: 1,
      directionId: 0,
      lat: p(x, y).latitude,
      lon: p(x, y).longitude,
      timestamp: DateTime.utc(2026).add(Duration(seconds: second)),
      ageSeconds: 0,
    );
double x(LatLng p) => p.longitude * 111195;

void main() {
  test('preserves route attribution while showing GPS progress', () {
    final original = TrufiBolRouteApproach(
      [
        [p(0), p(120)],
      ],
      '',
      attribution: '© OpenStreetMap contributors (ODbL)',
    );
    final progress = TrufiBolApproachProgress(original);
    expect(progress.display(gps(50, 1))?.attribution, original.attribution);
  });
  test('expired progress cannot be refreshed by a tolerated backward fix', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(120)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(120), p(250)]);
    progress.display(gps(100, 1));
    progress.display(gps(86, 102));
    expect(progress.display(gps(160, 103)), same(original));
    expect(progress.display(gps(180, 104)), same(original));
  });
  test('visual reversal tolerance never promotes old progress to evidence', () {
    for (final backwards in [14.0, 15.0, 16.0]) {
      final events = <Map<String, Object?>>[];
      final original = TrufiBolRouteApproach([
        [p(0), p(120)],
      ], '');
      final progress = TrufiBolApproachProgress(
        original,
        diagnostics: events.add,
      );
      progress.display(gps(100, 1));
      final display = progress.display(gps(100 - backwards, 102))!;
      expect(x(display.segments.first.first), closeTo(100, .01));
      if (backwards <= 15) {
        expect(events.last['evidenceProgress'], closeTo(100 - backwards, .01));
      } else {
        expect(events.last['evidenceProgress'], isNull);
        progress.display(gps(83, 103));
        expect(events.last['evidenceProgress'], closeTo(83, .01));
      }
    }
  });
  test(
    'repeated tolerated reversals retain visual progress but use observed evidence',
    () {
      final events = <Map<String, Object?>>[];
      final original = TrufiBolRouteApproach([
        [p(0), p(120)],
      ], '');
      final progress = TrufiBolApproachProgress(
        original,
        diagnostics: events.add,
      );
      progress.display(gps(100, 1));
      for (final second in [2, 3]) {
        final display = progress.display(gps(86, second))!;
        expect(x(display.segments.first.first), closeTo(100, .01));
        expect(events.last['evidenceProgress'], closeTo(86, .01));
      }
    },
  );
  test('duplicate and out of order fixes cannot refresh expired evidence', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(120)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(120), p(250)]);
    DateTime time(int seconds) =>
        DateTime.utc(2026).add(Duration(seconds: seconds));
    progress.display(gps(100, 1), now: time(1));
    progress.display(gps(110, 1), now: time(92));
    progress.display(gps(110, 0), now: time(92));
    expect(progress.display(gps(160, 93), now: time(93)), same(original));
    expect(progress.display(gps(180, 94), now: time(94)), same(original));
  });
  test('an older fix restores an approach after arrival evidence expires', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(120)],
    ], '');
    final events = <Map<String, Object?>>[];
    final progress = TrufiBolApproachProgress(
      original,
      main: [p(120), p(250)],
      diagnostics: events.add,
    );
    DateTime time(int seconds) =>
        DateTime.utc(2026).add(Duration(seconds: seconds));
    progress.display(gps(100, 1), now: time(1));
    progress.display(gps(120, 2), now: time(2));
    expect(progress.display(gps(130, 3), now: time(3)), isNull);
    expect(progress.display(gps(120, 2), now: time(94)), same(original));
    expect(events.last['reason'], 'timestamp_not_new');
    expect(progress.display(gps(130, 3), now: time(3)), same(original));
    expect(events.last['reason'], 'timestamp_not_new');
    expect(progress.display(gps(160, 95), now: time(95)), same(original));
    expect(progress.display(gps(180, 96), now: time(96)), same(original));
  });
  test(
    'an older fix preserves a confirmed arrival while evidence is fresh',
    () {
      final original = TrufiBolRouteApproach([
        [p(0), p(120)],
      ], '');
      final progress = TrufiBolApproachProgress(
        original,
        main: [p(120), p(250)],
      );
      DateTime time(int seconds) =>
          DateTime.utc(2026).add(Duration(seconds: seconds));
      progress.display(gps(100, 1), now: time(1));
      progress.display(gps(120, 2), now: time(2));
      expect(progress.display(gps(130, 3), now: time(3)), isNull);
      expect(progress.display(gps(120, 2), now: time(4)), isNull);
      expect(progress.display(gps(120, 2), now: time(94)), same(original));
    },
  );
  test('an expired duplicate restores a previously hidden approach', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(120)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(120), p(250)]);
    DateTime time(int seconds) =>
        DateTime.utc(2026).add(Duration(seconds: seconds));
    progress.display(gps(100, 1), now: time(1));
    progress.display(gps(120, 2), now: time(2));
    expect(progress.display(gps(130, 3), now: time(3)), isNull);
    expect(progress.display(gps(130, 3), now: time(94)), same(original));
  });
  test('evidence expires after, not at, the 90 second boundary', () {
    DateTime time(int seconds) =>
        DateTime.utc(2026).add(Duration(seconds: seconds));
    for (final elapsed in [89, 90, 91]) {
      final events = <Map<String, Object?>>[];
      final original = TrufiBolRouteApproach([
        [p(0), p(120)],
      ], '');
      final progress = TrufiBolApproachProgress(
        original,
        main: [p(120), p(250)],
        diagnostics: events.add,
      );
      progress.display(gps(100, 1), now: time(1));
      progress.display(gps(160, elapsed + 1), now: time(elapsed + 1));
      expect(events.last['arrivalObservations'], elapsed <= 90 ? 1 : 0);
    }
  });
  test('delayed fixes and signal loss invalidate pending arrival', () {
    DateTime time(int seconds) =>
        DateTime.utc(2026).add(Duration(seconds: seconds));
    for (final missing in [true, false]) {
      final original = TrufiBolRouteApproach([
        [p(0), p(120)],
      ], '');
      final progress = TrufiBolApproachProgress(
        original,
        main: [p(120), p(250)],
      );
      progress.display(gps(100, 1), now: time(1));
      progress.display(gps(160, 2), now: time(2));
      if (missing) {
        progress.display(null, now: time(3));
      } else {
        progress.display(gps(161, 3), now: time(94));
      }
      expect(progress.display(gps(180, 95), now: time(95)), same(original));
      expect(progress.display(gps(190, 96), now: time(96)), same(original));
    }
  });
  test('expiry between arrival observations requires fresh evidence again', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(120)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(120), p(250)]);
    progress.display(gps(100, 1));
    progress.display(gps(160, 2));
    expect(progress.display(gps(180, 92)), same(original));
    progress.display(gps(100, 93));
    expect(progress.display(gps(160, 94)), same(original));
    expect(progress.display(gps(180, 95)), isNull);
  });
  test('off route interruption clears pending arrival and evidence', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(120)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(120), p(250)]);
    progress.display(gps(100, 1));
    progress.display(gps(160, 2));
    expect(progress.display(gps(160, 3, 60)), same(original));
    expect(progress.display(gps(180, 4)), same(original));
    expect(progress.display(gps(190, 5)), same(original));
  });
  test('recovery outside the final 30 metres cannot confirm arrival', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(120)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(120), p(250)]);
    progress.display(gps(100, 1));
    progress.display(null);
    progress.display(gps(86, 2));
    expect(progress.display(gps(160, 3)), same(original));
    expect(progress.display(gps(180, 4)), same(original));
    progress.display(gps(100, 5));
    expect(progress.display(gps(160, 6)), same(original));
    expect(progress.display(gps(180, 7)), isNull);
  });
  test('expired pending reversal is not confirmed by a later observation', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(200)],
    ], '');
    final progress = TrufiBolApproachProgress(original);
    progress.display(gps(100, 1));
    progress.display(gps(50, 102));
    final display = progress.display(gps(48, 193))!;
    expect(x(display.segments.first.first), closeTo(100, .01));
    final confirmed = progress.display(gps(47, 194))!;
    expect(x(confirmed.segments.first.first), closeTo(47, .01));
  });
  test('ambiguous recovery cannot use expired visual progress as context', () {
    final events = <Map<String, Object?>>[];
    final original = TrufiBolRouteApproach([
      [p(-100), p(100), p(100, 10), p(-100, 10)],
    ], '');
    final progress = TrufiBolApproachProgress(
      original,
      diagnostics: events.add,
    );
    progress.display(gps(-80, 1, 0));
    expect(progress.display(gps(0, 102, 5)), same(original));
    expect(events.last['reason'], 'ambiguous_projection');
    expect(events.last['evidenceProgress'], isNull);
  });
  test('diagnostics describe ambiguous projection, reversal and arrival', () {
    final events = <Map<String, Object?>>[];
    final crossing = TrufiBolRouteApproach([
      [p(-100), p(100), p(100, 10), p(-100, 10)],
    ], '');
    TrufiBolApproachProgress(
      crossing,
      diagnostics: events.add,
    ).display(gps(0, 1, 5));
    expect(events.last['reason'], 'ambiguous_projection');
    events.clear();
    final original = TrufiBolRouteApproach([
      [p(0), p(200)],
    ], '');
    final progress = TrufiBolApproachProgress(
      original,
      diagnostics: events.add,
    );
    progress.display(gps(100, 1));
    progress.display(gps(50, 2));
    progress.display(gps(48, 3));
    expect(
      events.map((e) => e['event']),
      containsAllInOrder([
        'progress',
        'backward_pending',
        'backward_confirmed',
      ]),
    );
    progress.display(gps(185, 4));
    progress.display(gps(200, 5));
    progress.display(gps(200, 6));
    expect(
      events.map((e) => e['event']),
      containsAllInOrder(['arrival_pending', 'arrival_confirmed']),
    );
  });
  test(
    'opt-in diagnostics report projection and restoration without credentials',
    () {
      final events = <Map<String, Object?>>[];
      final original = TrufiBolRouteApproach([
        [p(0), p(100)],
      ], '');
      final progress = TrufiBolApproachProgress(
        original,
        diagnostics: events.add,
      );
      progress.display(gps(40, 1, 3));
      progress.display(null);
      expect(events.first['event'], 'progress');
      expect(events.first['distance'], closeTo(3, .01));
      expect(events.first['originalLength'], closeTo(100, .01));
      expect(events.first['remainingLength'], closeTo(60, .01));
      expect(events.last['reason'], 'gps_unavailable');
      expect(events.toString(), isNot(contains('credential')));
    },
  );
  test('projects onto curved edges, advances and retains the exact end', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(100), p(100, 100)],
    ], 'purple');
    final progress = TrufiBolApproachProgress(original);
    final first = progress.display(gps(50, 1, 4))!;
    expect(x(first.segments.single.first), closeTo(50, .01));
    final next = progress.display(gps(100, 2, 50))!;
    expect(next.segments.single.first.latitude * 111195, closeTo(50, .01));
    expect(next.segments.single.last, original.segments.single.last);
    expect(original.segments.single.first, p(0));
  });
  test(
    'ignores repeated and older observations and suppresses noise, then allows confirmed reversal',
    () {
      final original = TrufiBolRouteApproach([
        [p(0), p(200)],
      ], '');
      final progress = TrufiBolApproachProgress(original);
      double start(TrufiBolVehiclePosition g) =>
          x(progress.display(g)!.segments.first.first);
      expect(start(gps(100, 1)), closeTo(100, .01));
      expect(start(gps(160, 1)), closeTo(100, .01));
      expect(start(gps(160, 0)), closeTo(100, .01));
      expect(start(gps(90, 2)), closeTo(100, .01));
      expect(start(gps(50, 3)), closeTo(100, .01));
      expect(start(gps(48, 4)), closeTo(48, .01));
    },
  );
  test(
    'restores on missing and off route GPS and recovers with a newer fix',
    () {
      final original = TrufiBolRouteApproach([
        [p(0), p(200)],
      ], '');
      final progress = TrufiBolApproachProgress(original);
      expect(
        x(progress.display(gps(50, 1))!.segments.first.first),
        closeTo(50, .01),
      );
      expect(progress.display(null), same(original));
      expect(progress.display(gps(50, 1)), same(original));
      expect(progress.display(gps(100, 2, 40)), same(original));
      expect(
        x(progress.display(gps(120, 3))!.segments.first.first),
        closeTo(120, .01),
      );
    },
  );
  test('ambiguous crossing and parallel segments do not guess', () {
    final original = TrufiBolRouteApproach([
      [p(-100), p(100), p(100, 10), p(-100, 10)],
    ], '');
    final progress = TrufiBolApproachProgress(original);
    expect(progress.display(gps(0, 1, 5)), same(original));
  });
  test('keeps disconnected geometry disconnected', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(100)],
      [p(150), p(250)],
    ], '');
    final result = TrufiBolApproachProgress(original).display(gps(50, 1))!;
    expect(result.segments, hasLength(2));
    expect(result.segments.last.first, p(150));
    expect(result.segments.last.last, p(250));
  });
  test('requires two distinct observations to hide at boarding', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(100)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(100), p(200)]);
    expect(progress.display(gps(85, 1)), isNotNull);
    expect(progress.display(gps(100, 2)), isNotNull);
    expect(progress.display(gps(100, 2)), isNotNull);
    expect(progress.display(gps(110, 3)), isNull);
    expect(progress.display(null), same(original));
  });

  test(
    'separated observations beyond boarding confirm only with prior approach',
    () {
      final original = TrufiBolRouteApproach([
        [p(0), p(100)],
      ], '');
      final main = [p(100), p(250)];
      final events = <Map<String, Object?>>[];
      final progress = TrufiBolApproachProgress(
        original,
        main: main,
        diagnostics: events.add,
      );
      progress.display(gps(85, 1));
      expect(progress.display(gps(140, 41)), same(original));
      final restored = events.last;
      expect(restored['reason'], 'off_route');
      expect(restored['beyondBoardingCandidate'], isTrue);
      expect(
        (restored['approachProjection'] as Map)['distance'],
        closeTo(40, .01),
      );
      expect((restored['mainProjection'] as Map)['distance'], closeTo(0, .01));
      expect((restored['mainProjection'] as Map)['offset'], closeTo(40, .01));
      expect(restored['arrivalObservations'], 1);
      expect(progress.display(gps(160, 81)), isNull);
      expect(events.last['event'], 'arrival_confirmed');
      expect(events.last['arrivalHidden'], isTrue);

      final withoutPrior = TrufiBolApproachProgress(original, main: main);
      expect(withoutPrior.display(gps(140, 1)), same(original));
      expect(withoutPrior.display(gps(160, 61)), same(original));
      expect(main, [p(100), p(250)]);
    },
  );

  test('expired approach evidence cannot confirm arrival after recovery', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(100)],
    ], '');
    for (final signalLoss in [false, true]) {
      final progress = TrufiBolApproachProgress(
        original,
        main: [p(100), p(250)],
      );
      progress.display(gps(85, 1));
      if (signalLoss) progress.display(null);
      expect(progress.display(gps(140, 101)), same(original));
      expect(progress.display(gps(160, 121)), same(original));
    }
  });

  test('arrival evidence expires by clock even when new fixes are delayed', () {
    final original = TrufiBolRouteApproach([
      [p(0), p(100)],
    ], '');
    final progress = TrufiBolApproachProgress(original, main: [p(100), p(250)]);
    DateTime time(int second) =>
        DateTime.utc(2026).add(Duration(seconds: second));
    progress.display(gps(85, 1), now: time(1));
    expect(progress.display(gps(140, 41), now: time(101)), same(original));
    expect(progress.display(gps(160, 61), now: time(121)), same(original));
  });

  test(
    'off route diagnosis reports nearest projections without accepting them',
    () {
      final events = <Map<String, Object?>>[];
      final original = TrufiBolRouteApproach([
        [p(0), p(100)],
      ], '');
      final progress = TrufiBolApproachProgress(
        original,
        main: [p(100), p(200)],
        diagnostics: events.add,
      );
      progress.display(gps(85, 1));
      expect(progress.display(gps(140, 2, 50)), same(original));
      final event = events.last;
      expect(event['reason'], 'off_route');
      expect(event['beyondBoardingCandidate'], isFalse);
      expect(
        (event['approachProjection'] as Map)['distance'],
        closeTo(64.03, .02),
      );
      expect((event['mainProjection'] as Map)['distance'], closeTo(50, .01));
      expect(event['confirmedProgress'], closeTo(85, .01));
      expect(event['lengthGeometry'], 'validated_approach');
      expect(event['lengthMethod'], 'local_equirectangular_unrounded');
    },
  );

  test(
    'rounded segment lengths can diverge from unrounded geometry length',
    () {
      const rounded = Distance();
      const precise = Distance(roundResult: false);
      final points = [for (var i = 0; i <= 100; i++) p(i * 1.4)];
      var roundedSum = 0.0;
      var preciseSum = 0.0;
      for (var i = 1; i < points.length; i++) {
        roundedSum += rounded(points[i - 1], points[i]);
        preciseSum += precise(points[i - 1], points[i]);
      }
      expect((roundedSum - preciseSum).abs(), greaterThan(20));
    },
  );
}
