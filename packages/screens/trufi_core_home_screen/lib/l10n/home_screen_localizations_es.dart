// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'home_screen_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class HomeScreenLocalizationsEs extends HomeScreenLocalizations {
  HomeScreenLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get menuHome => 'Inicio';

  @override
  String get searchOrigin => 'Seleccionar origen';

  @override
  String get searchDestination => 'Seleccionar destino';

  @override
  String get selectLocations => 'Selecciona origen y destino para buscar rutas';

  @override
  String get noRoutesFound =>
      'No encontramos rutas de transporte público para este trayecto. Puede deberse al horario seleccionado o a que no hay cobertura entre estos puntos. Intenta con un horario diferente u otro destino.';

  @override
  String get noRoutesFoundShort => 'No se encontraron rutas para este trayecto';

  @override
  String get errorNoRoutes => 'Error al cargar rutas';

  @override
  String get originDestinationTooClose =>
      'Estás muy cerca de tu destino. Caminar es la mejor opción.';

  @override
  String durationMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String durationHoursMinutes(int hours, int minutes) {
    return '${hours}h ${minutes}min';
  }

  @override
  String distanceMeters(int meters) {
    return '$meters m';
  }

  @override
  String distanceKilometers(String km) {
    return '$km km';
  }

  @override
  String get walk => 'Caminar';

  @override
  String transfers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transbordos',
      one: '1 transbordo',
      zero: 'Sin transbordos',
    );
    return '$_temp0';
  }

  @override
  String departureAt(String time) {
    return 'Salida a las $time';
  }

  @override
  String arrivalAt(String time) {
    return 'Llegada a las $time';
  }

  @override
  String get yourLocation => 'Tu ubicación';

  @override
  String get chooseOnMap => 'Elegir en el mapa';

  @override
  String get confirmLocation => 'Confirmar ubicación';

  @override
  String get selectedLocation => 'Ubicación seleccionada';

  @override
  String get setAsOrigin => 'Establecer como origen';

  @override
  String get setAsDestination => 'Establecer como destino';

  @override
  String get shareRoute => 'Compartir ruta';

  @override
  String shareRouteTitle(String appName) {
    return '$appName - Ruta compartida';
  }

  @override
  String shareRouteOrigin(String location) {
    return 'Origen: $location';
  }

  @override
  String shareRouteDestination(String location) {
    return 'Destino: $location';
  }

  @override
  String shareRouteDate(String date) {
    return 'Fecha: $date';
  }

  @override
  String shareRouteTimes(String departure, String arrival) {
    return 'Salida: $departure → Llegada: $arrival';
  }

  @override
  String shareRouteDuration(String duration) {
    return 'Duración: $duration';
  }

  @override
  String shareRouteItinerary(String summary) {
    return 'Ruta: $summary';
  }

  @override
  String get shareRouteOpenInApp => 'Abrir en la app:';

  @override
  String get tripDetails => 'Detalles del viaje';

  @override
  String get departure => 'Salida';

  @override
  String get arrival => 'Llegada';

  @override
  String get totalDistance => 'Distancia';

  @override
  String get walking => 'Caminando';

  @override
  String get tripSteps => 'Pasos del viaje';

  @override
  String get towards => 'Hacia';

  @override
  String get stops => 'paradas';

  @override
  String get bike => 'Bicicleta';

  @override
  String get train => 'Tren';

  @override
  String get transfersLabel => 'Transbordos';

  @override
  String operatedBy(String agency) {
    return 'Operado por $agency';
  }

  @override
  String get viewFares => 'Ver tarifas';

  @override
  String co2Emissions(String grams) {
    return '${grams}g CO₂';
  }

  @override
  String get locationPermissionTitle => 'Permiso de ubicación';

  @override
  String get locationPermissionDeniedMessage =>
      'El permiso de ubicación fue denegado permanentemente. Por favor habilítalo en la configuración de tu dispositivo para usar esta función.';

  @override
  String get locationDisabledTitle => 'Ubicación desactivada';

  @override
  String get locationDisabledMessage =>
      'Los servicios de ubicación están desactivados en tu dispositivo. Por favor actívalos para usar esta función.';

  @override
  String get buttonCancel => 'Cancelar';

  @override
  String get buttonOpenSettings => 'Abrir configuración';

  @override
  String get buttonApply => 'Aplicar';

  @override
  String get searchForRoute => 'Buscar una ruta';

  @override
  String get searchForRouteHint =>
      'Ingresa origen y destino para encontrar rutas';

  @override
  String get tooltipShare => 'Compartir';

  @override
  String get tooltipClose => 'Cerrar';

  @override
  String get leaveNow => 'Salir ahora';

  @override
  String get departAt => 'Salir a las...';

  @override
  String departAtTime(String time) {
    return 'Salir $time';
  }

  @override
  String get arriveBy => 'Llegar a las...';

  @override
  String arriveByTime(String time) {
    return 'Llegar a las $time';
  }

  @override
  String get today => 'Hoy';

  @override
  String get tomorrow => 'Mañana';

  @override
  String tomorrowWithTime(String time) {
    return 'Mañana $time';
  }

  @override
  String get whenDoYouWantToTravel => '¿Cuándo quieres viajar?';

  @override
  String routesFound(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count rutas encontradas',
      one: '1 ruta encontrada',
    );
    return '$_temp0';
  }

  @override
  String get monthJan => 'Ene';

  @override
  String get monthFeb => 'Feb';

  @override
  String get monthMar => 'Mar';

  @override
  String get monthApr => 'Abr';

  @override
  String get monthMay => 'May';

  @override
  String get monthJun => 'Jun';

  @override
  String get monthJul => 'Jul';

  @override
  String get monthAug => 'Ago';

  @override
  String get monthSep => 'Sep';

  @override
  String get monthOct => 'Oct';

  @override
  String get monthNov => 'Nov';

  @override
  String get monthDec => 'Dic';

  @override
  String get buttonGo => 'Ir';

  @override
  String get buttonDetails => 'Detalles';

  @override
  String get buttonTryAgain => 'Reintentar';

  @override
  String get buttonReset => 'Restablecer';

  @override
  String get routeSettings => 'Configuración de ruta';

  @override
  String get wheelchairAccessible => 'Accesible para silla de ruedas';

  @override
  String get wheelchairAccessibleOn =>
      'Las rutas evitan escaleras y pendientes pronunciadas';

  @override
  String get wheelchairAccessibleOff => 'Incluir todas las rutas';

  @override
  String get walkingSpeed => 'Velocidad al caminar';

  @override
  String get speedSlow => 'Lento';

  @override
  String get speedNormal => 'Normal';

  @override
  String get speedFast => 'Rápido';

  @override
  String get maxWalkDistance => 'Distancia máxima caminando';

  @override
  String get noLimit => 'Sin límite';

  @override
  String get transportModes => 'Modos de transporte';

  @override
  String get modeTransit => 'Transporte público';

  @override
  String get modeBicycle => 'Bicicleta';

  @override
  String get exitNavigation => 'Salir de navegación';

  @override
  String get exitNavigationTitle => '¿Salir de navegación?';

  @override
  String get exitNavigationMessage =>
      '¿Estás seguro de que quieres dejar de navegar esta ruta?';

  @override
  String get buttonExit => 'Salir';

  @override
  String get arrivedMessage => '¡Has llegado!';

  @override
  String get buttonRetry => 'Reintentar';

  @override
  String get buttonSettings => 'Configuración';

  @override
  String get findingRoutes => 'Buscando rutas...';

  @override
  String departsAt(String time) {
    return 'Sale a las $time';
  }

  @override
  String get routingProvider => 'Proveedor de rutas';

  @override
  String get autoFallback => 'Respaldo automático';

  @override
  String get autoFallbackDescription =>
      'Intenta online primero, usa offline si falla';

  @override
  String get engineOnlineName => 'En línea';

  @override
  String get engineOnlineDescription =>
      'OpenTripPlanner 2.8. Rutas en tiempo real con indicaciones detalladas de caminata.';

  @override
  String get engineOfflineName => 'Sin conexión';

  @override
  String get engineOfflineDescription =>
      'Enrutamiento basado en GTFS. Funciona sin internet.';

  @override
  String get limitationRequiresInternet => 'Requiere internet';

  @override
  String get limitationSlower => 'Respuesta más lenta';

  @override
  String get limitationNoWalkingRoute => 'Sin ruta de caminata en mapa';

  @override
  String get estimatedTimesDisclaimer =>
      'Los tiempos son estimados y pueden variar según el tráfico';

  @override
  String get liveVehiclesTitle => 'Buses en tiempo real';

  @override
  String get liveVehiclesSubtitle =>
      'Mostrar la posición en vivo de los buses sobre el mapa';

  @override
  String get liveVehiclesEnable => 'Activar';

  @override
  String get liveVehiclesStateOn => 'Encendido';

  @override
  String get liveVehiclesStateOff => 'Apagado';

  @override
  String get liveVehicleTitle => 'Bus en vivo';

  @override
  String liveVehicleRouteTitle(String route) {
    return 'Ruta $route';
  }

  @override
  String get liveVehicleLiveBadge => 'EN VIVO';

  @override
  String liveVehicleSpeed(int speed) {
    return '$speed km/h';
  }

  @override
  String liveVehicleUpdatedSeconds(int seconds) {
    return 'Actualizado hace $seconds s';
  }

  @override
  String liveVehicleUpdatedMinutes(int minutes) {
    return 'Actualizado hace $minutes min';
  }

  @override
  String get placeOrigin => 'Origen';

  @override
  String get placeDestination => 'Destino';

  @override
  String providerNoOptions(String provider) {
    return 'El proveedor \"$provider\" no tiene opciones configurables.';
  }

  @override
  String get resolvingLocation => 'Obteniendo el nombre del lugar…';

  @override
  String get copiedToClipboard => 'Copiado';

  @override
  String get saveRoute => 'Guardar ruta';

  @override
  String get saveRouteName => 'Nombre de la ruta';

  @override
  String get buttonSave => 'Guardar';

  @override
  String routeSaved(String routeName) {
    return 'Ruta guardada como \"$routeName\"';
  }

  @override
  String routeAlreadySaved(String routeName) {
    return 'Esta ruta ya está guardada como \"$routeName\"';
  }

  @override
  String etaArrivesIn(int minutes) {
    return 'Llega en ~$minutes min';
  }

  @override
  String get etaUnavailable => 'ETA en vivo no disponible';

  @override
  String get etaLoading => 'Consultando ETA en vivo…';

  @override
  String get etaRefresh => 'Actualizar';

  @override
  String etaRefreshCooldown(int seconds) {
    return 'Actualización disponible en $seconds s';
  }

  @override
  String etaUpdated(String time) {
    return 'Actualizado $time';
  }

  @override
  String get errorNoConnection =>
      'Sin conexión a internet. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get errorPlanFailed => 'No pudimos buscar rutas. Inténtalo de nuevo.';

  @override
  String get etaNoneNearby => 'Sin buses cerca ahora';

  @override
  String get liveDataTooltip => 'En vivo';

  @override
  String liveVehicleHeadsign(String headsign) {
    return 'Hacia $headsign';
  }

  @override
  String outsideServiceArea(String name) {
    return 'Estás fuera de $name';
  }

  @override
  String showServiceArea(String name) {
    return 'Ver $name';
  }

  @override
  String get outsideServiceAreaUnnamed => 'Estás fuera del área de servicio';

  @override
  String get showServiceAreaUnnamed => 'Ver el área de servicio';

  @override
  String get trufiBolArrivals => 'Próximas llegadas';

  @override
  String get trufiBolNotices => 'Avisos de la Alcaldía';

  @override
  String get trufiBolClose => 'Cerrar';

  @override
  String get trufiBolRefresh => 'Actualizar';

  @override
  String trufiBolPlate(String plate) {
    return 'Placa: $plate';
  }

  @override
  String get trufiBolLocationUnavailable =>
      'Ubicación temporalmente no disponible';

  @override
  String get trufiBolUnavailable => 'Llegada temporalmente no disponible';

  @override
  String get trufiBolLoading => 'Actualizando llegadas';

  @override
  String trufiBolUpdated(String date) {
    return 'Última consulta: $date';
  }

  @override
  String get trufiBolStale => 'Última estimación disponible';

  @override
  String get trufiBolUnauthorized => 'No pudimos acceder a las llegadas.';

  @override
  String get trufiBolRateLimited => 'Actualización pendiente.';

  @override
  String get trufiBolNotFound => 'Sin información nueva.';

  @override
  String get trufiBolError => 'No pudimos actualizar las llegadas.';

  @override
  String trufiBolRetryAfter(String date) {
    return 'Próximo intento no antes de $date (Bolivia).';
  }

  @override
  String get trufiBolEmpty => 'No hay vehículos cercanos.';

  @override
  String get trufiBolOutbound => 'Ida';

  @override
  String get trufiBolReturn => 'Vuelta';

  @override
  String trufiBolVariant(String osm) {
    return 'Variante OSM $osm';
  }

  @override
  String trufiBolWalk(int meters, int minutes) {
    return '≈ $meters m · $minutes min a pie';
  }

  @override
  String get trufiBolNoStop => 'Sin punto de abordaje confirmado.';

  @override
  String get trufiBolArriving => 'Llegando (estimado)';

  @override
  String trufiBolEta(int minutes) {
    return 'Llegada estimada en $minutes min';
  }

  @override
  String get trufiBolReachable =>
      'La consulta estima que podrías alcanzar el punto caminando; no está garantizado.';

  @override
  String get trufiBolUnreachable =>
      'La consulta estima que no alcanzarías el punto antes de este vehículo.';

  @override
  String get trufiBolReachUnknown =>
      'No hay estimación de si puedes alcanzar este vehículo.';

  @override
  String get trufiBolSimulated => 'Vehículo simulado de prueba (SIM).';

  @override
  String get trufiBolUseReference =>
      'Esperar usando esta ubicación como referencia';

  @override
  String get trufiBolSelect => 'Esperar este vehículo';

  @override
  String get trufiBolReference => 'Tu referencia · abordaje sin confirmar';

  @override
  String get trufiBolBoarding => 'Punto de abordaje en el mapa';

  @override
  String get trufiBolExactReference =>
      'Actualización en el punto fijo elegido, sin radio (tolerancia de calle ±15 m). Cambiar de punto requiere una nueva selección.';

  @override
  String get trufiBolMissing => 'Sin información nueva.';

  @override
  String get trufiBolEstimate =>
      'La ETA es una estimación. No hay posiciones GPS disponibles del vehículo; tampoco se actualiza aquí la posibilidad de alcanzarlo caminando.';

  @override
  String get trufiBolChange => 'Cambiar vehículo o punto';

  @override
  String get trufiBolNoNotices =>
      'No hay avisos informados para estos filtros.';

  @override
  String get trufiBolNoticeBlock => 'Bloqueo';

  @override
  String get trufiBolNoticeDetour => 'Desvío';

  @override
  String get trufiBolNoticeMarket => 'Feria';

  @override
  String get trufiBolNoticeWorks => 'Obra';

  @override
  String get trufiBolNoticeEvent => 'Evento';

  @override
  String get trufiBolNoticeMessage => 'Mensaje';

  @override
  String get trufiBolNoticeOther => 'Otro';

  @override
  String get trufiBolExpired => 'Vigencia finalizada';

  @override
  String get trufiBolUpcoming => 'Próximo';

  @override
  String get trufiBolActive => 'Activo';

  @override
  String trufiBolValidFrom(String date) {
    return 'Desde $date (Bolivia)';
  }

  @override
  String trufiBolValidTo(String date) {
    return 'Hasta $date (Bolivia)';
  }

  @override
  String get trufiBolOpenEnded => 'Sin fecha de fin conocida';

  @override
  String get trufiBolLocating => 'Obteniendo ubicación del pasajero…';

  @override
  String get trufiBolPermissionDenied => 'Permiso de ubicación denegado.';

  @override
  String get trufiBolPermissionPermanent =>
      'Permiso de ubicación bloqueado. Puedes habilitarlo en ajustes de la aplicación.';

  @override
  String get trufiBolLocationDisabled =>
      'La ubicación del dispositivo está deshabilitada.';

  @override
  String get trufiBolLocationError =>
      'No pudimos obtener tu ubicación. Inténtalo de nuevo.';

  @override
  String get trufiBolLocationAction => 'Habilitar ubicación o reintentar';

  @override
  String get trufiBolSearchHere => 'Consultar desde mi ubicación actual';

  @override
  String get trufiBolWaiting => 'Esperando tu trufi';

  @override
  String get trufiBolStopWaiting => 'Dejar de esperar';

  @override
  String get trufiBolYouAreHere => 'Estás aquí';

  @override
  String get trufiBolRecenter => 'Volver al punto de espera';

  @override
  String get trufiBolNoticesReferencePoint => 'Avisos del punto de referencia';

  @override
  String get trufiBolNoticesError => 'No pudimos actualizar los avisos.';

  @override
  String get trufiBolNoticesLoading => 'Actualizando avisos';

  @override
  String get trufiBolNoticesStale => 'Última información disponible';

  @override
  String trufiBolAlternative(int number) {
    return 'Recorrido $number';
  }

  @override
  String get trufiBolVehicleWait => 'Espera del vehículo';

  @override
  String get trufiBolViewArrivals => 'Ver próximas llegadas';
}
