import 'dart:typed_data';

import 'package:trufi_core_planner/trufi_core_planner.dart';

import 'planner_index_store.dart';

/// Where the last local preload got its planner index from (#993).
enum PlannerIndexSource {
  /// Parsed the GTFS and built every index (first start, changed feed,
  /// unreadable or stale snapshot, or persistence disabled).
  built,

  /// Restored the snapshot written by an earlier start.
  cache,
}

/// Diagnostics of the last local preload — what the one-line log prints
/// and what tests assert on.
class PlannerIndexLoadInfo {
  final PlannerIndexSource source;

  /// Content fingerprint of the GTFS asset (the cache key).
  final String fingerprint;

  /// Wall-clock milliseconds inside the loading isolate.
  final int totalMs;

  /// [PlannerIndexBundle.build] split; null when loaded from the cache.
  final PlannerBuildTimings? buildTimings;

  /// Reading the snapshot file; 0 when there was none to read.
  final int readMs;

  /// Decoding the snapshot; 0 when none was decoded.
  final int decodeMs;

  /// Encoding the fresh build for the cache; 0 when nothing was encoded.
  final int encodeMs;

  /// Size of the snapshot read or written, bytes; 0 when neither happened.
  final int snapshotBytes;

  /// Why an existing snapshot was not used (stale fingerprint, other
  /// version, corrupt…); null when there was none or it was used.
  final String? rejectedBecause;

  const PlannerIndexLoadInfo({
    required this.source,
    required this.fingerprint,
    required this.totalMs,
    this.buildTimings,
    this.readMs = 0,
    this.decodeMs = 0,
    this.encodeMs = 0,
    this.snapshotBytes = 0,
    this.rejectedBecause,
  });

  String get _mb => (snapshotBytes / 1e6).toStringAsFixed(1);

  @override
  String toString() {
    switch (source) {
      case PlannerIndexSource.cache:
        return 'planner index loaded from cache in ${totalMs}ms '
            '(read ${readMs}ms, decode ${decodeMs}ms; snapshot $_mb MB, '
            'fingerprint $fingerprint)';
      case PlannerIndexSource.built:
        final why = rejectedBecause == null
            ? ''
            : '; cache rejected: $rejectedBecause';
        final cached = snapshotBytes == 0
            ? ''
            : '; snapshot $_mb MB encoded in ${encodeMs}ms';
        return 'planner index built in ${totalMs}ms '
            '($buildTimings$cached$why; fingerprint $fingerprint)';
    }
  }
}

/// Input for [loadOrBuildPlannerIndex] (for isolate communication).
class PlannerGtfsLoadRequest {
  final Uint8List bytes;
  final double transferRadiusMeters;
  final int sameNameRouteLimit;

  /// Snapshot file to read and, after a build, to refresh; null disables
  /// persistence (config opt-out, web, or no cache directory).
  final String? snapshotPath;

  const PlannerGtfsLoadRequest({
    required this.bytes,
    required this.transferRadiusMeters,
    required this.sameNameRouteLimit,
    required this.snapshotPath,
  });
}

/// Result of loading GTFS data with indices (for isolate communication).
class PlannerGtfsLoadResult {
  final PlannerIndexBundle bundle;
  final PlannerIndexLoadInfo info;

  /// Fresh snapshot to write to [PlannerGtfsLoadRequest.snapshotPath]; null when
  /// the index came from the cache or is not persisted.
  final Uint8List? snapshot;

  const PlannerGtfsLoadResult({
    required this.bundle,
    required this.info,
    this.snapshot,
  });
}

/// Worker-isolate body: restore the snapshot when it matches this GTFS
/// and these knobs, otherwise parse + build (and encode the result so the
/// root isolate can persist it). Never throws because of the cache.
PlannerGtfsLoadResult loadOrBuildPlannerIndex(PlannerGtfsLoadRequest request) {
  final sw = Stopwatch()..start();
  final fingerprint = PlannerIndexCodec.fingerprint(request.bytes);
  final path = request.snapshotPath;

  var readMs = 0;
  String? rejectedBecause;
  if (path != null) {
    final readSw = Stopwatch()..start();
    final snapshot = readPlannerIndexSync(path);
    readMs = readSw.elapsedMilliseconds;
    if (snapshot != null) {
      final decodeSw = Stopwatch()..start();
      final bundle = PlannerIndexCodec.decode(
        snapshot,
        fingerprint: fingerprint,
        transferRadiusMeters: request.transferRadiusMeters,
        sameNameRouteLimit: request.sameNameRouteLimit,
        onReject: (reason) => rejectedBecause = reason,
      );
      if (bundle != null) {
        return PlannerGtfsLoadResult(
          bundle: bundle,
          info: PlannerIndexLoadInfo(
            source: PlannerIndexSource.cache,
            fingerprint: fingerprint,
            totalMs: sw.elapsedMilliseconds,
            readMs: readMs,
            decodeMs: decodeSw.elapsedMilliseconds,
            snapshotBytes: snapshot.length,
          ),
        );
      }
    }
  }

  final bundle = PlannerIndexBundle.build(
    request.bytes,
    transferRadiusMeters: request.transferRadiusMeters,
    sameNameRouteLimit: request.sameNameRouteLimit,
  );

  Uint8List? snapshot;
  var encodeMs = 0;
  if (path != null) {
    final encodeSw = Stopwatch()..start();
    try {
      snapshot = PlannerIndexCodec.encode(bundle, fingerprint: fingerprint);
    } on PlannerIndexEncodeException catch (e) {
      // Not representable — keep the in-memory build, skip the cache.
      rejectedBecause = 'not cacheable: ${e.message}';
    }
    encodeMs = encodeSw.elapsedMilliseconds;
  }

  return PlannerGtfsLoadResult(
    bundle: bundle,
    snapshot: snapshot,
    info: PlannerIndexLoadInfo(
      source: PlannerIndexSource.built,
      fingerprint: fingerprint,
      totalMs: sw.elapsedMilliseconds,
      buildTimings: bundle.buildTimings,
      readMs: readMs,
      encodeMs: encodeMs,
      snapshotBytes: snapshot?.length ?? 0,
      rejectedBecause: rejectedBecause,
    ),
  );
}
