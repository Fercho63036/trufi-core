// Contract parsing helpers. Error messages contain field names, never values.
Map<String, dynamic> object(Object? value) {
  if (value is! Map<String, dynamic>) throw const FormatException('object');
  return value;
}

String string(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) throw FormatException(key);
  return value;
}

int integer(Map<String, dynamic> json, String key, {int min = 0}) {
  final value = json[key];
  if (value is! num ||
      !value.isFinite ||
      value != value.roundToDouble() ||
      value < min ||
      value > 9007199254740991) {
    throw FormatException(key);
  }
  return value.toInt();
}

double number(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! num || !value.isFinite) throw FormatException(key);
  return value.toDouble();
}

double latitude(Map<String, dynamic> json) {
  final value = number(json, 'lat');
  if (value < -90 || value > 90) throw const FormatException('lat');
  return value;
}

double longitude(Map<String, dynamic> json) {
  final value = number(json, 'lon');
  if (value < -180 || value > 180) throw const FormatException('lon');
  return value;
}

bool boolean(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! bool) throw FormatException(key);
  return value;
}

DateTime timestamp(Map<String, dynamic> json, String key) {
  final value = string(json, key);
  if (!RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(value)) {
    throw FormatException(key);
  }
  return DateTime.parse(value);
}

/// Clock times belong to Bolivia (UTC-4), never the device timezone.
String localTime(Map<String, dynamic> json, String key) {
  final value = string(json, key);
  if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(value)) {
    throw FormatException(key);
  }
  return value;
}

List<T> list<T>(
  Map<String, dynamic> json,
  String key,
  T Function(Map<String, dynamic>) parse,
) {
  final value = json[key];
  if (value is! List) throw FormatException(key);
  return List.unmodifiable(value.map((entry) => parse(object(entry))));
}

void requireOk(Map<String, dynamic> json) {
  if (json['ok'] != true) throw const FormatException('ok');
}
