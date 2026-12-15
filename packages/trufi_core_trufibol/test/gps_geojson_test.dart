import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

void main() {
  final generated = DateTime.utc(2026, 12, 15, 13, 57, 28);
  Map<String, Object?> vehicle({Object? coordinates, Object? direction = 1}) =>
      {
        'geometry': {
          'type': 'Point',
          'coordinates': coordinates ?? [-66.155476, -17.385856],
        },
        'properties': {
          'plate': ' 9161sim ',
          'osm_route_id': 10692381,
          'direction_id': direction,
          'timestamp': '2026-12-15T13:57:01Z',
          'age_s': 27,
          'speed_kmh': 0,
          'course': 237,
        },
      };
  test('parses GPS longitude first and preserves vehicle identity', () {
    final snapshot = TrufiBolGpsSnapshot.fromJson({
      'type': 'FeatureCollection',
      'generated': '2026-12-15T13:57:28Z',
      'features': [vehicle()],
    });
    final v = snapshot.vehicles.single;
    expect(v.lon, -66.155476);
    expect(v.lat, -17.385856);
    expect(v.plate, '9161SIM');
    expect(v.simulated, true);
    expect(v.speedKmh, 0);
    expect(v.course, 237);
    expect(v.freshAt(generated.add(const Duration(seconds: 62))), true);
    expect(v.freshAt(generated.add(const Duration(seconds: 64))), false);
  });
  test('rejects invalid point and direction', () {
    expect(
      () => TrufiBolVehiclePosition.fromJson(vehicle(coordinates: [-181, 0])),
      throwsFormatException,
    );
    expect(
      () => TrufiBolVehiclePosition.fromJson(vehicle(direction: 2)),
      throwsFormatException,
    );
  });
  test('parses route geometry with attribution', () {
    final routes = TrufiBolRouteGeometries.fromJson({
      'type': 'FeatureCollection',
      'attribution': '© OpenStreetMap contributors',
      'features': [
        {
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [-66.2, -17.4],
              [-66.1, -17.3],
            ],
          },
          'properties': {'osm_route_id': 10692381, 'direction_id': 1},
        },
      ],
    });
    expect(routes.routes.single.points.first, (-66.2, -17.4));
    expect(routes.attribution, contains('OpenStreetMap'));
  });
}
