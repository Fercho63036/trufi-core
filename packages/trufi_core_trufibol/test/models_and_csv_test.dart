import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'support.dart';

void main() {
  test(
    'sanitized Postman response: all lines and SIM plates, ETA zero, UTC instant',
    () {
      final response = DepartureResponse.fromJson(departureJson());
      expect(response.ok, isTrue);
      expect(response.time, DateTime.utc(2026, 12, 14, 14, 55, 8));
      expect(response.origin.radiusM, 0);
      expect(response.lines.map((line) => line.osm), [
        10692381,
        9124195,
        9118541,
      ]);
      expect(response.lines.first.next.first.etaMin, 0);
      expect(response.lines.first.next.map((vehicle) => vehicle.plate), [
        '9120SIM',
        '9316SIM',
        '9113SIM',
      ]);
      expect(response.lines.first.stop, isNull);
      expect(response.lines.first.next.first.reachable, isNull);
      expect(response.lines.first.next.first.time, '10:55');
      expect(() => response.lines.clear(), throwsUnsupportedError);
      expect(() => response.lines.first.next.clear(), throwsUnsupportedError);
    },
  );

  test(
    'radius: boarding point, null bearing and reachable false remain distinct',
    () {
      final json = departureJson();
      json['origin']['radius_m'] = 300;
      json['lines'][0]['stop'] = {
        'lat': -17.39,
        'lon': -66.15,
        'distance_m': 10,
        'bearing': null,
        'walk_min': 0,
      };
      json['lines'][0]['next'][0]['reachable'] = false;
      json['lines'][0]['next'][1]['reachable'] = true;
      final response = DepartureResponse.fromJson(json);
      expect(response.origin.radiusM, 300);
      expect(response.lines.first.stop!.bearing, isNull);
      expect(response.lines.first.next[0].reachable, isFalse);
      expect(response.lines.first.next[1].reachable, isTrue);
    },
  );

  test('empty lines are valid and unknown fields are ignored', () {
    final json = departureJson()..['new_field'] = {'unknown': true};
    json['lines'] = [];
    expect(DepartureResponse.fromJson(json).lines, isEmpty);
  });

  for (final mutation in <String, void Function(Map<String, dynamic>)>{
    'ok false': (json) => json['ok'] = false,
    'missing origin': (json) => json.remove('origin'),
    'invalid latitude': (json) => json['origin']['lat'] = 200,
    'numeric line': (json) => json['lines'][0]['line'] = 10,
    'negative ETA': (json) => json['lines'][0]['next'][0]['eta_min'] = -1,
    'fractional OSM': (json) => json['lines'][0]['osm'] = 1.5,
    'bad local time': (json) => json['lines'][0]['time'] = '28:00',
    'missing offset': (json) => json['time'] = '2026-12-14T10:55:08',
    'invalid reachable': (json) =>
        json['lines'][0]['next'][0]['reachable'] = 'false',
  }.entries) {
    test('invalid JSON: ${mutation.key}', () {
      final json = departureJson();
      mutation.value(json);
      expect(() => DepartureResponse.fromJson(json), throwsFormatException);
    });
  }

  test(
    'notices retain nullable fields, point-free notices, active and future',
    () {
      final response = NoticesResponse.fromJson(noticesJson());
      final active = response.notices.first;
      expect(active.active, isTrue);
      expect([
        active.place,
        active.text,
        active.lat,
        active.lon,
        active.validTo,
      ], everyElement(isNull));
      expect(response.notices.last.active, isFalse);
      expect(response.notices.last.text, 'Texto original de la autoridad');
      expect(response.notices.last.validFrom, DateTime.utc(2026, 12, 17, 12));
      expect(() => response.notices.clear(), throwsUnsupportedError);
    },
  );

  test('notice with half a point is invalid, never invents a coordinate', () {
    final json = noticesJson();
    json['notices'][0]['lat'] = -17.38;
    expect(() => NoticesResponse.fromJson(json), throwsFormatException);
  });

  test(
    'catalog evidence sample preserves zero prefixes, accents and OSM aliases',
    () {
      final routes = const RoutesCsvParser().parse(
        fixture('routes_sample.csv'),
      );
      expect(routes, hasLength(8));
      expect(routes.map((route) => route.line).take(6), [
        '010',
        '010',
        '012',
        '012',
        '03',
        '03',
      ]);
      final aliases = routes
          .where((route) => route.osmRouteId == 20287610)
          .toList();
      expect(aliases.map((route) => route.subline), [
        '134 - Amarillo A',
        '134 - Verde',
      ]);
      expect(routes[4].from, 'Calle Curupau');
      expect(() => routes.clear(), throwsUnsupportedError);
    },
  );

  const header =
      'osm_route_id,route_name,from,to,line,subline,operator,municipio_code';
  test(
    'CSV handles BOM, CRLF, commas, quotes, multiline and trailing empty cell',
    () {
      final routes = const RoutesCsvParser().parse(
        '\uFEFF$header\r\n'
        '123,"Línea, ""azul""","Calle\r\nNorte",Sur,010,Variante,Operador,\r\n\r\n',
      );
      expect(routes.single.routeName, 'Línea, "azul"');
      expect(routes.single.from, 'Calle\r\nNorte');
      expect(routes.single.municipioCode, '');
    },
  );

  test('CSV maps by header, accepts additive columns', () {
    final routes = const RoutesCsvParser().parse(
      'extra,to,from,osm_route_id,line,route_name,subline,operator,municipio_code\n'
      'ignored,B,A,42,Z12,Route,Variant,Operator,CBBA',
    );
    expect(routes.single.osmRouteId, 42);
    expect(routes.single.line, 'Z12');
    expect(routes.single.to, 'B');
  });

  for (final bad in [
    '',
    'wrong,header',
    '$header\n1,too,few',
    '$header\n1,"unclosed',
    '$header\n1,"quoted"x,A,B,010,V,O,M',
    '$header\n1,un"expected,A,B,010,V,O,M',
    '$header\nwrong,N,A,B,010,V,O,M',
    '$header\n0,N,A,B,010,V,O,M',
    '$header\n1.5,N,A,B,010,V,O,M',
  ]) {
    test('malformed CSV rejected (${bad.length} characters)', () {
      expect(() => const RoutesCsvParser().parse(bad), throwsFormatException);
    });
  }
}
