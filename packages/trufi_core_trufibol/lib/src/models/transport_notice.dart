import 'json_fields.dart' as f;

/// Authority text and validity; no inferred route association.
class TransportNotice {
  TransportNotice({
    required this.id,
    required this.kind,
    required this.title,
    required this.place,
    required this.text,
    required this.authority,
    required this.municipio,
    required this.department,
    required this.lat,
    required this.lon,
    required this.validFrom,
    required this.validTo,
    required this.active,
    required this.municipioId,
    required this.departmentId,
  });

  final int id;
  final String kind;
  final String title;
  final String? place;
  final String? text;
  final String authority;
  final String municipio;
  final String department;
  final double? lat;
  final double? lon;
  final DateTime validFrom;
  final DateTime? validTo;
  final bool active;
  final int municipioId;
  final int departmentId;

  factory TransportNotice.fromJson(Map<String, dynamic> json) {
    if ((json['lat'] == null) != (json['lon'] == null)) {
      throw const FormatException('notice point');
    }
    return TransportNotice(
      id: f.integer(json, 'id', min: 1),
      kind: f.string(json, 'kind'),
      title: f.string(json, 'title'),
      place: json['place'] == null ? null : f.string(json, 'place'),
      text: json['text'] == null ? null : f.string(json, 'text'),
      authority: f.string(json, 'authority'),
      municipio: f.string(json, 'municipio'),
      department: f.string(json, 'department'),
      lat: json['lat'] == null ? null : f.latitude(json),
      lon: json['lon'] == null ? null : f.longitude(json),
      validFrom: f.timestamp(json, 'valid_from'),
      validTo: json['valid_to'] == null ? null : f.timestamp(json, 'valid_to'),
      active: f.boolean(json, 'active'),
      municipioId: f.integer(json, 'municipio_id', min: 1),
      departmentId: f.integer(json, 'department_id', min: 1),
    );
  }
}
