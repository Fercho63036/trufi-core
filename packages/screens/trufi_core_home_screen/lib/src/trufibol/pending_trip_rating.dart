import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class PendingTripRating {
  const PendingTripRating({
    required this.osm,
    required this.plate,
    this.line,
    this.uncertain = false,
  });
  final int osm;
  final String plate;
  final String? line;
  final bool uncertain;

  PendingTripRating withUncertain(bool value) =>
      PendingTripRating(osm: osm, plate: plate, line: line, uncertain: value);
}

class PendingTripRatingStore {
  static const _key = 'trufibol.pending_trip_rating';

  Future<PendingTripRating?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_key);
    if (value == null) return null;
    try {
      final data = jsonDecode(value) as Map<String, dynamic>;
      final osm = data['osm'];
      final plate = data['plate'];
      final line = data['line'];
      final uncertain = data['uncertain'];
      if (osm is! int ||
          osm <= 0 ||
          osm > 9007199254740991 ||
          plate is! String ||
          plate.trim().isEmpty ||
          (line != null && line is! String) ||
          uncertain is! bool) {
        return null;
      }
      return PendingTripRating(
        osm: osm,
        plate: plate,
        line: line,
        uncertain: uncertain,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> write(PendingTripRating value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
      _key,
      jsonEncode({
        'osm': value.osm,
        'plate': value.plate,
        'line': value.line,
        'uncertain': value.uncertain,
      }),
    )) {
      throw StateError('Unable to save pending rating');
    }
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_key)) {
      throw StateError('Unable to clear pending rating');
    }
  }
}
