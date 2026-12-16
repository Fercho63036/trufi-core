import 'dart:async';

import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

final fixtureTime = DateTime.utc(2026, 12, 14, 14, 55);

TrufiBolVehiclePosition gps(DateTime timestamp, {double lat = -17.37}) =>
    TrufiBolVehiclePosition(
      plate: '9120SIM',
      osmRouteId: 10692381,
      directionId: 1,
      lat: lat,
      lon: -66.15,
      timestamp: timestamp,
      ageSeconds: 0,
    );

DataSnapshot<TrufiBolGpsSnapshot> gpsSnapshot(
  DateTime now,
  List<TrufiBolVehiclePosition> vehicles,
) => snapshot(
  TrufiBolGpsSnapshot(generated: now, vehicles: vehicles),
  at: now,
);

DepartureResponse departure({List<DepartureLine>? lines}) => DepartureResponse(
  ok: true,
  time: fixtureTime,
  origin: DepartureOrigin(lat: -17.39207, lon: -66.15559, radiusM: 300),
  lines: lines ?? [departureLine()],
);

DepartureLine departureLine({
  int osm = 10692381,
  String line = '010',
  String direction = 'return',
  List<VehicleArrival>? next,
  bool stop = true,
}) => DepartureLine(
  osm: osm,
  lineId: 42,
  line: line,
  lineType: 'MiniBus',
  dest: 'Alto Valle Hermoso',
  direction: direction,
  stop: stop
      ? BoardingPoint(
          lat: -17.391,
          lon: -66.154,
          distanceM: 150,
          bearing: null,
          walkMin: 2,
        )
      : null,
  etaMin: 0,
  time: '10:55',
  next: next ?? [arrival()],
);

VehicleArrival arrival({
  String plate = '9120SIM',
  int eta = 0,
  bool? reachable,
}) => VehicleArrival(
  etaMin: eta,
  plate: plate,
  time: '10:55',
  reachable: reachable,
);

TransportNotice notice({
  int id = 1,
  bool point = true,
  bool future = false,
  bool end = false,
  DateTime? validTo,
  String kind = 'obra',
  bool? active,
}) => TransportNotice(
  id: id,
  kind: kind,
  title: 'Obra en la avenida',
  place: 'Lugar original',
  text: 'Texto original de la autoridad',
  authority: 'Autoridad municipal',
  municipio: 'Cochabamba',
  department: 'Cochabamba',
  lat: point ? -17.39 : null,
  lon: point ? -66.15 : null,
  validFrom: future
      ? fixtureTime.add(const Duration(days: 1))
      : fixtureTime.subtract(const Duration(days: 1)),
  validTo: validTo ?? (end ? fixtureTime.add(const Duration(days: 2)) : null),
  active: active ?? !future,
  municipioId: 1,
  departmentId: 3,
);

DataSnapshot<T> snapshot<T>(
  T data, {
  DateTime? at,
  Duration ttl = const Duration(seconds: 15),
  TrufiBolException? error,
  bool cache = false,
}) => DataSnapshot(
  data: data,
  fetchedAt: at ?? fixtureTime,
  expiresAt: (at ?? fixtureTime).add(ttl),
  refreshError: error,
  fromCache: cache,
);

class DepartureCall {
  DepartureCall(this.lat, this.lon, this.radius, this.osm, this.refresh);
  final double lat;
  final double lon;
  final int? radius;
  final int? osm;
  final bool refresh;
}

class FakeTrufiBolRepository implements TrufiBolRepository {
  final calls = <DepartureCall>[];
  final noticeCalls = <Map<String, Object?>>[];
  int routesCalls = 0;
  int gpsCalls = 0;
  Future<DataSnapshot<TrufiBolGpsSnapshot>> Function(int osm)? onGps;
  Future<DataSnapshot<TrufiBolRouteGeometries>> Function(int osm)? onGeometry;
  bool disposed = false;
  int active = 0;
  int maxActive = 0;
  DateTime Function() now = () => fixtureTime;
  Future<DataSnapshot<DepartureResponse>> Function(DepartureCall call)?
  onDeparture;
  Future<DataSnapshot<NoticesResponse>> Function()? onNotices;

  @override
  Future<DataSnapshot<DepartureResponse>> getDepartures({
    required double lat,
    required double lon,
    int? radius,
    int? osm,
    int? lineId,
    bool refresh = false,
  }) async {
    final call = DepartureCall(lat, lon, radius, osm, refresh);
    calls.add(call);
    active++;
    if (active > maxActive) maxActive = active;
    try {
      return await (onDeparture?.call(call) ??
          Future.value(snapshot(departure(), at: now())));
    } finally {
      active--;
    }
  }

  @override
  Future<DataSnapshot<NoticesResponse>> getNotices({
    int? municipio,
    int? department,
    double? lat,
    double? lon,
    double? radiusKm,
    bool refresh = false,
  }) async {
    noticeCalls.add({
      'municipio': municipio,
      'department': department,
      'lat': lat,
      'lon': lon,
      'radiusKm': radiusKm,
      'refresh': refresh,
    });
    return onNotices?.call() ??
        snapshot(
          NoticesResponse(
            ok: true,
            time: now(),
            notices: [notice(), notice(id: 2, point: false, future: true)],
          ),
          at: now(),
          ttl: const Duration(seconds: 60),
        );
  }

  @override
  Future<DataSnapshot<List<TrufiBolRoute>>> getRoutes({
    bool refresh = false,
  }) async {
    routesCalls++;
    return snapshot(<TrufiBolRoute>[]);
  }

  @override
  Future<DataSnapshot<TrufiBolGpsSnapshot>> getVehiclePositions({
    required int osm,
    bool refresh = false,
  }) {
    gpsCalls++;
    return onGps?.call(osm) ??
        Future.value(
          snapshot(
            TrufiBolGpsSnapshot(generated: now(), vehicles: []),
            at: now(),
          ),
        );
  }

  @override
  Future<DataSnapshot<TrufiBolRouteGeometries>> getRouteGeometries({
    required int osm,
    bool refresh = false,
  }) =>
      onGeometry?.call(osm) ??
      Future.value(
        snapshot(
          TrufiBolRouteGeometries(
            attribution: '© OpenStreetMap contributors',
            routes: [],
          ),
          at: now(),
        ),
      );

  @override
  void dispose() {
    disposed = true;
  }

  @override
  void resetAuthorization() {}
}

HomeScreenTrufiBolConfig configFor(
  FakeTrufiBolRepository repo, {
  DateTime Function()? clock,
  bool departures = true,
  TrufiBolNoticesConfig? notices,
}) => HomeScreenTrufiBolConfig(
  repository: repo,
  clock: clock ?? () => fixtureTime,
  departuresEnabled: departures,
  notices: notices,
);

TrufiBolVehicleSelection selection({bool stop = true}) {
  final data = departure(lines: [departureLine(stop: stop)]);
  return TrufiBolVehicleSelection(
    line: data.lines.single,
    vehicle: data.lines.single.next.single,
    source: snapshot(data),
    useOriginReference: !stop,
  );
}
