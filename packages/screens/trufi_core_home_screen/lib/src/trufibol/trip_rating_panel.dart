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
      sampleLocation: () async => null,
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
    if (_saving || _stars == 0 || _pending.uncertain) return;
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
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .82,
            child: Column(
              children: [
                ListTile(
                  title: const Text('Calificar viaje'),
                  trailing: IconButton(
                    tooltip: 'Calificar después',
                    onPressed: _saving || state.busy
                        ? null
                        : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (_pending.line != null) Text('Línea ${_pending.line}'),
                      Text('Matrícula ${_pending.plate} · OSM ${_pending.osm}'),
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
                                ? 'Límite de consultas. Inténtelo más tarde.'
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
                            'La calificación no está disponible en el catálogo.',
                          ),
                        if (state.types?.ratingAvailable == true) ...[
                          const Text('¿Cómo fue su viaje?'),
                          _starsRow(
                            _stars,
                            (value) => setState(() => _stars = value),
                          ),
                          for (final aspect in state.types!.ratingAspects) ...[
                            Text(aspect.label),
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
                          TextField(
                            controller: _comment,
                            maxLength: 2000,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              labelText: 'Comentario (opcional)',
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

  Widget _starsRow(int selected, ValueChanged<int> onSelected) => Wrap(
    children: [
      for (var value = 1; value <= 5; value++)
        IconButton(
          tooltip: '$value ${value == 1 ? 'estrella' : 'estrellas'}',
          onPressed: _saving ? null : () => onSelected(value),
          icon: Icon(value <= selected ? Icons.star : Icons.star_border),
        ),
    ],
  );
}
