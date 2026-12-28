import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

import 'mailbox_v2_cubit.dart';
import 'pending_trip_rating.dart';

class TripRatingPanel extends StatefulWidget {
  const TripRatingPanel({
    super.key,
    required this.repository,
    required this.clock,
    required this.pending,
    required this.store,
    required this.onChanged,
  });
  final TrufiBolMailboxRepository repository;
  final TrufiBolClock clock;
  final PendingTripRating pending;
  final PendingTripRatingStore store;
  final ValueChanged<PendingTripRating?> onChanged;

  @override
  State<TripRatingPanel> createState() => _TripRatingPanelState();
}

class _TripRatingPanelState extends State<TripRatingPanel> {
  late final MailboxV2Cubit _cubit;
  late PendingTripRating _pending;
  final _comment = TextEditingController();
  final _aspects = <String, int>{};
  int _stars = 0;
  bool _saving = false;
  bool _storageError = false;

  @override
  void initState() {
    super.initState();
    _pending = widget.pending;
    _cubit = MailboxV2Cubit(
      repository: widget.repository,
      clock: widget.clock,
      sampleLocation: (_) async => null,
    );
    if (!_pending.uncertain) _cubit.load();
  }

  Future<void> _dismissRating() async {
    setState(() {
      _saving = true;
      _storageError = false;
    });
    try {
      await widget.store.clear();
      widget.onChanged(null);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _storageError = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _submit() async {
    if (_saving ||
        _stars == 0 ||
        _pending.uncertain ||
        _cubit.state.error?.statusCode == 409) {
      return;
    }
    setState(() {
      _saving = true;
      _storageError = false;
    });
    try {
      final uncertain = _pending.withUncertain(true);
      await widget.store.write(uncertain);
      _pending = uncertain;
      widget.onChanged(_pending);
      await _cubit.submit(
        MailboxReport(
          kind: 'calificacion',
          rating: MailboxRating(stars: _stars, aspects: _aspects),
          text: _comment.text,
          osm: _pending.osm,
          plate: _pending.plate,
        ),
      );
      if (_cubit.isClosed) return;
      if (_cubit.state.receipt != null) {
        await widget.store.clear();
        widget.onChanged(null);
      } else if (!_cubit.state.uncertain) {
        final retryable = _pending.withUncertain(false);
        await widget.store.write(retryable);
        _pending = retryable;
        widget.onChanged(_pending);
      }
    } catch (_) {
      if (mounted) setState(() => _storageError = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _comment.dispose();
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<MailboxV2Cubit, MailboxV2State>(
    bloc: _cubit,
    builder: (context, state) => PopScope(
      canPop: !_saving && !state.busy,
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
                  title: const Text('Calificar viaje'),
                  trailing: IconButton(
                    tooltip: state.error?.statusCode == 409
                        ? 'Cerrar pendiente'
                        : 'Calificar después',
                    onPressed: _saving || state.busy
                        ? null
                        : state.error?.statusCode == 409
                        ? _dismissRating
                        : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    children: [
                      if (_pending.line != null) Text('Línea ${_pending.line}'),
                      Text(
                        'Matrícula ${_pending.plate}',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (_storageError)
                        const Text(
                          'No se pudo guardar el estado. Inténtelo de nuevo.',
                        ),
                      if (state.receipt case final receipt?) ...[
                        Text(
                          'Calificación recibida · ${receipt.ticket}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          receipt.delivered
                              ? 'Entregado a la organización'
                              : 'Pendiente de entrega a la organización',
                        ),
                      ] else if (state.error?.statusCode == 409) ...[
                        const Text('Ya calificó este vehículo hoy'),
                        TextButton(
                          onPressed: _saving ? null : _dismissRating,
                          child: const Text('Cerrar pendiente'),
                        ),
                      ] else if (_pending.uncertain &&
                          !state.busy &&
                          !_saving) ...[
                        const Text(
                          'No se pudo confirmar si la calificación fue recibida. Consulte su ticket si lo tiene.',
                        ),
                        TextButton(
                          onPressed: _dismissRating,
                          child: const Text('Cerrar pendiente'),
                        ),
                      ] else ...[
                        if (state.error != null)
                          Text(
                            state.error!.kind == TrufiBolErrorKind.rateLimited
                                ? 'Intente nuevamente más tarde.'
                                : state.error!.statusCode == 413
                                ? 'La solicitud es demasiado grande. Reduzca el contenido antes de enviarla.'
                                : 'No fue posible completar la operación.',
                          ),
                        if (state.types == null && !state.busy)
                          OutlinedButton(
                            onPressed: _cubit.load,
                            child: const Text('Cargar aspectos'),
                          ),
                        if (state.types != null &&
                            !state.types!.ratingAvailable)
                          const Text(
                            'La calificación no está disponible en este momento.',
                          ),
                        if (state.types?.ratingAvailable == true) ...[
                          const SizedBox(height: 12),
                          Text(
                            '¿Cómo fue su viaje?',
                            style: Theme.of(context).textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          _starsRow(
                            _stars,
                            (value) => setState(() => _stars = value),
                            prominent: true,
                          ),
                          for (final aspect in state.types!.ratingAspects)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Wrap(
                                spacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    aspect.label,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                  ),
                                  _starsRow(
                                    _aspects[aspect.code] ?? 0,
                                    (value) => setState(() {
                                      if (_aspects[aspect.code] == value) {
                                        _aspects.remove(aspect.code);
                                      } else {
                                        _aspects[aspect.code] = value;
                                      }
                                    }),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _comment,
                            maxLength: 2000,
                            minLines: 2,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              labelText: 'Comentario (opcional)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          FilledButton(
                            onPressed: _saving || state.busy || _stars == 0
                                ? null
                                : _submit,
                            child: const Text('Enviar calificación'),
                          ),
                        ],
                        TextButton(
                          onPressed: _saving || state.busy
                              ? null
                              : _dismissRating,
                          child: const Text('Omitir'),
                        ),
                        TextButton(
                          onPressed: _saving || state.busy
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('Calificar después'),
                        ),
                      ],
                    ],
                  ),
                ),
                if (_saving || state.busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _starsRow(
    int selected,
    ValueChanged<int> onSelected, {
    bool prominent = false,
  }) => Wrap(
    alignment: prominent ? WrapAlignment.center : WrapAlignment.start,
    children: [
      for (var value = 1; value <= 5; value++)
        IconButton(
          tooltip: '$value ${value == 1 ? 'estrella' : 'estrellas'}',
          onPressed: _saving ? null : () => onSelected(value),
          iconSize: prominent ? 32 : 24,
          color: value <= selected
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurfaceVariant,
          icon: Icon(value <= selected ? Icons.star : Icons.star_border),
        ),
    ],
  );
}
