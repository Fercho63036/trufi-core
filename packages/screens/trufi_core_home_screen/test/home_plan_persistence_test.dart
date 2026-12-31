import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_utils/trufi_core_utils.dart';

import 'support/home_harness.dart';
import 'support/vehicle_eta_fakes.dart';

const oldPlan = 'trufi_home_plan';
const oldSelection = 'trufi_home_selected_itinerary';
const planKey = 'trufi_home_plan_v2';
const selectionKey = 'trufi_home_selected_itinerary_v2';

class FaultStorage extends SharedPreferencesStorage {
  String? failRead;
  String? failWrite;
  String? failDelete;
  String? dropWrite;
  final blocked = Completer<void>();
  final resume = Completer<void>();
  bool pauseMigration = false;

  @override
  Future<String?> read(String key) async {
    if (key == failRead) throw StateError('read failed');
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    if (key == failWrite) throw StateError('write failed');
    if (key == dropWrite) return;
    if (pauseMigration && key == planKey && !blocked.isCompleted) {
      blocked.complete();
      await resume.future;
    }
    await super.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    if (key == failDelete) throw StateError('delete failed');
    await super.delete(key);
  }
}

// Core 998d4ad7 persisted the assigned palette fill with the feed's text
// color. The rows deliberately share timings and have no route IDs.
routing.Itinerary ride(String line) => itinerary([
  walkLeg(),
  busLeg(line, gtfsId: null, stopId: null).copyWith(
    encodedPoints: '_p~iF~ps|U_ulLnnqC',
    route: routing.Route(
      shortName: line,
      color: line == '001' ? '123456' : '7E57C2',
      textColor: 'FFFFFF',
    ),
  ),
]);

final routes = List.generate(21, (i) => ride('${i + 1}'.padLeft(3, '0')));
final legacy = <String, Object>{
  oldPlan: jsonEncode(routing.Plan(itineraries: routes).toJson()),
  oldSelection: jsonEncode(routes[11].toJson()),
  'trufi_home_from_place': jsonEncode(homeFrom.toJson()),
  'trufi_home_to_place': jsonEncode(homeTo.toJson()),
};

RoutePlannerCubit planner([SharedPreferencesStorage? storage]) {
  final cubit = RoutePlannerCubit(
    repository: HomeScreenRepositoryImpl(storage: storage),
    requestService: ScriptedPlanService(
      plan: routing.Plan(itineraries: [ride('new')]),
    ),
  );
  addTearDown(cubit.close);
  return cubit;
}

Future<RoutePlannerCubit> restore({SharedPreferencesStorage? storage}) async {
  final cubit = planner(storage);
  await cubit.initialize();
  return cubit;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(legacy));

  test(
    'upgrade and restart restore all rows and the exact selected ride',
    () async {
      final prefs = await SharedPreferences.getInstance();
      for (var i = 0; i < 2; i++) {
        final cubit = await restore();
        final rows = cubit.state.plan!.itineraries!;
        expect(
          rows.map((r) => r.firstTransitLeg!.displayName),
          orderedEquals(routes.map((r) => r.firstTransitLeg!.displayName)),
        );
        expect(cubit.state.selectedItinerary, same(rows[11]));
        expect(
          cubit.state.selectedItinerary!.firstTransitLeg!.displayName,
          '012',
        );
        expect(rows[11].firstTransitLeg!.decodedPoints, hasLength(2));
        expect(rows[11].firstTransitLeg!.routeTextColor, isEmpty);
        expect(rows.first.firstTransitLeg!.routeTextColor, 'FFFFFF');
        expect(cubit.state.plan!.groupedItineraries, isNotEmpty);
        expect(cubit.state.fromPlace, homeFrom);
        expect(cubit.state.toPlace, homeTo);
        expect(prefs.containsKey(oldPlan), isFalse);
        expect(prefs.containsKey(oldSelection), isFalse);
        expect(prefs.getString(planKey), isNotNull);
        expect(prefs.getString(selectionKey), isNotNull);
      }
    },
  );

  test('valid v2 plan wins and an absent selection stays absent', () async {
    final current = jsonEncode(
      routing.Plan(itineraries: [ride('current')]).toJson(),
    );
    SharedPreferences.setMockInitialValues({...legacy, planKey: current});
    final cubit = await restore();
    expect(
      cubit.state.plan!.itineraries!.single.firstTransitLeg!.displayName,
      'current',
    );
    expect(cubit.state.selectedItinerary, isNull);
    expect((await SharedPreferences.getInstance()).getString(planKey), current);
  });

  test('a selection alone cannot restore a route', () async {
    SharedPreferences.setMockInitialValues({
      oldSelection: legacy[oldSelection]!,
    });
    final cubit = await restore();
    expect(cubit.state.plan, isNull);
    expect(cubit.state.selectedItinerary, isNull);
  });

  test(
    'a failed selection read preserves routes and retries on restart',
    () async {
      final cubit = await restore(
        storage: FaultStorage()..failRead = oldSelection,
      );
      expect(cubit.state.plan!.itineraries, hasLength(21));
      expect(cubit.state.selectedItinerary, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(oldSelection), legacy[oldSelection]);
      expect(prefs.containsKey(planKey), isFalse);
      expect(
        (await restore()).state.selectedItinerary!.firstTransitLeg!.displayName,
        '012',
      );
    },
  );

  test(
    'an orphaned selection falls back to a visible row of the current plan',
    () async {
      final current = jsonEncode(
        routing.Plan(itineraries: [ride('current')]).toJson(),
      );
      SharedPreferences.setMockInitialValues({
        ...legacy,
        planKey: current,
        selectionKey: legacy[oldSelection]!,
      });
      final cubit = await restore();
      expect(
        cubit.state.selectedItinerary,
        same(cubit.state.plan!.itineraries!.single),
      );
      expect(
        cubit.state.selectedItinerary!.firstTransitLeg!.displayName,
        'current',
      );
    },
  );

  test('a selection queued during migration wins after restart', () async {
    final storage = FaultStorage();
    final cubit = await restore(storage: storage);
    await storage.delete(planKey);
    await storage.delete(selectionKey);
    await storage.write(oldPlan, legacy[oldPlan]! as String);
    await storage.write(oldSelection, legacy[oldSelection]! as String);
    storage.pauseMigration = true;
    final restoring = cubit.initialize();
    await storage.blocked.future;
    final selecting = cubit.selectItinerary(cubit.state.plan!.itineraries![6]);
    storage.resume.complete();
    await Future.wait([restoring, selecting]);
    expect(cubit.state.selectedItinerary!.firstTransitLeg!.displayName, '007');
    expect(
      (await restore()).state.selectedItinerary!.firstTransitLeg!.displayName,
      '007',
    );
  });

  test('a corrupted current plan leaves both copies intact', () async {
    SharedPreferences.setMockInitialValues({
      ...legacy,
      planKey: '{"itineraries":null}',
    });
    final cubit = await restore();
    expect(cubit.state.selectedItinerary!.firstTransitLeg!.displayName, '012');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(planKey), '{"itineraries":null}');
    expect(prefs.getString(oldPlan), legacy[oldPlan]);
  });

  test(
    'a damaged pending update never imports old keys over a valid plan',
    () async {
      const pending = 'trufi_home_plan_pending';
      final current = jsonEncode(
        routing.Plan(itineraries: [ride('current')]).toJson(),
      );
      SharedPreferences.setMockInitialValues({
        ...legacy,
        planKey: current,
        pending: '{',
      });
      final cubit = await restore();
      expect(
        cubit.state.plan!.itineraries!.single.firstTransitLeg!.displayName,
        'current',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(pending), '{');
      expect(prefs.getString(oldPlan), legacy[oldPlan]);
      await prefs.remove(planKey);
      expect((await restore()).state.plan, isNull);
    },
  );

  test(
    'a partial new search restores its own selection after restart',
    () async {
      final storage = FaultStorage();
      final cubit = await restore(storage: storage);
      storage.failWrite = selectionKey;
      await cubit.fetchPlan();
      final recovered = await restore();
      expect(recovered.state.plan!.itineraries, hasLength(1));
      expect(
        recovered.state.selectedItinerary!.firstTransitLeg!.displayName,
        'new',
      );
    },
  );

  test(
    'invalid legacy selection preserves the valid plan and source bytes',
    () async {
      SharedPreferences.setMockInitialValues({...legacy, oldSelection: '{'});
      final cubit = await restore();
      expect(cubit.state.plan!.itineraries, hasLength(21));
      expect(cubit.state.selectedItinerary, isNull);
      expect(
        (await SharedPreferences.getInstance()).getString(oldSelection),
        '{',
      );
    },
  );

  test(
    'failed current read cannot trigger a migration over a valid pair',
    () async {
      final current = jsonEncode(
        routing.Plan(itineraries: [ride('current')]).toJson(),
      );
      SharedPreferences.setMockInitialValues({...legacy, planKey: current});
      await restore(storage: FaultStorage()..failRead = planKey);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(planKey), current);
      expect(prefs.getString(oldPlan), legacy[oldPlan]);
      expect((await restore()).state.plan!.itineraries, hasLength(1));
    },
  );

  for (final fault in [
    FaultStorage()..failWrite = planKey,
    FaultStorage()..failWrite = selectionKey,
    FaultStorage()..dropWrite = selectionKey,
    FaultStorage()..failDelete = oldPlan,
  ]) {
    test(
      'retry after interrupted migration at ${fault.failWrite ?? fault.dropWrite ?? fault.failDelete} (${fault.dropWrite == null ? 'throws' : 'unconfirmed'})',
      () async {
        final cubit = await restore(storage: fault);
        expect(
          cubit.state.selectedItinerary!.firstTransitLeg!.displayName,
          '012',
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(oldPlan), legacy[oldPlan]);
        final recovered = await restore();
        expect(recovered.state.plan!.itineraries, hasLength(21));
        expect(
          recovered.state.selectedItinerary!.firstTransitLeg!.displayName,
          '012',
        );
        expect(prefs.containsKey(oldPlan), isFalse);
        expect(prefs.containsKey(oldSelection), isFalse);
      },
    );
  }

  test(
    'clearing a selection removes both copies without losing the plan',
    () async {
      final repo = HomeScreenRepositoryImpl();
      await repo.initialize();
      await repo.saveSelectedItinerary(null);
      final cubit = await restore();
      expect(cubit.state.plan!.itineraries, hasLength(21));
      expect(cubit.state.selectedItinerary, isNull);
    },
  );

  test('an interrupted clear never resurrects legacy routes', () async {
    final repo = HomeScreenRepositoryImpl(
      storage: FaultStorage()..failDelete = oldPlan,
    );
    await repo.initialize();
    await repo.savePlan(null);
    expect(
      (await SharedPreferences.getInstance()).containsKey(oldPlan),
      isTrue,
    );
    final cubit = await restore();
    expect(cubit.state.plan, isNull);
    expect(cubit.state.selectedItinerary, isNull);
    expect(cubit.state.fromPlace, homeFrom);
    expect((await restore()).state.plan, isNull);
  });

  test(
    'an interrupted reset also removes the saved endpoints on restart',
    () async {
      final cubit = await restore(
        storage: FaultStorage()..failDelete = 'trufi_home_to_place',
      );
      await cubit.reset();
      final recovered = await restore();
      expect(recovered.state.plan, isNull);
      expect(recovered.state.selectedItinerary, isNull);
      expect(recovered.state.fromPlace, isNull);
      expect(recovered.state.toPlace, isNull);
    },
  );

  test(
    'a new search and selection survive a restart after migration',
    () async {
      final cubit = await restore();
      await cubit.selectItinerary(cubit.state.plan!.itineraries![6]);
      expect(
        (await restore()).state.selectedItinerary!.firstTransitLeg!.displayName,
        '007',
      );
      await cubit.fetchPlan();
      expect(
        (await restore()).state.selectedItinerary!.firstTransitLeg!.displayName,
        'new',
      );
    },
  );

  test(
    'clear queued during migration wins on screen and after restart',
    () async {
      final storage = FaultStorage()..pauseMigration = true;
      final cubit = planner(storage);
      final restoring = cubit.initialize();
      await storage.blocked.future;
      final clearing = cubit.clearPlan();
      storage.resume.complete();
      await Future.wait([restoring, clearing]);
      expect(cubit.state.plan, isNull);
      expect((await restore()).state.plan, isNull);
    },
  );

  test('a search started during restoration wins over the old pair', () async {
    final storage = FaultStorage()..pauseMigration = true;
    final cubit = planner(storage);
    final restoring = cubit.initialize();
    await storage.blocked.future;
    await cubit.setFromPlace(homeFrom);
    await cubit.setToPlace(homeTo);
    final searching = cubit.fetchPlan();
    storage.resume.complete();
    await Future.wait([restoring, searching]);
    expect(cubit.state.selectedItinerary!.firstTransitLeg!.displayName, 'new');
    expect(
      (await restore()).state.selectedItinerary!.firstTransitLeg!.displayName,
      'new',
    );
  });
}
