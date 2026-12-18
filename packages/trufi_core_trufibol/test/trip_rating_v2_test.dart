import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18);
  final types = MailboxTypes.fromJson({
    'kinds': [
      {'code': 'calificacion', 'label': 'Calificación'},
      {'code': 'reclamo', 'label': 'Reclamo'},
    ],
    'reclamo_types': <Object>[],
    'rating_aspects': [
      {'code': 'trato', 'label': 'Trato'},
      {'code': 'limpieza', 'label': 'Limpieza'},
    ],
  });
  test('serializes rating using catalogue aspects and validated context', () {
    final report = MailboxReport(
      kind: 'calificacion',
      osm: 42,
      plate: '123ABC',
      text: ' Bien ',
      rating: MailboxRating(stars: 4, aspects: {'trato': 5}),
    );
    expect(report.toJson(now, types), {
      'kind': 'calificacion',
      'rating': {'stars': 4, 'trato': 5},
      'text': 'Bien',
      'osm': 42,
      'plate': '123ABC',
      'wants_reply': false,
    });
    expect(types.kinds.single.code, 'reclamo');
  });
  test('rejects missing, out of range and unknown ratings', () {
    for (final report in [
      MailboxReport(kind: 'calificacion'),
      MailboxReport(kind: 'calificacion', rating: MailboxRating(stars: 0)),
      MailboxReport(kind: 'calificacion', rating: MailboxRating(stars: 6)),
      MailboxReport(
        kind: 'calificacion',
        rating: MailboxRating(stars: 3, aspects: {'trato': 0}),
      ),
      MailboxReport(
        kind: 'calificacion',
        rating: MailboxRating(stars: 3, aspects: {'unknown': 4}),
      ),
      MailboxReport(kind: 'reclamo', rating: MailboxRating(stars: 3)),
    ]) {
      expect(
        () => report.toJson(now, types),
        throwsA(isA<TrufiBolException>()),
      );
    }
  });
}
