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
}
