import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trufi_core_trufibol/trufi_core_trufibol.dart';

class MailboxV2State {
  const MailboxV2State({
    this.types,
    this.busy = false,
    this.receipt,
    this.ticket,
    this.error,
    this.uncertain = false,
    this.recording = false,
    this.samples = 0,
  });
  final MailboxTypes? types;
  final bool busy, uncertain, recording;
  final MailboxReceipt? receipt;
  final MailboxTicket? ticket;
  final TrufiBolException? error;
  final int samples;
}

class MailboxV2Cubit extends Cubit<MailboxV2State> {
  MailboxV2Cubit({
    required this.repository,
    required this.clock,
    required this.sampleLocation,
  }) : super(const MailboxV2State());
  final TrufiBolMailboxRepository repository;
  final TrufiBolClock clock;
  final Future<MailboxTracePoint?> Function(DateTime recordingStart)
  sampleLocation;
  final List<MailboxTracePoint> _trace = [];
  Timer? _timer;
  int _traceGeneration = 0;
  bool _sampling = false;
  DateTime? _recordingStart;

  List<MailboxTracePoint> get trace {
    final now = clock();
    _trace.removeWhere(
      (point) => now.difference(point.ts) > const Duration(minutes: 3),
    );
    return List.unmodifiable(_trace);
  }

  Future<void> load() async {
    if (state.busy || isClosed) return;
    emit(const MailboxV2State(busy: true));
    try {
      final result = await repository.getMailboxTypes();
      if (!isClosed) {
        emit(
          MailboxV2State(
            types: result.isStaleAt(clock()) ? null : result.data,
            error: result.refreshError,
          ),
        );
      }
    } on TrufiBolException catch (error) {
      if (!isClosed) emit(MailboxV2State(error: error));
    }
  }

  Future<void> startTrace() async {
    if (isClosed || state.busy || state.recording) return;
    clearTrace();
    final generation = ++_traceGeneration;
    _recordingStart = clock();
    emit(MailboxV2State(types: state.types, recording: true));
    _timer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(_sample(generation)),
    );
    await _sample(generation);
  }

  Future<void> _sample(int generation) async {
    if (isClosed ||
        generation != _traceGeneration ||
        _sampling ||
        !state.recording) {
      return;
    }
    if (clock().difference(_recordingStart!) >= const Duration(minutes: 3)) {
      stopTrace();
      return;
    }
    _sampling = true;
    try {
      final point = await sampleLocation(_recordingStart!);
      if (isClosed || generation != _traceGeneration || !state.recording) {
        return;
      }
      if (point != null) tryAppendTracePoint(point);
      emit(
        MailboxV2State(
          types: state.types,
          recording: true,
          samples: trace.length,
        ),
      );
    } catch (_) {
      // A temporary GPS failure must not end the consented capture window.
      if (!isClosed && generation == _traceGeneration && state.recording) {
        emit(
          MailboxV2State(
            types: state.types,
            recording: true,
            samples: trace.length,
          ),
        );
      }
    } finally {
      _sampling = false;
    }
  }

  /// Adds a renewed fix only while the consented capture session is active.
  bool tryAppendTracePoint(MailboxTracePoint point) {
    final start = _recordingStart;
    if (isClosed || !state.recording || start == null) return false;
    final now = clock();
    if (now.isBefore(start) ||
        now.difference(start) >= const Duration(minutes: 3) ||
        !point.valid ||
        point.ts.isBefore(start) ||
        point.ts.isAfter(now) ||
        now.difference(point.ts) > const Duration(seconds: 30)) {
      return false;
    }
    // The getter removes points that have aged out of the retained trace.
    if (trace.length >= 40 ||
        (_trace.isNotEmpty &&
            point.ts.difference(_trace.last.ts) <
                const Duration(seconds: 15))) {
      return false;
    }
    _trace.add(point);
    return true;
  }

  void stopTrace() {
    _traceGeneration++;
    _timer?.cancel();
    _timer = null;
    if (!isClosed && state.recording) {
      emit(MailboxV2State(types: state.types, samples: trace.length));
    }
  }

  void clearTrace() {
    _trace.clear();
    stopTrace();
    if (!isClosed && state.samples != 0 && !state.busy) {
      emit(MailboxV2State(types: state.types));
    }
  }

  Future<void> submit(MailboxReport report) async {
    if (isClosed ||
        state.busy ||
        state.receipt != null ||
        state.uncertain ||
        state.types == null) {
      return;
    }
    stopTrace();
    final types = state.types;
    emit(MailboxV2State(types: types, busy: true));
    try {
      final receipt = await repository.submitMailbox(report);
      _trace.clear();
      if (!isClosed) emit(MailboxV2State(types: types, receipt: receipt));
    } on TrufiBolException catch (error) {
      final uncertain = const {
        TrufiBolErrorKind.network,
        TrufiBolErrorKind.timeout,
        TrufiBolErrorKind.server,
        TrufiBolErrorKind.invalidResponse,
      }.contains(error.kind);
      if (uncertain) _trace.clear();
      if (!isClosed) {
        emit(
          MailboxV2State(
            types: types,
            error: error,
            uncertain: uncertain,
            samples: trace.length,
          ),
        );
      }
    }
  }

  Future<void> lookup(String ticket) async {
    if (isClosed || state.busy) return;
    stopTrace();
    final previous = state;
    emit(
      MailboxV2State(
        types: previous.types,
        receipt: previous.receipt,
        uncertain: previous.uncertain,
        busy: true,
      ),
    );
    try {
      final result = await repository.getMailboxTicket(ticket.trim());
      if (!isClosed) {
        emit(
          MailboxV2State(
            types: previous.types,
            receipt: previous.receipt,
            uncertain: previous.uncertain,
            ticket: result,
          ),
        );
      }
    } on TrufiBolException catch (error) {
      if (!isClosed) {
        emit(
          MailboxV2State(
            types: previous.types,
            receipt: previous.receipt,
            uncertain: previous.uncertain,
            error: error,
          ),
        );
      }
    }
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _traceGeneration++;
    _trace.clear();
    return super.close();
  }
}
