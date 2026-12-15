# TrufiBol data layer

Independent Dart package for TrufiBol arrivals, the public route catalog and
transport notices. It has no production dependency on Flutter, routing, maps or
HomeScreen. This is phase 1, including the independent notices data subphase 1B.

## Configuration and ownership

```dart
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

final client = TrufiBolApiClient(
  config: TrufiBolConfig(
    authorizationProvider: loadConsultaKeyFromHost,
  ),
);
final TrufiBolRepository repository = TrufiBolRepositoryImpl(client: client);

final snapshot = await repository.getDepartures(
  lat: -17.39207,
  lon: -66.15559,
  radius: 300,
);
final response = snapshot.data;
final stale = snapshot.isStaleAt(client.config.clock());
// Inspect snapshot.refreshError when a refresh returned cached data.

// When the host no longer needs this data layer:
repository.dispose();
client.dispose();
```

`loadConsultaKeyFromHost` is an application-supplied function returning a
`String` or `Future<String>`. Production credential provisioning is a host and
provider responsibility. Never embed real keys in source, fixtures or URLs.
`X-Api-Key` is sent only to the private GET endpoints. Redirects are disabled.
The public catalog does not invoke the authorization provider or send its key.

The host owns injected repositories, API clients and HTTP clients. Disposing a
repository clears its caches and prevents new calls; it does not dispose its
injected API client. Disposing the API client aborts pending requests and closes
only an HTTP client it created itself. The host closes an injected HTTP client.
Use one repository/client for the feature's consumers. Separate clients in the
same network context must share a `TrufiBolRequestCoordinator` and clock.

`TrufiBolConfig` accepts a base URI, timeout, clock, cache policy and future
controller polling interval (default 20 seconds). `TrufiBolApiClient` accepts an
`http.Client` and coordinator. No polling, lifecycle observers, automatic retry
loops or widgets are started by this package. Timeout uses Dart timers and is
tested with `fake_async`; all cache and rate decisions use the injected clock.

## Repository API

- `getDepartures({required double lat, required double lon, int? radius,
  int? osm, int? lineId, bool refresh = false})`
- `getRoutes({bool refresh = false})`
- `getNotices({int? municipio, int? department, double? lat, double? lon,
  double? radiusKm, bool refresh = false})`
- `resetAuthorization()` and `dispose()`

Each read returns a `Future<DataSnapshot<T>>` containing typed data, `fetchedAt`,
`expiresAt`, `fromCache`, and an optional safe `refreshError`.
`isStaleAt(now)` is explicit so tests and hosts use the same clock.
A failed refresh never advances the timestamp of the last successful result.
With no previous valid result, a failure throws `TrufiBolException`.

Coordinates must be finite WGS84 values. Departure radius must be 50–1000 m;
invalid values are rejected locally rather than relying on server clamping.
OSM and line IDs must be positive safe integers. `osm` takes precedence over
`lineId`. Without radius the parameter is omitted. There is no plate filter;
future consumers select the requested plate locally in `next`.

Notice coordinates must be supplied together. `radiusKm` requires coordinates
and must be 1–100; omission with coordinates uses the documented default 20.
Municipality, department and position filters are combined as requested.
No client filtering removes notices without coordinates, active notices or
future notices returned by the service. Authority texts remain unmodified.

## Cache and rate behavior

Caches are in memory. Default TTLs: departures 15 s, routes 600 s, notices 60 s.
Policies cannot lower these minimums. Private caches have independent bounds (128
queries per resource by default), partitioned by query and authorization, and cleared on
credential rotation. The catalog retains every CSV row, including repeated OSM
aliases and leading zeros in line names. CSV parsing supports BOM, UTF-8,
CRLF, escaped quotes and multiline fields without modifying the GTFS parser.

Identical concurrent repository reads are coalesced. The shared coordinator
serializes transport requests, including body consumption and cleanup after a
timeout. An abort is requested on timeout. If an injected transport ignores
abort, subsequent requests wait for it to finish, preserving no-overlap.

`refresh: true` requests a refresh but cannot bypass endpoint minimum intervals,
`Retry-After`, quotas or backoff. A blocked refresh returns the previous valid
snapshot with `refreshError`, if available; otherwise it throws. Departure
frequency keys round coordinates to four decimal places (~11 m), retaining
radius and the effective route filter. Responses remain keyed by the exact
query, so a boarding point is never silently replaced by a nearby query's data.

The coordinator enforces a conservative 600 requests/minute across its clients,
and a 1200 requests/minute per-key ceiling. The lower shared ceiling normally
wins. Other processes, devices and users of the same IP/key are outside its
visibility; server HTTP 429 remains authoritative and blocks all endpoints in
that shared coordinator until `Retry-After` (seconds or IMF-fixdate). An absent
or invalid header defaults to 60 s.

Network errors, timeout and server errors apply endpoint-specific exponential
backoff of 15, 30, 60, 120, 240, 300 s. A successful HTTP response resets that
endpoint's backoff. Notice failures do not block arrivals, except for a shared
server rate limit or rejected shared authorization.

HTTP 400/404 do not automatically retry. HTTP 401 latches the rejected key across
private endpoints, including cache reads, until the host provides a different
key or explicitly calls `resetAuthorization()` after revalidation. A reset clears
private cache values and the shared coordinator's rejected-key latches; it does
not erase frequency guards or `Retry-After`. Public catalog access still works.

Transient failures and malformed refreshes preserve previous valid data with
an explicit error. HTTP 400, 401, 404 and disposal do not fall back to cached
success. Errors contain a kind, optional status and retry time, without raw
response bodies, URLs, credentials or positions.

## Meaning of the data and limits of validation

`DepartureOrigin` is the query location and `BoardingPoint` is the point to
board. Neither is a vehicle's GPS position. `VehicleArrival` contains ETA,
plate and local arrival time only. ETA zero does not prove boarding, arrival or
vehicle location. An absent vehicle is not automatically replaced by another.
ISO timestamps are parsed as instants; `HH:MM` remains Bolivia local time
(UTC-4), independent of device timezone. `reachable` may be null or false.

Ismael confirmed on 2026-12-14 that GPS reading data are unavailable. There is
no GPS client, invented endpoint, motion simulation, operator POST, GTFS identity
mapping or route geometry in this package. Future GPS support must use a new,
confirmed contract, separately from these arrival models.

Fixtures contain simulated `SIM` plates and a small excerpt of the supplied
catalog, plus explicitly synthetic edge cases. They are neither live data nor
a complete GTFS feed. Catalog attribution: © OpenStreetMap contributors, ODbL.

Run from this package with the workspace's compatible Flutter SDK:

```sh
flutter test --no-pub
flutter analyze --no-pub
```

All package tests use mocked HTTP. They do not validate production authorization,
CORS, web enablement, devices, GPS, UI or phase 2 lifecycle behavior.

## GPS GeoJSON (opt-in presentation)

The repository now exposes `getVehiclePositions({required int osm, bool refresh = false})`
returning `DataSnapshot<TrufiBolGpsSnapshot>` and
`getRouteGeometries({required int osm, bool refresh = false})` returning
`DataSnapshot<TrufiBolRouteGeometries>`. Both use the injected API client and
Consulta `tt_` key. GPS reads `/v1/vehicles.geojson?osm=...` and route context
reads `/v1/routes.geojson?osm=...`. Vehicle readings have a 10-second minimum
query interval; route geometry uses an in-memory one-hour cache. Coordinate
pairs in GeoJSON are longitude, latitude. `TrufiBolVehiclePosition.ageAt(now)`
and `freshAt(now)` recalculate freshness; positions older than 90 seconds must
not be presented as live. The repository retains the old CSV route catalog.
