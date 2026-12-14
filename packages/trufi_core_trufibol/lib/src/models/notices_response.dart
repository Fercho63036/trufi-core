import 'json_fields.dart' as f;
import 'transport_notice.dart';

/// Notices are independent of arrival estimates.
class NoticesResponse {
  NoticesResponse({
    required this.ok,
    required this.time,
    required List<TransportNotice> notices,
  }) : notices = List.unmodifiable(notices);

  final bool ok;
  final DateTime time;
  final List<TransportNotice> notices;

  factory NoticesResponse.fromJson(Map<String, dynamic> json) {
    f.requireOk(json);
    return NoticesResponse(
      ok: f.boolean(json, 'ok'),
      time: f.timestamp(json, 'time'),
      notices: f.list(json, 'notices', TransportNotice.fromJson),
    );
  }
}
