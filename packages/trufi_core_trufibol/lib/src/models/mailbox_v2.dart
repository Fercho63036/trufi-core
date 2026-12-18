import 'json_fields.dart' as fields;
import 'trufibol_exception.dart';

class MailboxChoice {
  const MailboxChoice(this.code, this.label);
  final String code;
  final String label;

  factory MailboxChoice.fromJson(Map<String, dynamic> json) =>
      MailboxChoice(fields.string(json, 'code'), fields.string(json, 'label'));
}

class MailboxTypes {
  MailboxTypes({
    required List<MailboxChoice> kinds,
    required List<MailboxChoice> complaintTypes,
    List<MailboxChoice> ratingAspects = const [],
  }) : ratingAvailable = kinds.any((choice) => choice.code == 'calificacion'),
       ratingAspects = List.unmodifiable(ratingAspects),
       kinds = List.unmodifiable(
         kinds.where((choice) => choice.code != 'calificacion'),
       ),
       complaintTypes = List.unmodifiable(complaintTypes);
  final List<MailboxChoice> kinds;
  final List<MailboxChoice> complaintTypes;
  final List<MailboxChoice> ratingAspects;
  final bool ratingAvailable;

  factory MailboxTypes.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('ok')) fields.requireOk(json);
    return MailboxTypes(
      kinds: _choices(json, 'kinds'),
      complaintTypes: _choices(json, 'reclamo_types'),
      ratingAspects: _choices(json, 'rating_aspects'),
    );
  }

  static List<MailboxChoice> _choices(Map<String, dynamic> json, String key) {
    final choices = fields.list(json, key, MailboxChoice.fromJson);
    final codes = <String>{};
    if (choices.any(
      (choice) =>
          choice.code.trim().isEmpty ||
          choice.label.trim().isEmpty ||
          !codes.add(choice.code),
    )) {
      throw FormatException(key);
    }
    return choices;
  }
}

class MailboxTracePoint {
  const MailboxTracePoint(this.ts, this.lat, this.lon);
  final DateTime ts;
  final double lat, lon;

  Map<String, Object> toJson() => {
    'ts': ts.toUtc().toIso8601String(),
    'lat': lat,
    'lon': lon,
  };
  bool get valid =>
      lat.isFinite && lon.isFinite && lat.abs() <= 90 && lon.abs() <= 180;
}

class MailboxRating {
  MailboxRating({required this.stars, Map<String, int> aspects = const {}})
    : aspects = Map.unmodifiable(aspects);
  final int stars;
  final Map<String, int> aspects;

  bool validFor(MailboxTypes types) =>
      stars >= 1 &&
      stars <= 5 &&
      aspects.entries.every(
        (entry) =>
            entry.key != 'stars' &&
            types.ratingAspects.any((choice) => choice.code == entry.key) &&
            entry.value >= 1 &&
            entry.value <= 5,
      );

  Map<String, int> toJson() => {'stars': stars, ...aspects};
}

class MailboxReport {
  MailboxReport({
    required this.kind,
    this.type,
    this.rating,
    this.text,
    List<MailboxTracePoint> trace = const [],
    this.ts,
    this.lat,
    this.lon,
    this.osm,
    this.plate,
    this.wantsReply = false,
    this.name,
    this.phone,
    this.email,
  }) : trace = List.unmodifiable(trace);
  final String kind;
  final MailboxRating? rating;
  final String? type, text, plate, name, phone, email;
  final List<MailboxTracePoint> trace;
  final DateTime? ts;
  final double? lat, lon;
  final int? osm;
  final bool wantsReply;

  Map<String, Object> toJson(DateTime now, MailboxTypes types) {
    bool validTime(DateTime time, Duration age) =>
        !time.isAfter(now) && now.difference(time) <= age;
    if (!(kind == 'calificacion'
            ? types.ratingAvailable
            : types.kinds.any((choice) => choice.code == kind)) ||
        (kind == 'calificacion'
            ? rating == null || !rating!.validFor(types)
            : rating != null) ||
        (kind == 'reclamo' &&
            !types.complaintTypes.any((choice) => choice.code == type)) ||
        (text?.runes.length ?? 0) > 2000 ||
        trace.length > 40 ||
        (osm != null && (osm! <= 0 || osm! > 9007199254740991)) ||
        trace.any(
          (p) => !p.valid || !validTime(p.ts, const Duration(minutes: 3)),
        ) ||
        (trace.isEmpty &&
            ((lat == null) != (lon == null) ||
                (lat != null && !MailboxTracePoint(now, lat!, lon!).valid) ||
                (ts != null && !validTime(ts!, const Duration(days: 7)))))) {
      throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
    }
    for (var i = 1; i < trace.length; i++) {
      if (trace[i].ts.difference(trace[i - 1].ts) <
          const Duration(seconds: 15)) {
        throw const TrufiBolException(TrufiBolErrorKind.invalidRequest);
      }
    }
    return {
      'kind': kind,
      if (kind == 'reclamo') 'type': type!,
      if (rating != null) 'rating': rating!.toJson(),
      if (text != null && text!.trim().isNotEmpty) 'text': text!.trim(),
      if (trace.isNotEmpty) 'trace': trace.map((p) => p.toJson()).toList(),
      if (trace.isEmpty && ts != null) 'ts': ts!.toUtc().toIso8601String(),
      if (trace.isEmpty && lat != null) 'lat': lat!,
      if (trace.isEmpty && lon != null) 'lon': lon!,
      'osm': ?osm,
      if (plate != null && plate!.trim().isNotEmpty) 'plate': plate!.trim(),
      'wants_reply': wantsReply,
      if (wantsReply)
        'contact': {
          if (name != null && name!.trim().isNotEmpty) 'name': name!.trim(),
          if (phone != null && phone!.trim().isNotEmpty) 'phone': phone!.trim(),
          if (email != null && email!.trim().isNotEmpty) 'email': email!.trim(),
        },
    };
  }
}

bool validMailboxTicket(String ticket) =>
    RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(ticket);

class MailboxReceipt {
  const MailboxReceipt({
    required this.ticket,
    required this.kind,
    this.type,
    required this.level,
    this.plate,
    this.line,
    this.ramal,
    this.organisation,
    required this.candidates,
    this.gpsCheck,
    required this.delivered,
  });
  final String ticket, kind, level;
  final String? type, plate, line, ramal, organisation, gpsCheck;
  final List<String> candidates;
  final bool delivered;

  factory MailboxReceipt.fromJson(Map<String, dynamic> json) {
    fields.requireOk(json);
    final match = fields.object(json['match']);
    final ticket = fields.string(json, 'ticket');
    final level = fields.string(match, 'level');
    final candidates = match['candidates'];
    if (!validMailboxTicket(ticket) ||
        !const [
          'identificado',
          'probable',
          'placa',
          'solo_linea',
          'ninguno',
        ].contains(level) ||
        candidates is! List ||
        candidates.any((c) => c is! String)) {
      throw const FormatException('match/ticket');
    }
    return MailboxReceipt(
      ticket: ticket,
      kind: fields.string(json, 'kind'),
      type: _optional(json, 'type'),
      level: level,
      plate: _optional(match, 'plate'),
      line: _optional(match, 'line'),
      ramal: _optional(match, 'ramal'),
      organisation: _optional(match, 'organisation'),
      candidates: List.unmodifiable(candidates.cast<String>()),
      gpsCheck: _optional(json, 'gps_check'),
      delivered: fields.boolean(json, 'delivered_to_organisation'),
    );
  }
}

String? _optional(Map<String, dynamic> json, String key) =>
    json[key] == null ? null : fields.string(json, key);

class MailboxTicket {
  const MailboxTicket(this.ticket, this.kind, this.status, this.created);
  final String ticket, kind, status;
  final DateTime created;
  factory MailboxTicket.fromJson(Map<String, dynamic> json) {
    fields.requireOk(json);
    final ticket = fields.string(json, 'ticket');
    final status = fields.string(json, 'status');
    if (!validMailboxTicket(ticket) ||
        !const ['nuevo', 'en_revision', 'resuelto'].contains(status)) {
      throw const FormatException('ticket/status');
    }
    return MailboxTicket(
      ticket,
      fields.string(json, 'kind'),
      status,
      fields.timestamp(json, 'created'),
    );
  }
}
