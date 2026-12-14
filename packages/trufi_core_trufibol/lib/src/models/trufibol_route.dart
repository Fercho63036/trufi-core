/// A catalog row. Duplicate OSM IDs carry distinct aliases and are retained.
class TrufiBolRoute {
  const TrufiBolRoute({
    required this.osmRouteId,
    required this.routeName,
    required this.from,
    required this.to,
    required this.line,
    required this.subline,
    required this.operator,
    required this.municipioCode,
  });
  final int osmRouteId;
  final String routeName;
  final String from;
  final String to;
  final String line;
  final String subline;
  final String operator;
  final String municipioCode;
}
