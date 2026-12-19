# Trufi Core Home Screen

Home screen with route planning for Trufi apps.

## Features

- Route planning with origin and destination search
- Itinerary display with multiple route options
- Map integration for route visualization
- Local storage for recent searches
- Route sharing with deep link support

## Usage

```dart
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';

// Using TrufiScreen for modular apps
final homeScreen = HomeScreenTrufiScreen(
  config: HomeScreenConfig(
    otpEndpoint: 'https://your-otp-server.com',
    appName: 'My App',           // Optional: shown in shared text
    deepLinkScheme: 'myapp',     // Optional: enables deep links
  ),
);
```

## Route Sharing & Deep Links

The home screen includes a share button that allows users to share routes with others. When `deepLinkScheme` is configured, shared routes include a deep link URL that opens the app directly with the route pre-loaded.

### Shared Content Example

When a user shares a route, the following text is generated:

```
🚌 My App - Ruta compartida

📍 Origen: Plaza Principal
📍 Destino: Aeropuerto

📅 Fecha: 18/12/2024
🕐 Salida: 14:30 → Llegada: 15:15
⏱️ Duración: 45 min

🚍 Ruta: 🚶 5min → 🚌 L1 → 🚶 3min

📲 Abrir en la app:
myapp://route?fromLat=-17.39&fromLng=-66.16&fromName=Plaza%20Principal&toLat=-17.41&toLng=-66.17&toName=Aeropuerto&time=1734530400000&itinerary=0
```

### Deep Link URL Format

```
{scheme}://route?fromLat={lat}&fromLng={lng}&fromName={name}&toLat={lat}&toLng={lng}&toName={name}&time={milliseconds}&itinerary={index}
```

| Parameter | Description |
|-----------|-------------|
| `fromLat` | Origin latitude |
| `fromLng` | Origin longitude |
| `fromName` | Origin name (URL encoded) |
| `toLat` | Destination latitude |
| `toLng` | Destination longitude |
| `toName` | Destination name (URL encoded) |
| `time` | Departure time in milliseconds since epoch |
| `itinerary` | Selected itinerary index (optional) |

### Platform Configuration

To enable deep links, you need to configure both the app and the native platforms.

#### 1. App Configuration

In your `main.dart`, configure the deep link scheme in both `AppConfiguration` and `HomeScreenConfig`:

```dart
runTrufiApp(
  AppConfiguration(
    appName: 'My App',
    deepLinkScheme: 'myapp',  // Enables deep link handling
    // ...
    screens: [
      HomeScreenTrufiScreen(
        config: HomeScreenConfig(
          otpEndpoint: 'https://your-otp-server.com',
          appName: 'My App',
          deepLinkScheme: 'myapp',  // Enables deep link in shared URLs
        ),
      ),
    ],
  ),
);
```

#### 2. Android Configuration

Add an intent filter to your `android/app/src/main/AndroidManifest.xml` inside the `<activity>` tag:

```xml
<activity
    android:name=".MainActivity"
    android:launchMode="singleTop"
    ...>

    <!-- Existing intent filters -->

    <!-- Deep link for route sharing -->
    <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <category android:name="android.intent.category.BROWSABLE" />
        <data android:scheme="myapp" android:host="route" />
    </intent-filter>
</activity>
```

> **Important:** Replace `myapp` with your app's scheme (must match `deepLinkScheme` in your config).

#### 3. iOS Configuration

Add URL schemes to your `ios/Runner/Info.plist`:

```xml
<key>CFBundleURLTypes</key>
<array>
    <!-- Existing URL types -->

    <!-- Deep link for route sharing -->
    <dict>
        <key>CFBundleTypeRole</key>
        <string>Editor</string>
        <key>CFBundleURLName</key>
        <string>myapp</string>
        <key>CFBundleURLSchemes</key>
        <array>
            <string>myapp</string>
        </array>
    </dict>
</array>
```

> **Important:** Replace `myapp` with your app's scheme (must match `deepLinkScheme` in your config).

### Testing Deep Links

You can test deep links using the following methods:

**Android (via ADB):**
```bash
adb shell am start -a android.intent.action.VIEW -d "myapp://route?fromLat=-17.39&fromLng=-66.16&fromName=Test&toLat=-17.41&toLng=-66.17&toName=Dest&time=1734530400000"
```

**iOS (via Simulator):**
```bash
xcrun simctl openurl booted "myapp://route?fromLat=-17.39&fromLng=-66.16&fromName=Test&toLat=-17.41&toLng=-66.17&toName=Dest&time=1734530400000"
```

## Optional: POI Layers Integration

The home screen supports optional integration with POI (Points of Interest) layers. This feature is **completely optional** and only needs to be configured if your app uses the `trufi_core_poi_layers` package.

### How to Add POI Layers

1. **Add dependency** to your app's `pubspec.yaml`:
```yaml
dependencies:
  trufi_core_poi_layers: ^1.0.0
```

2. **Wrap HomeScreen with POILayersCubit**:
```dart
import 'package:trufi_core_poi_layers/trufi_core_poi_layers.dart';

BlocProvider(
  create: (context) => POILayersCubit(
    config: POILayerConfig(assetsBasePath: 'assets/pois'),
    defaultEnabledCategories: {POICategory.tourism, POICategory.food},
  )..initialize(),
  child: HomeScreenTrufiScreen(
    config: HomeScreenConfig(...),
  ),
)
```

3. **Customize the MapTypeButton** (optional):

The home screen provides a method `_buildMapTypeButton()` that you can override to include POI layers settings:

```dart
// In your custom HomeScreen subclass or wrapper
@override
Widget _buildMapTypeButton(MapEngineManager mapEngineManager) {
  return BlocBuilder<POILayersCubit, POILayersState>(
    builder: (context, state) {
      return MapTypeButton.fromEngines(
        engines: mapEngineManager.engines,
        currentEngineIndex: mapEngineManager.currentIndex,
        onEngineChanged: (engine) => mapEngineManager.setEngine(engine),
        // Integrated POI layers settings
        additionalSettings: POILayersSettingsSection(
          enabledCategories: state.enabledCategories,
          enabledSubcategories: state.enabledSubcategories,
          availableSubcategories: {
            for (final cat in POICategory.values)
              cat: context.read<POILayersCubit>().getSubcategories(cat),
          },
          onCategoryToggled: (category, enabled) {
            context.read<POILayersCubit>().toggleCategory(category, enabled);
          },
          onSubcategoryToggled: (category, subcategory, enabled) {
            context.read<POILayersCubit>().toggleSubcategory(
              category, subcategory, enabled,
            );
          },
        ),
      );
    },
  );
}
```

This will add POI layers configuration to the map type settings modal, allowing users to toggle POI categories alongside map type selection.

## Optional: Service area

```dart
HomeScreenConfig(
  serviceArea: LatLngBounds(LatLng(-12.35, -77.20), LatLng(-11.80, -76.80)),
  serviceAreaName: 'Lima',
)
```

With a `serviceArea`, "my location" does not move the camera to a fix outside
it: a SnackBar says "You are outside Lima" and its action "See Lima" returns the
camera to the startup view (the map engine's default centre and zoom). Without `serviceAreaName` the texts read "the service
area". Without `serviceArea` nothing changes.

## Optional: Live vehicle ETA

Itinerary cards can show when the next vehicle of the ride's **first bus**
reaches its boarding stop ("Arrives in ~4 min"), fed by any
`VehicleEtaProvider` from `trufi_core_interfaces`. The feature is off unless
you hand the config a provider; then no cubit, badge or refresh button exists.

```dart
HomeScreenConfig(
  // Any VehicleEtaProvider; null (default) hides the feature entirely.
  vehicleEtaProvider: etaProvider,
  // Minimum gap between two manual refreshes (issue #1004: 10–15 s).
  etaRefreshCooldown: const Duration(seconds: 12),
)
```

### What the rider sees

| State | Badge on the card |
|---|---|
| Source answered for the route | `Arrives in ~N min` (N rounded up, never 0); tooltip "Updated HH:MM" |
| Request in flight, first time | spinner + `Checking live ETA…` |
| Request in flight, refresh | the previous estimate, dimmed |
| The route has vehicles in the snapshot but none heads to the stop (#1016) | `No buses nearby right now` |
| The snapshot has no vehicle of the route (no GPS) | nothing, and no live dot on its chip |
| The source failed | `Live ETA unavailable` |
| Walk-only itinerary, or a leg without a route id | nothing |

The split between the two empty cases needs `VehicleEtaSnapshot.routesWithVehicles`
(`RealtimeVehiclesEtaProvider` fills it). A source that leaves it unset gets
`No buses nearby right now` for a route it has no estimate for. The live dot
on a route chip carries the tooltip "Live" and follows the live stream:
only vehicles that reported within the last 5 minutes light it.

A refresh button sits in the results header (sheet and side panel). It
re-asks the telemetry source **without re-planning**; while the cooldown
runs it is disabled and its tooltip counts down ("Refresh available in 7 s").
A new plan always fetches; clearing the plan clears the badges.

**First boarding vehicle only:** on a multi-leg ride the badge is for the
initial bus — the one the rider is waiting for. Connections are not
estimated.

### Providers

`RealtimeVehiclesEtaProvider` ships in `trufi_core_routing` (see its README
for the parameters); any other backend implements `VehicleEtaProvider`:

```dart
// From an OTP 2.x GTFS-RT feed — works today wherever live positions exist.
final otp28 = Otp28RoutingProvider(
  endpoint: 'https://otp.example.com',
  liveVehiclesEnabled: true,
);
final etaProvider = RealtimeVehiclesEtaProvider(
  vehicles: otp28.realtimeVehiclesProvider!,
  snapshotLoader: otp28.realtimeVehiclesProvider!.fetchOnce, // fresh per request
);

// From any other telemetry service: implement the interface.
class CityEtaProvider implements VehicleEtaProvider {
  @override
  Future<VehicleEtaSnapshot> fetchEtas(VehicleEtaRequest request) async {
    // Ask the backend for request.routeIds around request.origin and map
    // its answer to VehicleEta entries; throw VehicleEtaException on failure.
    throw UnimplementedError();
  }
}
```

Route ids are matched feed-agnostically, so OTP vehicles (`1:1132`) answer
for a bundled-GTFS plan (`1132`) and vice versa. Nothing is persisted: the
cubit reloads from the restored plan on start.

## Optional: itinerary detail without stops

Cities with no stops mapped get a feed whose stops are synthetic — way nodes
the GTFS builder places along each shape — and every transit leg of the
itinerary detail would list them as real: a "`N` stops" toggle under the leg
and, when tapped, the names of nodes nobody waits at (trufi-sanaa#18,
#1057). Pass `showStops: false` to keep them out, next to the same switch of
the route detail (#1014):

```dart
HomeScreenTrufiScreen(
  config: HomeScreenConfig(showStops: false),
),
TransportListTrufiScreen(showStops: false),
NearbyLinesTrufiScreen(showStops: false),
```

The leg keeps its badge and line name, the boarding and alighting places on
the timeline, the duration, the operating hours, the agency and the route
drawing on the map; only the count row and the expandable list go. It
applies to the inline detail of the results sheet and of the wide side panel
and to the full-screen `ItineraryDetailScreen`; an app that opens its own
detail through `onItineraryDetails` passes the same `showStops` to
`ItineraryDetailContent` / `ItineraryDetailScreen` itself.

The navigation screen opened from `onStartNavigation` reads the same places
— "`N` stops remaining" under the name of the next node — and takes the
same switch in its `NavigationConfig` (#1059):

```dart
HomeScreenTrufiScreen(
  config: HomeScreenConfig(showStops: false),
  onStartNavigation: (context, itinerary, locationService) {
    NavigationScreen.showFromItinerary(
      context,
      itinerary: itinerary,
      locationService: locationService,
      mapEngineManager: MapEngineManager.read(context),
      config: const NavigationConfig(showStops: false),
    );
  },
),
```

The navigation also draws the live buses of the trip by route and direction
(`liveVehiclesOnTrip`), including the rider's own bus and those ahead, when
given a source; the home
provides its own, `null` while its live layer is off, as a
`RealtimeVehiclesProvider?` above the `context` of `onStartNavigation`:

```dart
NavigationScreen.showFromItinerary(
  context,
  itinerary: itinerary,
  locationService: locationService,
  mapEngineManager: MapEngineManager.read(context),
  liveVehicles: context.read<RealtimeVehiclesProvider?>(),
);
```

The instruction card then names the stop where the current leg ends — the
boarding stop on the walk to the line, the alighting stop while riding, the
destination on the last walk — with the distance left to it, measured from
the rider node by node along the line; the distance to the next node and the
"Next: …" row go as well. A stop counts as reached from
`NavigationConfig.stopArrivalThreshold` (50 m) before it, so from there the
card already names the end of the next leg — the same moment the default
mode moves on to the next stop. Only the text changes: the intermediate
places keep driving the progression (auto-advance, ETA, progress bar, the
ridden part of the line on the map).

## Dependencies

- `trufi_core_interfaces` - Core interfaces and models
- `trufi_core_maps` - Map functionality
- `trufi_core_routing` - Routing service
- `share_plus` - Native share functionality

## Optional TrufiBol arrivals and notices

The feature is disabled by default. `HomeScreenTrufiScreen` and `HomeScreen`
accept an optional `HomeScreenTrufiBolConfig? trufiBol`. Without it, no TrufiBol
controls or requests are added. This presentation lives in this package; the
Dart-only data services remain in `trufi_core_trufibol`.

```dart
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

HomeScreenTrufiScreen buildHome(
  TrufiBolRepository sharedRepository,
  TrufiBolConfig apiConfig,
  TrufiBolItineraryResolver validatedResolver,
) => HomeScreenTrufiScreen(
  config: const HomeScreenConfig(),
  trufiBol: HomeScreenTrufiBolConfig(
    repository: sharedRepository,
    itineraryResolver: validatedResolver,
    pollingInterval: apiConfig.pollingInterval,
    clock: apiConfig.clock,
    // Optional, independent area chosen by the host:
    notices: TrufiBolNoticesConfig(municipio: 1),
  ),
);
```

`HomeScreenTrufiBolConfig` takes `repository` (required), `departuresEnabled`
(default true), `radius` (300 m, valid range 50–1000), `pollingInterval`
(20 seconds, minimum 15), `clock` (DateTime.now), optional `notices` and
`geometryResolver` and `itineraryResolver`. The radius is retained for reusable
legacy components; itinerary queries omit it. A validated itinerary resolver is
required for arrivals; geometry alone is insufficient unless its implementation
also implements `TrufiBolItineraryResolver`.
Omit `notices` to disable its entry and requests. Set `departuresEnabled: false`
with a notices configuration for notices alone, without requesting passenger
location. For V2, use `notices: TrufiBolNoticesConfig.v2()` to show the access
without a fixed area or selected itinerary. V2 queries use a valid current GPS
fix first, then the selected origin if GPS has not yet been used. Without either,
the panel shows location unavailable and does not query; after a used GPS fix is
lost, it also stops querying. This does not request GPS permission automatically.
The existing constructor `TrufiBolNoticesConfig({municipio, department, lat,
lon, radiusKm})` still requires an explicit area for V1 and validates the same
filter ranges as the data layer. Its configured coordinates remain a V2 reference
when no GPS or selected origin is available. No municipality or coordinates are
silently assumed. Configuration is captured when a panel session opens. V1
notices refresh independently every three minutes;
their data cache lasts at least 60 seconds. When coordinates are configured,
omitting `radiusKm` uses the provider's 20 km default (allowed range: 1–100 km).
The API returns active notices and those starting within the next seven days,
including notices without a point. A failed refresh can retain the last data
with an error and its last-update time.

The host creates and shares one repository/client/coordinator scope, supplies
authorization without embedding real keys here, and uses the same clock for
presentation and data. HomeScreen never disposes injected data services. On host
shutdown, dispose the repository, then its client; an injected HTTP client is
also its owner's responsibility. No HTTP client is created by presentation.

Arrivals belong to the selected itinerary's first transit leg. The selected card
and inline detail share one query and show the next plate, estimated vehicle
wait and a “View upcoming arrivals” action. Travel duration, scheduled times,
card selection, detail navigation and Go retain their existing behavior. Walking
itineraries, ambiguous identities and old remote responses render normally
without arrivals. No independent arrivals button remains on HomeScreen.

The persistent `TrufiBottomSheet` uses HomeScreen's existing map and
LocationService. Its arrivals list is restricted to the selected leg; choosing
a plate observes the same itinerary query in the existing waiting view.
HomeScreen remains its sole polling owner; waiting only observes the selected
plate and delegates manual refresh. The confirmed planned
boarding point is fixed, even when `/departure` omits `stop`. No passenger GPS
permission is needed to query it, and no API walk distance is represented as a
distance from the passenger. The passenger marker uses the existing location
service when available. Closing or stopping waiting restores the same selected
card/detail, origin, destination, results, scroll state and planner layers.
Notices retain a separate map button and a notices-only panel; that panel has no
entry into the retired nearby search.

ETA zero is estimated, and no ETA countdown or vehicle marker is synthesized.
An absent plate keeps its own last estimate and last-seen date, with an explicit
unavailable-information message. No catchability is inferred from the trip
origin or passenger GPS. `SIM` plates are visibly identified as test vehicles. The catalog is not needed for arrivals.
There are no GPS-reading endpoints available for vehicles, as confirmed by the
provider; the passenger blue dot and boarding/reference marker are distinct.

One-shot polling schedules the next arrivals read 20 seconds after completion;
notices use three minutes. Pausing preserves that deadline: resume waits the
remaining time or makes one read if overdue. An already pending response for
the same query may complete during a lifecycle pause, without starting hidden
polling; query changes and disposal still invalidate it. Manual refresh, resume and rapid changes still pass
through the original repository/coordinator. Typed `retryAt` delays UI scheduling;
there is no duplicate transport backoff. Every snapshot's `refreshError` is
shown even before expiry, and failures do not renew data timestamps. Staleness
and notice-validity labels update locally without requesting the API or
changing ETA. The 15-second expiry is unchanged: the last estimate remains
labelled during the gap before polling, and the loading indicator is only
shown before any estimate exists. Arrival HH:MM and formatted dates use Bolivia UTC−4.

Polling pauses outside resumed app lifecycle, when another route covers the
panel, and when the selected context is no longer visible. Changing itinerary,
alternative, origin, destination, plan or routing engine invalidates the old query and drops late responses by generation, without
cancelling a shared consumer's transport. Changed trip endpoints cannot query
the previous plan while a replacement search is pending. HomeScreen owns the
persistent panel's lifetime. Closing it disposes waiting; the selected itinerary
query continues on its existing schedule (or resumes after notices).
Removing HomeScreen disposes both presentation sessions. Dedicated `trufibol-route-approach`,
`trufibol-boarding` and `trufibol-notices` layers are removed without clearing
planner, passenger or other map layers. The plan's presentation is restored when
the panel closes; its itinerary state remains intact.

HTTP 401 suspends private reads through the shared repository/coordinator. Revalidate access
in the host, call `repository.resetAuthorization()` only after that validation
(or provide renewed credentials), and reopen the panel. UI never resets
credentials automatically. HTTP 429 and transport backoff retain their existing
shared protections across sessions. Notices without points stay in the list,
authority text is preserved, and validity is displayed without inferring lines
or modifying trips.

All new copy uses `HomeScreenLocalizations` (EN/ES/DE), already included by
`HomeScreenTrufiScreen`; direct widget hosts must install those delegates.
Public exports include `NearbyDeparturesCubit`, `VehicleTrackingCubit`,
`TrufiBolNoticesCubit`, `TrufiBolLoadState<T>`, `TrufiBolVehicleSelection`,
`NearbyDeparturesPanel`, `VehicleArrivalCard`, `VehicleTrackingPanel`, and
`TrufiBolNoticesPanel`. Cubits accept the presentation configuration; tracking
also requires its immutable selection, and exposes the last matching arrival
and observation dates. Their `setActive`, `refresh`, and `close` methods do not
own data-layer disposal. The HomeScreen integration supplies lifecycle and map
wiring; independently composed panels must supply that wiring themselves.

Production uses `trufi_core_trufibol: ^1.0.0` and
`trufi_core_planner: ^1.0.0` (already in this workspace). New test dependencies are
`fake_async: ^1.3.3` and `http: ^1.6.0`, both already resolved in the workspace.
Local host development needs compatible overrides for this package at
`../trufi-core/packages/screens/trufi_core_home_screen` and the data package at
`../trufi-core/packages/trufi_core_trufibol`, plus any other core packages that
host already overrides. No app override or production enablement is created here.

With the compatible Flutter SDK, run `flutter pub get --no-example` from the
workspace root, then `flutter analyze --no-pub` and `flutter test --no-pub` from
this package. Its standalone example has a separate dependency graph; resolving
that example also requires a local override for the unpublished data package.
Tests use fake repositories, a simulated map/location service, controlled time,
and mocked HTTP through the real data repository. They do not validate devices,
live credentials, APKs, production privacy or web CORS.


### Itinerary identity and planner compatibility (phase 4B)

`RoutePattern.candidateTripIds` preserves every trip collapsed into the same
stop-sequence pattern. `RoutingSegment` JSON carries `candidateTripIds` and
`shapeId`; the provider copies these into `Leg`, with `tripId` populated only
for a single candidate. Leg JSON, copying and equality retain the evidence.
Planner index snapshots use format version 3, invalidating version 2 caches.

`TrufiBolItineraryResolver.resolveLeg(Leg)` returns a validated OSM relation
and optional static geometry. `GtfsTrufiBolGeometryResolver` implements both
identity and geometry interfaces. It validates every candidate against loaded
GTFS route/shape/direction evidence and the explicit OSM mapping; missing trips,
conflicting shapes, duplicate mappings and multiple OSM identities fail closed.
A numeric ID, route name, line number or pattern ID is never enough.

Before querying without radius, the planned boarding point must lie within
15 m of the validated geometry (or the leg geometry for a custom validated
resolver). Returned origin must match within 1 m. A displaced returned stop or
multiple matching direction entries is rejected without altering the plan.
These checks are internal and never displayed to passengers.

The current remote planner omits trip candidates and shape identity from
serialized segments. Such responses remain supported and produce no TrufiBol
query. A future server must publish the same additive `candidateTripIds` and
`shapeId` segment fields, with every trip represented by that pattern, and use
a feed whose identity mapping the host has validated. Updating core locally
does not update an already deployed remote server. OTP results remain without
arrivals unless an explicit resolver can validate their identity.

### Optional validated GTFS geometry (phase 4A)

Existing callers remain source-compatible. HomeScreen now requires validated
itinerary identity to enable arrivals; absent configuration leaves planning and
notices available. A custom itinerary resolver may omit static geometry when
the planned leg already provides geometry for the boarding consistency check.
`TrufiBolGeometryResolver.resolve(osm)` returns a static `TrufiBolRouteGeometry?`.
It does not return or infer vehicle positions. The map remains interactive;
selecting/recentering focuses the waiting point, while polling never moves it.

For the inspected trufi-app Cochabamba feed, opt in once at application scope:

```dart
final geometry = GtfsTrufiBolGeometryResolver.cochabamba(
  loadData: () async {
    await localPlanner.dataSource.preload();
    final data = localPlanner.dataSource.data;
    if (data == null) throw StateError('Local GTFS unavailable');
    return data;
  },
);
// Pass geometryResolver: geometry to HomeScreenTrufiBolConfig.
```

`localPlanner` must be the same local `TrufiPlannerProvider` instance that the
app already owns. No second asset load, parser, planner or location service is
created. Keep the resolver alive across panel sessions. Recreate it when the
feed changes; failed/absent results are cached for that resolver's lifetime.

The opt-in adapter validates all 685 trip/route/shape identities against the
inspected feed, then exposes only the 588 OSM identities intersecting the
supplied catalogue evidence. The manifest records the source ZIP SHA-256.
Identity-table validation is not a checksum of shape coordinates: refreshed
coordinates for the same validated identities are allowed. Unknown identities,
missing shapes, conflicting candidate shapes and failed loading draw no route.
A changed identity table requires revalidation and a new manifest; equal
feed_id/feed_version is insufficient. Do not substitute the example ZIP.

Other feeds may use `GtfsTrufiBolGeometryResolver(loadData: ...,
validatedTripsByOsm: ...)` with an explicit, independently validated mapping.
Never generate that mapping from a line name or an unverified numeric trip ID.
Several trips may share an OSM identity only when their selected shape agrees.
The adapter follows `GtfsTrip.shapeId`, including when it differs from trip ID.

### Static approach context (phase 5A.1)

Waiting on an itinerary can show only the validated GTFS prefix before boarding,
using the selected leg's color, width 3 and opacity 0.35 at layer level 999,
below the original itinerary. The original leg and its markers remain intact;
no full-route overlay or geometry after alighting is drawn. The prefix is static
and does not represent a vehicle position or movement.

The entire planned leg must match exactly one ordered GTFS slice. Missing,
ambiguous, reversed or oversized geometry omits this optional context. Parts
near the original leg are removed without bridging gaps. Autonomous waiting
without a planned leg draws no route. Selection changes and closing the panel
clear the approach; ETA expiry does not change its geometry.

Itinerary sessions do not fetch the catalogue or perform nearby GPS queries.
The host must wire the validated resolver in trufi-app to enable itinerary
arrivals and route drawing; that repository remains read-only in phase 4B.

## TrufiBol GPS tracking

GPS is disabled by default for compatibility. To enable it for a host that
already provides `HomeScreenTrufiBolConfig`, pass `gpsTrackingEnabled: true`
with the same shared `TrufiBolRepository` and a validated GTFS identity and
geometry resolver. For example:

```dart
final client = TrufiBolApiClient(config: TrufiBolConfig(
  authorizationProvider: loadConsultaKeyFromHost,
));
final repository = TrufiBolRepositoryImpl(client: client);
final trufiBol = HomeScreenTrufiBolConfig(
  repository: repository,
  geometryResolver: GtfsTrufiBolGeometryResolver.cochabamba(
    loadData: loadExistingGtfsData,
  ),
  gpsTrackingEnabled: true,
);
```

Pass `trufiBol` through the existing HomeScreen configuration. The host owns
`repository` and `client` and disposes both when finished. The existing
`/departure` query continues to supply ETA. The selected vehicle uses OSM,
normalized plate and direction to match GPS. The marker disappears after its
position ages beyond 90 seconds or tracking ends. Validated GTFS geometry
remains the fallback for route context. No GPS key belongs in source code.
