import 'json_fields.dart' as f;

/// Dates are represented as UTC instants at midnight in Bolivia (UTC-4).
DateTime _boliviaDate(Map<String, dynamic> json, String key) {
  final value = f.string(json, key);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw FormatException(key);
  }
  final date = DateTime.tryParse('${value}T00:00:00Z');
  if (date == null || date.toIso8601String().substring(0, 10) != value) {
    throw FormatException(key);
  }
  return date.add(const Duration(hours: 4));
}

class NoticeV2 {
  NoticeV2.fromJson(Map<String, dynamic> json)
    : id = f.integer(json, 'id', min: 1),
      kind = f.string(json, 'kind'),
      kindLabel = f.string(json, 'kind_label'),
      title = f.string(json, 'title'),
      place = json['place'] == null ? null : f.string(json, 'place'),
      text = json['text'] == null ? null : f.string(json, 'text'),
      authority = f.string(json, 'authority'),
      validFrom = _boliviaDate(json, 'from'),
      validTo = json['to'] == null ? null : _boliviaDate(json, 'to'),
      active = f.boolean(json, 'active'),
      lat = json['lat'] == null ? null : f.number(json, 'lat'),
      lon = json['lon'] == null ? null : f.number(json, 'lon'),
      distanceM = json['distance_m'] == null
          ? null
          : f.number(json, 'distance_m');
  final int id;
  final String kind, kindLabel, title, authority;
  final String? place, text;
  final DateTime validFrom;
  final DateTime? validTo;
  final bool active;
  final double? lat, lon, distanceM;
}

class NoticesV2Municipio {
  NoticesV2Municipio.fromJson(Map<String, dynamic> json)
    : id = f.integer(json, 'id', min: 1),
      name = f.string(json, 'name');
  final int id;
  final String name;
}

class NoticesV2Response {
  NoticesV2Response.fromJson(Map<String, dynamic> json)
    : time = f.timestamp(json, 'time'),
      municipio = json['municipio'] == null
          ? null
          : NoticesV2Municipio.fromJson(f.object(json['municipio'])),
      notices = f.list(json, 'avisos', NoticeV2.fromJson) {
    f.requireOk(json);
    if (municipio == null && notices.isNotEmpty) {
      throw const FormatException('municipio');
    }
  }
  final DateTime time;
  final NoticesV2Municipio? municipio;
  final List<NoticeV2> notices;
}
