import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;

typedef SavedPlan = ({routing.Plan? plan, routing.Itinerary? selection});

/// Keeps the two v2 keys compatible with existing installs. A pending write
/// contains the entire intended pair so a restart can replay it even if only
/// one key was updated. A null plan records a clear before any deletion.
class PlanPersistence {
  PlanPersistence(this._storage);

  final StorageService _storage;
  static const _plan = 'trufi_home_plan_v2';
  static const _selection = 'trufi_home_selected_itinerary_v2';
  static const _oldPlan = 'trufi_home_plan';
  static const _oldSelection = 'trufi_home_selected_itinerary';
  static const _pending = 'trufi_home_plan_pending';

  Future<SavedPlan> read() async {
    final pending = await _storage.read(_pending);
    if (pending != null) {
      final _Change change;
      final SavedPlan saved;
      try {
        change = _Change.decode(pending);
        saved = change.asPlan();
      } catch (_) {
        // A damaged journal might have been a clear. Keep it for recovery
        // and never import legacy keys while its intent is unknown.
        debugPrint('HomeScreenRepositoryImpl: invalid pending plan update');
        return _readCurrent(_decodePlan(await _storage.read(_plan)));
      }
      await _tryFinish(change);
      return saved;
    }

    final current = await _storage.read(_plan);
    final plan = _decodePlan(current);
    if (plan != null) return _readCurrent(plan);

    final previous = _decodePlan(await _storage.read(_oldPlan));
    if (previous == null) return (plan: null, selection: null);
    final normalized = _normalizeLegacy(previous);
    final String? oldSelection;
    final String? currentSelection;
    try {
      oldSelection = await _storage.read(_oldSelection);
      currentSelection = await _storage.read(_selection);
    } catch (_) {
      debugPrint(
        'HomeScreenRepositoryImpl: unable to read selection for migration',
      );
      return (plan: normalized, selection: null);
    }
    final saved = (
      plan: normalized,
      selection: _decodeSelection(oldSelection)?.normalizeLegacyColors(),
    );

    // A damaged or partial pair can still contain recoverable information.
    // Show the usable plan but leave the original bytes intact.
    if (current != null ||
        currentSelection != null ||
        (oldSelection != null && saved.selection == null)) {
      return saved;
    }

    final change = _Change.fromPlan(saved.plan, saved.selection);
    try {
      await _commit(change);
    } catch (_) {
      debugPrint('HomeScreenRepositoryImpl: plan migration will be retried');
    }
    return saved;
  }

  Future<SavedPlan> _readCurrent(routing.Plan? plan) async {
    if (plan == null) return (plan: null, selection: null);
    try {
      return (
        plan: plan,
        selection: _decodeSelection(await _storage.read(_selection)),
      );
    } catch (_) {
      debugPrint('HomeScreenRepositoryImpl: unable to read saved selection');
      return (plan: plan, selection: null);
    }
  }

  Future<void> save(
    routing.Plan? plan,
    routing.Itinerary? selection, {
    bool reset = false,
  }) => _commit(_Change.fromPlan(plan, selection, reset: reset));

  Future<void> saveSelection(routing.Itinerary? selection) async {
    final pending = await _storage.read(_pending);
    if (pending != null) {
      final change = _Change.decode(pending);
      change.asPlan();
      await _finish(change);
    }
    if (selection == null) {
      await _storage.delete(_oldSelection);
      await _storage.delete(_selection);
      return;
    }
    // A direct selection change can also precede the first restored read.
    if (await _storage.read(_plan) == null) {
      final previous = _decodePlan(await _storage.read(_oldPlan));
      if (previous == null) return;
      await save(_normalizeLegacy(previous), selection.normalizeLegacyColors());
      return;
    }
    await _storage.write(_selection, jsonEncode(selection.toJson()));
  }

  Future<void> _commit(_Change change) async {
    await _storage.write(_pending, change.encode());
    await _finish(change);
  }

  Future<void> _tryFinish(_Change change) async {
    try {
      await _finish(change);
    } catch (_) {
      debugPrint(
        'HomeScreenRepositoryImpl: pending plan update will be retried',
      );
    }
  }

  Future<void> _finish(_Change change) async {
    await _put(_plan, change.plan);
    await _put(_selection, change.selection);
    if (await _storage.read(_plan) != change.plan ||
        await _storage.read(_selection) != change.selection) {
      throw StateError('Plan update could not be verified');
    }
    if (change.reset) {
      await _storage.delete('trufi_home_from_place');
      await _storage.delete('trufi_home_to_place');
    }
    // Normal searches should not write to preferences for absent legacy keys.
    for (final key in [_oldSelection, _oldPlan]) {
      if (await _storage.containsKey(key)) {
        await _storage.delete(key);
        if (await _storage.containsKey(key)) {
          throw StateError('Legacy plan cleanup could not be verified');
        }
      }
    }
    await _storage.delete(_pending);
  }

  Future<void> _put(String key, String? value) =>
      value == null ? _storage.delete(key) : _storage.write(key, value);
}

class _Change {
  const _Change(this.plan, this.selection, this.reset);

  factory _Change.fromPlan(
    routing.Plan? plan,
    routing.Itinerary? selection, {
    bool reset = false,
  }) => _Change(
    plan == null ? null : jsonEncode(plan.toJson()),
    plan == null || selection == null ? null : jsonEncode(selection.toJson()),
    reset,
  );

  factory _Change.decode(String data) {
    final json = jsonDecode(data) as Map<String, dynamic>;
    if (!json.containsKey('plan') || !json.containsKey('selection')) {
      throw const FormatException('Incomplete plan update');
    }
    return _Change(
      json['plan'] as String?,
      json['selection'] as String?,
      json['reset'] as bool,
    );
  }

  final String? plan;
  final String? selection;
  final bool reset;

  String encode() =>
      jsonEncode({'plan': plan, 'selection': selection, 'reset': reset});

  SavedPlan asPlan() {
    final saved = (
      plan: _decodePlan(plan),
      selection: _decodeSelection(selection),
    );
    if ((plan != null && saved.plan == null) ||
        (selection != null &&
            (saved.selection == null || saved.plan == null)) ||
        (reset && plan != null)) {
      throw const FormatException('Invalid pending plan update');
    }
    return saved;
  }
}

routing.Plan _normalizeLegacy(routing.Plan plan) => plan.copyWith(
  itineraries: plan.itineraries!
      .map((row) => row.normalizeLegacyColors())
      .toList(),
);

routing.Plan? _decodePlan(String? data) {
  if (data == null) return null;
  try {
    final plan = routing.Plan.fromJson(
      jsonDecode(data) as Map<String, dynamic>,
    );
    if (!plan.hasItineraries ||
        plan.itineraries!.any((row) => row.legs.isEmpty)) {
      return null;
    }
    return plan;
  } catch (_) {
    return null;
  }
}

routing.Itinerary? _decodeSelection(String? data) {
  if (data == null) return null;
  try {
    final row = routing.Itinerary.fromJson(
      jsonDecode(data) as Map<String, dynamic>,
    );
    return row.legs.isEmpty ? null : row;
  } catch (_) {
    return null;
  }
}
