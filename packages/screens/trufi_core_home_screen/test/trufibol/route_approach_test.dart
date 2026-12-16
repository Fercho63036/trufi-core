import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_geometry.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_route_approach.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

LatLng p(double x, [double y = 0]) => LatLng(y / 111195, x / 111195);
Leg leg(List<LatLng> points) => Leg(
  mode: 'BUS',
  startTime: DateTime(2026),
  endTime: DateTime(2026),
  duration: Duration.zero,
  distance: 0,
  transitLeg: true,
  decodedPoints: points,
  fromPlace: Place(
    name: 'board',
    lat: points.first.latitude,
    lon: points.first.longitude,
  ),
  toPlace: Place(
    name: 'alight',
    lat: points.last.latitude,
    lon: points.last.longitude,
  ),
  route: const Route(id: 'test', color: '673AB7'),
);
TrufiBolRouteApproach? clip(List<LatLng> shape, List<LatLng> planned) =>
    clipTrufiBolApproach(
      TrufiBolRouteGeometry(points: shape, color: 'FF00AA'),
      leg(planned),
    );

void main() {
  test('preserves GeoJSON attribution on the selected approach', () {
    final result = clipTrufiBolApproach(
      TrufiBolRouteGeometry(
        points: [p(0), p(400)],
        attribution: '© OpenStreetMap contributors (ODbL)',
      ),
      leg([p(100), p(300)]),
    );
    expect(result?.attribution, '© OpenStreetMap contributors (ODbL)');
  });
  test('reports a typed reason for rejected geometry', () {
    String? reason;
    final result = clipTrufiBolApproach(
      TrufiBolRouteGeometry(points: [p(0)]),
      leg([p(100), p(200)]),
      onRejected: (value) => reason = value,
    );
    expect(result, isNull);
    expect(reason, 'invalid_coordinates_or_geometry');
  });
  test(
    'clips inside edges, keeps original geometry and omits main and tail',
    () {
      final shape = [p(0), p(400)];
      final planned = [p(100), p(300)];
      final result = clip(shape, planned)!;
      expect(result.color, '673AB7');
      expect(result.segments.single.first, p(0));
      expect(result.segments.single.last, p(100));
      expect(
        result.segments.single.every((v) => v.longitude <= p(100).longitude),
        isTrue,
      );
      expect(shape, [p(0), p(400)]);
      expect(planned, [p(100), p(300)]);
      expect(() => result.segments.first.clear(), throwsUnsupportedError);
    },
  );
  test(
    'accepts dense vertices without treating adjacent projections as visits',
    () {
      expect(
        clip(
          [for (var x = 0; x <= 400; x += 5) p(x.toDouble())],
          [p(101), p(301)],
        ),
        isNotNull,
      );
    },
  );
  test(
    'rejects reversed circulation and a wrong interior with matching ends',
    () {
      expect(clip([p(0), p(400)], [p(300), p(100)]), isNull);
      expect(clip([p(0), p(400)], [p(100), p(200, 80), p(300)]), isNull);
    },
  );
  test('matches full circular leg in order, not first nearest crossing', () {
    final shape = [
      p(-200),
      p(0),
      p(200),
      p(200, 200),
      p(0, 200),
      p(0),
      p(0, -200),
    ];
    final planned = [p(0), p(200), p(200, 200), p(0, 200), p(0)];
    expect(clip(shape, planned)!.segments.last.last, p(0));
  });
  test('uses interior direction at a repeated crossing', () {
    final shape = [
      p(-200),
      p(0),
      p(200, 200),
      p(-200, 200),
      p(0),
      p(200, -200),
    ];
    expect(clip(shape, [p(0), p(100, -100)])!.segments.last.last, p(0));
  });
  test('identical repeated passages are ambiguous and never guessed', () {
    final shape = [p(-200), p(0), p(200), p(200, 200), p(0, 200), p(0), p(200)];
    expect(clip(shape, [p(0), p(200)]), isNull);
  });
  test('no wrapping a circle or reversing to force endpoint order', () {
    final shape = [p(0), p(200), p(200, 200), p(0, 200), p(0)];
    expect(clip(shape, [p(0, 100), p(0), p(100)]), isNull);
  });
  test('invalid, absent, degenerate or off-route evidence fails closed', () {
    for (final shape in <List<LatLng>>[
      [],
      [p(0)],
      [p(0), p(0)],
      [const LatLng(95, 0), p(300)],
    ]) {
      expect(clip(shape, [p(100), p(200)]), isNull);
    }
    expect(clip([p(0), p(300)], [p(100, 50), p(200, 50)]), isNull);
    final g = TrufiBolRouteGeometry(points: [p(0), p(300)]);
    expect(
      clipTrufiBolApproach(
        g,
        leg([p(100), p(200)]).copyWith(decodedPoints: []),
      ),
      isNull,
    );
    expect(
      clipTrufiBolApproach(
        g,
        leg([p(100), p(200)]).copyWith(transitLeg: false),
      ),
      isNull,
    );
  });
  test('boarding at shape start needs no extension', () {
    expect(clip([p(0), p(300)], [p(0), p(200)]), isNull);
  });
  test('repeated prefix road is excised without bridging hidden sections', () {
    final shape = [p(0), p(200), p(200, 100), p(-100, 100), p(-100), p(300)];
    final result = clip(shape, [p(-100), p(300)])!;
    expect(result.segments, hasLength(1));
    expect(result.segments.single.last, p(-100));
    expect(
      result.segments.single.every((v) => v.latitude > 0 || v == p(-100)),
      isTrue,
    );
  });
  test('curved arrival preserves vertices all the way to boarding', () {
    final shape = [p(-100, -100), p(-12, -12), p(-12), p(0), p(100)];
    final result = clip(shape, [p(0), p(100)])!;
    expect(
      result.segments.single,
      containsAllInOrder([p(-12, -12), p(-12), p(0)]),
    );
    expect(result.segments.single.last, p(0));
  });
  test('dense geometry connects at boarding inside an edge', () {
    final result = clip(
      [for (var x = 0; x <= 400; x += 5) p(x.toDouble())],
      [p(101), p(301)],
    )!;
    expect(
      result.segments.single.last.longitude,
      closeTo(p(101).longitude, 1e-12),
    );
  });
  for (final offset in [.1, 5.0, 14.99]) {
    test('offset GTFS ($offset m) stays visible without a connector', () {
      final result = clip([p(0, offset), p(400, offset)], [p(100), p(300)])!;
      expect(result.segments.single.first, p(0, offset));
      expect(
        result.segments.single.last.longitude,
        closeTo(p(100).longitude, 1e-12),
      );
      expect(
        result.segments.single.every(
          (point) =>
              (point.latitude - p(0, offset).latitude).abs() < 1e-12 &&
              point.longitude <= p(100).longitude + 1e-12,
        ),
        isTrue,
      );
    });
  }
  test('offset itinerary start retains the GTFS boarding projection', () {
    final result = clipTrufiBolApproach(
      TrufiBolRouteGeometry(points: [p(0), p(400)]),
      leg([p(100), p(300)]).copyWith(decodedPoints: [p(100, 5), p(300)]),
    )!;
    expect(result.segments.single.last, p(100));
    expect(
      result.segments.single.every((point) => point.latitude == 0),
      isTrue,
    );
  });
  test('offset above 15 m is omitted', () {
    expect(clip([p(0, 15.01), p(400, 15.01)], [p(100), p(300)]), isNull);
    expect(
      clipTrufiBolApproach(
        TrufiBolRouteGeometry(points: [p(0), p(400)]),
        leg([p(100), p(300)]).copyWith(decodedPoints: [p(100, 15.01), p(300)]),
      ),
      isNull,
    );
  });
  test('boarding tolerance does not allow sources more than 15 m apart', () {
    expect(
      clipTrufiBolApproach(
        TrufiBolRouteGeometry(points: [p(0, 10), p(400, 10)]),
        leg([p(100), p(300)]).copyWith(decodedPoints: [p(100, -10), p(300)]),
      ),
      isNull,
    );
  });
  test(
    'terminal repeated road cannot be restored by the boarding exception',
    () {
      expect(
        clip([p(200, 100), p(10, 100), p(10), p(0), p(100)], [p(0), p(100)]),
        isNull,
      );
    },
  );
  test('terminal crossing away from boarding is not restored', () {
    expect(
      clip([p(-100, 10), p(10, 10), p(10, -10), p(0), p(100)], [p(0), p(100)]),
      isNull,
    );
  });
  test('work budget omits optional context for oversized geometry', () {
    expect(clip([p(0), p(200000)], [p(100), p(199000)]), isNull);
  });
}
