import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  test(
    'geometry and mailbox catalogue keep independent one-hour caches',
    () async {
      final h = Harness(
        handler: (request) async => jsonResponse(
          request.url.path.endsWith('/tipos')
              ? {
                  'kinds': [
                    {'code': 'reclamo', 'label': 'Reclamo'},
                  ],
                  'reclamo_types': [
                    {'code': 'desvio', 'label': 'Desvío'},
                  ],
                  'rating_aspects': <Object>[],
                }
              : {
                  'type': 'FeatureCollection',
                  'attribution': 'Test',
                  'features': <Object>[],
                },
        ),
      );
      addTearDown(h.dispose);

      final geometry = await h.repository.getRouteGeometries(osm: 1);
      final mailbox = await h.repository.getMailboxTypes();
      expect(
        geometry.expiresAt.difference(geometry.fetchedAt),
        const Duration(hours: 1),
      );
      expect(
        mailbox.expiresAt.difference(mailbox.fetchedAt),
        const Duration(hours: 1),
      );
      expect((await h.repository.getRouteGeometries(osm: 1)).fromCache, isTrue);
      expect((await h.repository.getMailboxTypes()).fromCache, isTrue);
      expect(h.requests, hasLength(2));
    },
  );
}
