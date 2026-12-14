import '../models/trufibol_route.dart';

/// RFC 4180-style CSV parser specific to the public TrufiBol catalog.
/// All cells remain strings until the OSM ID is explicitly validated.
class RoutesCsvParser {
  const RoutesCsvParser();

  List<TrufiBolRoute> parse(String content) {
    if (content.startsWith('\uFEFF')) content = content.substring(1);
    final rows = _rows(content);
    if (rows.isEmpty) throw const FormatException('Missing CSV header');
    const columns = [
      'osm_route_id',
      'route_name',
      'from',
      'to',
      'line',
      'subline',
      'operator',
      'municipio_code',
    ];
    final header = rows.first;
    if (header.toSet().length != header.length ||
        columns.any((column) => !header.contains(column))) {
      throw const FormatException('Invalid CSV header');
    }
    final result = <TrufiBolRoute>[];
    for (final row in rows.skip(1)) {
      if (row.length != header.length) {
        throw const FormatException('Invalid CSV row width');
      }
      String cell(String column) => row[header.indexOf(column)];
      final rawId = cell('osm_route_id');
      final osm = int.tryParse(rawId);
      if (!RegExp(r'^\d+$').hasMatch(rawId) ||
          osm == null ||
          osm <= 0 ||
          osm > 9007199254740991) {
        throw const FormatException('Invalid OSM ID');
      }
      result.add(
        TrufiBolRoute(
          osmRouteId: osm,
          routeName: cell('route_name'),
          from: cell('from'),
          to: cell('to'),
          line: cell('line'),
          subline: cell('subline'),
          operator: cell('operator'),
          municipioCode: cell('municipio_code'),
        ),
      );
    }
    return List.unmodifiable(result);
  }

  List<List<String>> _rows(String content) {
    final rows = <List<String>>[];
    var row = <String>[];
    var cell = StringBuffer();
    var quoted = false;
    var closedQuote = false;
    void endCell() {
      row.add(cell.toString());
      cell = StringBuffer();
      closedQuote = false;
    }

    void endRow() {
      endCell();
      // Ignore blank physical lines, but retain explicit empty cells.
      if (row.length != 1 || row.single.isNotEmpty) rows.add(row);
      row = <String>[];
    }

    for (var i = 0; i < content.length; i++) {
      final char = content[i];
      if (quoted) {
        if (char == '"') {
          if (i + 1 < content.length && content[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            quoted = false;
            closedQuote = true;
          }
        } else {
          cell.write(char);
        }
      } else if (char == ',') {
        endCell();
      } else if (char == '\n' || char == '\r') {
        if (char == '\r' && i + 1 < content.length && content[i + 1] == '\n') {
          i++;
        }
        endRow();
      } else if (closedQuote) {
        throw const FormatException('Characters after CSV quote');
      } else if (char == '"') {
        if (cell.isNotEmpty) {
          throw const FormatException('Unexpected CSV quote');
        }
        quoted = true;
      } else {
        cell.write(char);
      }
    }
    if (quoted) throw const FormatException('Unclosed CSV quote');
    if (cell.isNotEmpty || row.isNotEmpty || closedQuote) endRow();
    return rows;
  }
}
