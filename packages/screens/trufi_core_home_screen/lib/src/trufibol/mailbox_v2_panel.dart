import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';
import 'package:url_launcher/url_launcher.dart';

import 'mailbox_v2_cubit.dart';

/// The host owns the repository and location service. Only this dialog owns the draft.
class MailboxV2Panel extends StatefulWidget {
  const MailboxV2Panel({
    super.key,
    required this.repository,
    required this.routes,
    required this.locationService,
    required this.clock,
    this.initialOsm,
    this.initialPlate,
    this.initialLine,
  });
  final TrufiBolMailboxRepository repository;
  final TrufiBolRepository routes;
  final LocationService locationService;
  final TrufiBolClock clock;
  final int? initialOsm;
  final String? initialPlate, initialLine;

  @override
  State<MailboxV2Panel> createState() => _MailboxV2PanelState();
}

class _MailboxV2PanelState extends State<MailboxV2Panel>
    with WidgetsBindingObserver {
  late final MailboxV2Cubit _cubit;
  final _form = GlobalKey<FormState>();
  final _text = TextEditingController(),
      _plate = TextEditingController(),
      _name = TextEditingController(),
      _phone = TextEditingController(),
      _email = TextEditingController(),
      _ticket = TextEditingController();
  bool? _riding;
  bool _reply = false, _lookup = false, _routeLoading = false, _consent = false;
  bool _permissionPending = false;
  bool _locationRequested = false;
  bool _receiptShown = false;
  int _permissionGeneration = 0;
  String? _kind, _type, _line;
  int? _osm;
  DateTime? _incident;
  MailboxTracePoint? _incidentPoint;
  List<TrufiBolRoute> _routes = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _osm = widget.initialOsm;
    _line = widget.initialLine;
    _plate.text = widget.initialPlate ?? '';
    _cubit = MailboxV2Cubit(
      repository: widget.repository,
      clock: widget.clock,
      sampleLocation: _sample,
    );
    _cubit.load();
  }

  Future<MailboxTracePoint?> _sample(DateTime? recordingStart) async {
    final service = widget.locationService;
    if (await service.checkPermission() != LocationPermissionStatus.granted) {
      return null;
    }
    var fix = service.isTracking ? service.currentLocation : null;
    final now = widget.clock();
    if (fix == null ||
        fix.timestamp == null ||
        (recordingStart != null && fix.timestamp!.isBefore(recordingStart)) ||
        fix.timestamp!.isAfter(now) ||
        now.difference(fix.timestamp!) > const Duration(seconds: 30)) {
      fix = await service.getCurrentLocation(
        timeout: const Duration(seconds: 10),
      );
    }
    if (fix?.timestamp == null) return null;
    return MailboxTracePoint(fix!.timestamp!, fix.latitude, fix.longitude);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        !(state == AppLifecycleState.inactive && _permissionPending)) {
      _permissionGeneration++;
      _cubit.clearTrace();
      _incidentPoint = null;
      _locationRequested = false;
      if (mounted) {
        setState(() {
          _consent = false;
          _permissionPending = false;
        });
      }
    }
  }

  Future<void> _startTrace() async {
    if (_permissionPending) return;
    final generation = ++_permissionGeneration;
    setState(() => _permissionPending = true);
    try {
      var permission = await widget.locationService.checkPermission();
      if (!mounted || generation != _permissionGeneration || !_consent) return;
      if (permission == LocationPermissionStatus.denied) {
        permission = await widget.locationService.requestPermission();
      }
      if (!mounted || generation != _permissionGeneration || !_consent) return;
      if (permission == LocationPermissionStatus.granted) {
        await _cubit.startTrace();
      } else {
        setState(() => _consent = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Ubicación no disponible. Puede enviar el reporte sin GPS.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted && generation == _permissionGeneration) {
        setState(() => _consent = false);
      }
    } finally {
      if (mounted && generation == _permissionGeneration) {
        setState(() => _permissionPending = false);
      }
    }
  }

  Future<void> _chooseRoute() async {
    if (_routeLoading) return;
    setState(() => _routeLoading = true);
    try {
      _routes = (await widget.routes.getRoutes()).data;
      if (!mounted) return;
      final selected = await showDialog<TrufiBolRoute>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Seleccione la línea y sentido'),
          children: [
            for (final route in _routes)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, route),
                child: Text(
                  '${route.line} · ${route.routeName} (${route.from} → ${route.to})',
                ),
              ),
          ],
        ),
      );
      if (mounted && selected != null) {
        setState(() {
          if (_osm != selected.osmRouteId) _plate.clear();
          _osm = selected.osmRouteId;
          _line = selected.line;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo cargar las líneas. Puede continuar sin elegir una.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _routeLoading = false);
    }
  }

  Future<void> _captureIncidentPoint() async {
    if (_permissionPending) return;
    final generation = ++_permissionGeneration;
    setState(() => _permissionPending = true);
    try {
      final service = widget.locationService;
      var permission = await service.checkPermission();
      if (!mounted || generation != _permissionGeneration) return;
      if (permission == LocationPermissionStatus.denied) {
        permission = await service.requestPermission();
      }
      if (!mounted || generation != _permissionGeneration) return;
      final point = permission == LocationPermissionStatus.granted
          ? await _sample(null)
          : null;
      if (!mounted || generation != _permissionGeneration) return;
      if (point != null &&
          point.valid &&
          !point.ts.isAfter(widget.clock()) &&
          widget.clock().difference(point.ts) <= const Duration(seconds: 30)) {
        setState(() => _incidentPoint = point);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Ubicación no disponible. Puede continuar sin coordenadas.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted && generation == _permissionGeneration) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ubicación no disponible.')),
        );
      }
    } finally {
      if (mounted && generation == _permissionGeneration) {
        setState(() => _permissionPending = false);
      }
    }
  }

  Future<void> _callEmergency(String number) async {
    try {
      if (await launchUrl(Uri(scheme: 'tel', path: number))) return;
    } catch (_) {
      // The number remains visible on platforms without a dialer.
    }
    if (mounted) {
      await Clipboard.setData(ClipboardData(text: number));
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Número copiado: $number')));
      }
    }
  }

  Future<void> _chooseDate() async {
    final now = widget.clock();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now.subtract(const Duration(days: 7)),
      lastDate: now,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now),
    );
    if (time == null || !mounted) return;
    final incident = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (incident.isAfter(now) ||
        now.difference(incident) > const Duration(days: 7)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Seleccione una fecha dentro de los últimos siete días.',
            ),
          ),
        );
      }
      return;
    }
    setState(() => _incident = incident);
  }

  void _clearPrivateFields() {
    _incidentPoint = null;
    _incident = null;
    _locationRequested = false;
    for (final controller in [_text, _plate, _name, _phone, _email]) {
      controller.clear();
    }
  }

  bool _freshPoint(MailboxTracePoint point, DateTime now) =>
      point.valid &&
      !point.ts.isAfter(now) &&
      now.difference(point.ts) <= const Duration(seconds: 30);

  Future<void> _submitReport() async {
    if (!_form.currentState!.validate()) return;
    final generation = _permissionGeneration;
    final riding = _riding;
    final incident = _incident;
    final requested = _locationRequested;
    final consent = _consent;
    bool sameDraft() =>
        mounted &&
        generation == _permissionGeneration &&
        riding == _riding &&
        incident == _incident &&
        requested == _locationRequested &&
        consent == _consent;

    List<MailboxTracePoint> currentTrace() {
      if (riding != true || !consent) return [];
      final now = widget.clock();
      return _cubit.trace
          .where(
            (point) =>
                point.valid &&
                !point.ts.isAfter(now) &&
                now.difference(point.ts) <= const Duration(minutes: 3),
          )
          .take(40)
          .toList();
    }

    var trace = currentTrace();
    MailboxTracePoint? point = riding == true && consent
        ? (trace.isNotEmpty ? trace.last : null)
        : _incidentPoint;
    if (point != null && !_freshPoint(point, widget.clock())) point = null;

    // Only the live vehicle-identification location may be refreshed here.
    // A captured incident location must be selected again by the user.
    if (riding == true && consent && requested && point == null) {
      MailboxTracePoint? sampled;
      try {
        sampled = await _sample(null);
      } catch (_) {
        // The existing dialog handles a failed or unavailable GPS fix.
      }
      if (!sameDraft()) return;
      if (sampled != null && _freshPoint(sampled, widget.clock())) {
        _cubit.tryAppendTracePoint(sampled);
      }
      trace = currentTrace();
      final latest = trace.isNotEmpty ? trace.last : null;
      point = latest != null && _freshPoint(latest, widget.clock())
          ? latest
          : sampled;
      if (point != null && !_freshPoint(point, widget.clock())) point = null;
    }

    trace = currentTrace();
    if (point != null && !_freshPoint(point, widget.clock())) point = null;

    if (_locationRequested && point == null) {
      if (!mounted || !sameDraft()) return;
      final sendWithoutGps = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Ubicación aún no disponible'),
          content: const Text(
            'Puede esperar una ubicación válida o enviar el reporte sin GPS.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Esperar ubicación'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enviar sin GPS'),
            ),
          ],
        ),
      );
      if (!sameDraft() || sendWithoutGps != true) return;
      trace = [];
      point = null;
    } else {
      if (!sameDraft()) return;
    }
    await _cubit.submit(
      MailboxReport(
        kind: _kind!,
        type: _type,
        text: _text.text,
        osm: _osm,
        plate: _plate.text,
        trace: trace,
        ts: trace.isEmpty ? _incident ?? point?.ts : null,
        lat: point?.lat,
        lon: point?.lon,
        wantsReply: _reply,
        name: _name.text,
        phone: _phone.text,
        email: _email.text,
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cubit.close();
    for (final controller in [_text, _plate, _name, _phone, _email, _ticket]) {
      controller.dispose();
    }
    super.dispose();
  }

  String _error(TrufiBolException error) => switch (error.kind) {
    TrufiBolErrorKind.rateLimited =>
      error.retryAt == null
          ? 'Intente nuevamente más tarde.'
          : 'Vuelva a intentar después de ${TimeOfDay.fromDateTime(error.retryAt!.toLocal()).format(context)}.',
    TrufiBolErrorKind.notFound => 'Ticket no encontrado.',
    TrufiBolErrorKind.unauthorized =>
      'El buzón no está disponible por el momento.',
    TrufiBolErrorKind.invalidRequest => 'Revise los datos ingresados.',
    _ => 'No fue posible completar la operación.',
  };

  Widget _field(
    TextEditingController controller,
    String label, {
    int? maxLength,
    int maxLines = 1,
    TextInputType? keyboardType,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: TextFormField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      maxLength: maxLength,
      maxLines: maxLines,
      keyboardType: keyboardType,
    ),
  );

  @override
  Widget build(
    BuildContext context,
  ) => BlocConsumer<MailboxV2Cubit, MailboxV2State>(
    bloc: _cubit,
    listener: (context, state) {
      if (state.receipt != null || state.uncertain) _clearPrivateFields();
      if (state.receipt != null && !_receiptShown) {
        _receiptShown = true;
        _ticket.text = state.receipt!.ticket;
      }
    },
    builder: (context, state) => PopScope(
      canPop: !state.busy,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .82,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: const Text('Buzón del pasajero'),
                  trailing: IconButton(
                    tooltip: 'Cerrar',
                    onPressed: state.busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Flexible(
                  child: AbsorbPointer(
                    absorbing: state.busy,
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      children: [
                        if (state.error != null)
                          Text(
                            _error(state.error!),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        if (state.uncertain)
                          const Text(
                            'No se pudo confirmar si el reporte fue recibido. Para evitar duplicados, no vuelva a enviarlo desde este formulario.',
                          ),
                        if (state.receipt != null) ..._receipt(state.receipt!),
                        if (state.receipt == null && !state.uncertain)
                          TextButton(
                            onPressed: () {
                              _cubit.clearTrace();
                              setState(() {
                                _lookup = !_lookup;
                                _consent = false;
                              });
                            },
                            child: Text(
                              _lookup ? 'Crear reporte' : 'Consultar un ticket',
                            ),
                          ),
                        if (_lookup ||
                            state.receipt != null ||
                            state.uncertain) ...[
                          _field(_ticket, 'Número de ticket'),
                          FilledButton(
                            onPressed: () => _cubit.lookup(_ticket.text),
                            child: const Text('Consultar estado'),
                          ),
                          if (state.ticket case final ticket?)
                            Text(
                              'Ticket ${ticket.ticket}\nEstado: ${switch (ticket.status) {
                                'nuevo' => 'Nuevo',
                                'en_revision' => 'En revisión',
                                _ => 'Resuelto',
                              }}',
                            ),
                        ] else if (state.types == null) ...[
                          if (!state.busy)
                            OutlinedButton(
                              onPressed: _cubit.load,
                              child: const Text('Cargar categorías'),
                            ),
                        ] else
                          ..._reportForm(state),
                      ],
                    ),
                  ),
                ),
                if (state.busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _receipt(MailboxReceipt receipt) => [
    const Icon(Icons.check_circle_outline, size: 48),
    Text(
      'Reporte recibido · ${receipt.ticket}',
      style: Theme.of(context).textTheme.titleLarge,
    ),
    TextButton.icon(
      onPressed: () => Clipboard.setData(ClipboardData(text: receipt.ticket)),
      icon: const Icon(Icons.copy),
      label: const Text('Copiar ticket'),
    ),
    Text(
      'Identificación: ${switch (receipt.level) {
        'identificado' => 'Vehículo identificado',
        'probable' => 'Vehículos posibles',
        'placa' => 'Matrícula registrada',
        'solo_linea' => 'Solo línea',
        _ => 'Sin identificar',
      }}',
    ),
    if (receipt.plate != null) Text('Matrícula: ${receipt.plate}'),
    if (receipt.line != null) Text('Línea: ${receipt.line}'),
    if (receipt.ramal != null) Text(receipt.ramal!),
    if (receipt.organisation != null) Text(receipt.organisation!),
    if (receipt.candidates.isNotEmpty)
      Text('Posibles matrículas: ${receipt.candidates.join(', ')}'),
    if (receipt.gpsCheck != null)
      Text(switch (receipt.gpsCheck) {
        'confirmado' => 'El recorrido del vehículo confirma el reporte.',
        'no_confirmado' => 'El recorrido del vehículo no confirma el reporte.',
        'sin_datos' =>
          'No hay suficiente información del recorrido para verificar el reporte.',
        _ => 'La verificación del recorrido no está disponible.',
      }),
    Text(
      receipt.delivered
          ? 'Entregado a la organización'
          : 'Pendiente de entrega a la organización',
    ),
  ];

  List<Widget> _reportForm(MailboxV2State state) => [
    Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '¿Está ahora en el trufi?',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final riding in [true, false])
                ChoiceChip(
                  label: Text(riding ? 'Sí' : 'No / antes'),
                  selected: _riding == riding,
                  onSelected: (_) {
                    _permissionGeneration++;
                    _cubit.clearTrace();
                    setState(() {
                      _riding = riding;
                      _incidentPoint = null;
                      _locationRequested = false;
                      _consent = false;
                      _permissionPending = false;
                    });
                  },
                ),
            ],
          ),
          if (_riding != null) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _kind,
              decoration: const InputDecoration(
                labelText: 'Categoría',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              isExpanded: true,
              itemHeight: null,
              items: [
                for (final choice in state.types!.kinds)
                  DropdownMenuItem(
                    value: choice.code,
                    child: Text(choice.label),
                  ),
              ],
              validator: (value) =>
                  value == null ? 'Seleccione una categoría' : null,
              onChanged: (value) => setState(() {
                _kind = value;
                _type = null;
              }),
            ),
            if (_kind == 'emergencia') ...[
              const Text(
                'En peligro inmediato, contacte a los servicios oficiales. El buzón envía un reporte a la organización y no es un servicio de emergencia.',
              ),
              for (final item in [('Policía', '110'), ('Bomberos', '119')])
                OutlinedButton.icon(
                  onPressed: () => _callEmergency(item.$2),
                  icon: const Icon(Icons.phone),
                  label: Text('${item.$1} ${item.$2} · Llamar'),
                ),
            ],
            if (_kind == 'reclamo') ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: const ValueKey('complaint-type'),
                initialValue: _type,
                isExpanded: true,
                itemHeight: null,
                decoration: const InputDecoration(
                  labelText: 'Tipo de reclamo',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final choice in state.types!.complaintTypes)
                    DropdownMenuItem(
                      value: choice.code,
                      child: Text(choice.label),
                    ),
                ],
                validator: (value) =>
                    value == null ? 'Seleccione el tipo' : null,
                onChanged: (value) => setState(() => _type = value),
              ),
            ],
            _field(
              _text,
              switch (_kind) {
                'objeto_perdido' => 'Describa el objeto perdido',
                'via' => 'Describa el problema en la vía',
                'info_incorrecta' => '¿Qué información es incorrecta?',
                _ => 'Describa lo ocurrido (opcional)',
              },
              maxLength: 2000,
              maxLines: 3,
            ),
            const SizedBox(height: 8),
            Text(
              'Datos del vehículo',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            OutlinedButton(
              onPressed: _routeLoading ? null : _chooseRoute,
              child: Text(
                _osm == null
                    ? 'Elegir línea (opcional)'
                    : _line == null || _line!.isEmpty
                    ? 'Línea seleccionada'
                    : 'Línea $_line',
              ),
            ),
            if (_osm != null)
              TextButton(
                onPressed: () => setState(() {
                  _osm = null;
                  _line = null;
                  _plate.clear();
                }),
                child: const Text('Quitar línea'),
              ),
            _field(_plate, 'Matrícula (si la conoce)'),
            if (_riding == false)
              TextButton(
                onPressed: _chooseDate,
                child: Text(
                  _incident == null
                      ? 'Fecha y hora del incidente (opcional)'
                      : '${MaterialLocalizations.of(context).formatMediumDate(_incident!)} · ${TimeOfDay.fromDateTime(_incident!).format(context)}',
                ),
              ),
            if (_riding == false || !_consent) ...[
              OutlinedButton(
                onPressed: _permissionPending
                    ? null
                    : () {
                        _locationRequested = true;
                        _captureIncidentPoint();
                      },
                child: Text(
                  _incidentPoint == null
                      ? 'Usar ubicación actual del incidente (opcional)'
                      : 'Ubicación del incidente incluida',
                ),
              ),
              if (_incidentPoint != null)
                TextButton(
                  onPressed: () => setState(() {
                    _incidentPoint = null;
                    _locationRequested = false;
                  }),
                  child: const Text('Quitar ubicación'),
                ),
            ],
            if (_riding == true) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _consent,
                title: const Text(
                  'Compartir mi ubicación para identificar el vehículo',
                ),
                subtitle: const Text(
                  'Se registra tu ubicación durante un máximo de 3 minutos. TrufiBol la elimina después de 7 días.',
                ),
                onChanged: (value) {
                  setState(() => _consent = value ?? false);
                  if (_consent) {
                    _incidentPoint = null;
                    _locationRequested = true;
                    _startTrace();
                  } else {
                    _permissionGeneration++;
                    _cubit.clearTrace();
                    _locationRequested = false;
                    setState(() => _permissionPending = false);
                  }
                },
              ),
              if (_consent)
                Text(
                  state.recording
                      ? 'Recopilando ubicación…'
                      : state.samples > 0
                      ? 'Ubicación incluida'
                      : 'Ubicación aún no disponible',
                ),
              if (state.recording)
                TextButton(
                  onPressed: _cubit.stopTrace,
                  child: const Text('Finalizar captura'),
                ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Quiero que me contacten'),
              value: _reply,
              onChanged: (value) => setState(() {
                _reply = value;
                if (!value) {
                  _name.clear();
                  _phone.clear();
                  _email.clear();
                }
              }),
            ),
            if (_reply) ...[
              _field(_name, 'Nombre'),
              _field(_phone, 'Teléfono', keyboardType: TextInputType.phone),
              _field(
                _email,
                'Correo electrónico',
                keyboardType: TextInputType.emailAddress,
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _permissionPending ? null : _submitReport,
              child: const Text('Enviar reporte'),
            ),
          ],
        ],
      ),
    ),
  ];
}
