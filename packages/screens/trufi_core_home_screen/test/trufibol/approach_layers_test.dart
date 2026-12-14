import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_layers.dart';
import 'package:trufi_core_home_screen/src/trufibol/trufibol_route_approach.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';

import 'fakes.dart';

void main() {
  for (final selected in [false, true]) {
    testWidgets(
      'itinerary suppresses extra boarding markers; selected=$selected',
      (tester) async {
        late List<TrufiLayer> layers;
        final line = departureLine();
        final selection = TrufiBolVehicleSelection(
          line: line,
          vehicle: line.next.first,
          source: snapshot(departure(lines: [line])),
          useOriginReference: false,
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates:
                HomeScreenLocalizations.localizationsDelegates,
            supportedLocales: HomeScreenLocalizations.supportedLocales,
            home: Builder(
              builder: (context) {
                layers = buildTrufiBolLayers(
                  context: context,
                  lines: [line],
                  selection: selected ? selection : null,
                  showBoardingMarkers: false,
                  approach: selected
                      ? TrufiBolRouteApproach([
                          [
                            const LatLng(-17.4, -66.16),
                            const LatLng(-17.395, -66.155),
                          ],
                        ], '673AB7')
                      : null,
                );
                return const SizedBox();
              },
            ),
          ),
        );
        expect(layers.expand((layer) => layer.markers), isEmpty);
        expect(
          layers.map((layer) => layer.id),
          selected ? ['trufibol-route-approach'] : isEmpty,
        );
      },
    );
  }
  for (final dark in [false, true]) {
    for (final routeColor in ['673AB7', '']) {
      testWidgets(
        'approach uses itinerary color and lower level; dark=$dark color=$routeColor',
        (tester) async {
          late List<TrufiLayer> layers;
          late Color expected;
          final line = departureLine();
          final selection = TrufiBolVehicleSelection(
            line: line,
            vehicle: line.next.first,
            source: snapshot(departure(lines: [line])),
            useOriginReference: false,
          );
          final points = [
            const LatLng(-17.4, -66.16),
            const LatLng(-17.395, -66.155),
          ];
          final approach = TrufiBolRouteApproach([points], routeColor);
          var visible = true;
          Widget build() => MaterialApp(
            theme: dark ? ThemeData.dark() : ThemeData.light(),
            localizationsDelegates:
                HomeScreenLocalizations.localizationsDelegates,
            supportedLocales: HomeScreenLocalizations.supportedLocales,
            home: Builder(
              builder: (context) {
                expected = routeColor.isEmpty
                    ? Theme.of(context).colorScheme.primary
                    : const Color(0xFF673AB7);
                layers = buildTrufiBolLayers(
                  context: context,
                  selection: visible ? selection : null,
                  approach: visible ? approach : null,
                );
                return const SizedBox();
              },
            ),
          );
          await tester.pumpWidget(build());
          final extension = layers.first;
          expect(extension.id, 'trufibol-route-approach');
          expect(extension.layerLevel, lessThan(1000));
          expect(extension.lines.single.color, expected.withValues(alpha: .35));
          expect(extension.lines.single.lineWidth, 3);
          expect(extension.lines.single.position, points);
          expect(layers.last.markers.single.id, 'trufibol-selected-reference');
          expect(layers.last.layerLevel, greaterThan(2000));
          expect(
            layers
                .expand((l) => l.markers)
                .any((m) => m.id.contains('vehicle')),
            isFalse,
          );
          visible = false;
          await tester.pumpWidget(build());
          expect(layers, isEmpty);
        },
      );
    }
  }
}
