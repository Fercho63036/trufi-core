import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;

import 'support/home_harness.dart';
import 'support/vehicle_eta_fakes.dart';

class _Request {
  _Request(this.from, this.to, this.dateTime, this.arriveBy);
  final TrufiLocation from;
  final TrufiLocation to;
  final DateTime dateTime;
  final bool arriveBy;
  final Completer<routing.Plan> answer = Completer<routing.Plan>();
}

class _DelayedService implements RequestPlanService {
  final List<_Request> requests = [];

  @override
  Future<routing.Plan> fetchPlan({
    required TrufiLocation from,
    required TrufiLocation to,
    String? locale,
    required DateTime dateTime,
    bool arriveBy = false,
  }) {
    final request = _Request(from, to, dateTime, arriveBy);
    requests.add(request);
    return request.answer.future;
  }
}

class _DelayedRepository extends MemoryHomeRepository {
  Completer<void>? nextPlanWrite;
  final List<routing.Plan?> planWrites = [];

  @override
  Future<void> savePlan(routing.Plan? data) async {
    planWrites.add(data);
    final gate = nextPlanWrite;
    nextPlanWrite = null;
    if (gate != null) await gate.future;
    await super.savePlan(data);
  }
}

routing.Plan _plan(String route) => routing.Plan(
  itineraries: [
    itinerary([walkLeg(), busLeg(route)]),
  ],
);

Future<RoutePlannerCubit> _ready(
  _DelayedService service,
  MemoryHomeRepository repository,
) async {
  final cubit = RoutePlannerCubit(
    repository: repository,
    requestService: service,
  );
  await cubit.initialize();
  await cubit.setFromPlace(homeFrom);
  await cubit.setToPlace(homeTo);
  return cubit;
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('A→B: a late A cannot replace B or change its selection', () async {
    final service = _DelayedService();
    final repository = MemoryHomeRepository();
    final cubit = await _ready(service, repository);
    addTearDown(cubit.close);
    final emitted = <RoutePlannerState>[];
    final subscription = cubit.stream.listen(emitted.add);
    addTearDown(subscription.cancel);
    final a = cubit.fetchPlan();
    final b = cubit.fetchPlan();
    final planB = _plan('B');
    service.requests[1].answer.complete(planB);
    await b;
    service.requests[0].answer.complete(_plan('A'));
    await a;
    expect(cubit.state.plan?.itineraries, orderedEquals(planB.itineraries!));
    expect(repository.plan?.itineraries, orderedEquals(planB.itineraries!));
    expect(
      emitted.where(
        (state) => state.plan?.itineraries?.first.legs.last.shortName == 'A',
      ),
      isEmpty,
    );
    expect(
      cubit.state.selectedItinerary,
      same(cubit.state.plan!.itineraries!.first),
    );
    expect(cubit.state.isLoading, isFalse);
  });

  test('A→B→A: only the latest A can update the saved selection', () async {
    final service = _DelayedService();
    final repository = _DelayedRepository();
    final cubit = await _ready(service, repository);
    addTearDown(cubit.close);
    final first = cubit.fetchPlan();
    await cubit.swapLocations();
    final second = cubit.fetchPlan();
    await cubit.swapLocations();
    final latest = cubit.fetchPlan();
    final accepted = _plan('latest A');
    service.requests[2].answer.complete(accepted);
    await latest;
    service.requests[1].answer.complete(_plan('B'));
    service.requests[0].answer.complete(_plan('old A'));
    await Future.wait([first, second]);
    expect(repository.plan?.itineraries, orderedEquals(accepted.itineraries!));
    expect(repository.selected, same(accepted.itineraries!.first));
    expect(cubit.state.selectedItinerary, same(accepted.itineraries!.first));
    expect(repository.planWrites, hasLength(1));
  });

  test('B→A: captured locations survive a swap and a late error', () async {
    final service = _DelayedService();
    final cubit = await _ready(service, MemoryHomeRepository());
    addTearDown(cubit.close);
    final first = cubit.fetchPlan();
    await cubit.swapLocations();
    final second = cubit.fetchPlan();
    expect(service.requests[0].from, homeFrom);
    expect(service.requests[0].to, homeTo);
    expect(service.requests[1].from, homeTo);
    expect(service.requests[1].to, homeFrom);
    service.requests[1].answer.complete(_plan('return'));
    await second;
    service.requests[0].answer.completeError(StateError('stale'));
    await first;
    expect(cubit.state.error, isNull);
    expect(cubit.state.plan?.itineraries?.first.legs.last.shortName, 'return');
  });

  test(
    'current errors and no-routes end loading; old saved plan remains',
    () async {
      final service = _DelayedService();
      final repository = MemoryHomeRepository()..plan = _plan('saved');
      final cubit = await _ready(service, repository);
      addTearDown(cubit.close);
      final noRoutes = cubit.fetchPlan();
      service.requests[0].answer.complete(routing.Plan(itineraries: const []));
      await noRoutes;
      expect(cubit.state.error, noRoutesErrorKey);
      expect(cubit.state.isLoading, isFalse);
      expect(repository.plan?.itineraries?.first.legs.last.shortName, 'saved');
      final failing = cubit.fetchPlan();
      service.requests[1].answer.completeError(StateError('current'));
      await failing;
      expect(cubit.state.error, genericErrorKey);
      expect(cubit.state.isLoading, isFalse);
      expect(repository.plan?.itineraries?.first.legs.last.shortName, 'saved');
    },
  );

  test(
    'old write already in progress is repaired when new search has no routes',
    () async {
      final service = _DelayedService();
      final repository = _DelayedRepository()..plan = _plan('saved');
      final cubit = await _ready(service, repository);
      addTearDown(cubit.close);
      final gate = Completer<void>();
      repository.nextPlanWrite = gate;
      final old = cubit.fetchPlan();
      service.requests[0].answer.complete(_plan('old'));
      await _tick();
      expect(repository.planWrites, hasLength(1));
      final current = cubit.fetchPlan();
      service.requests[1].answer.complete(routing.Plan(itineraries: const []));
      await current;
      gate.complete();
      await old;
      expect(repository.plan?.itineraries?.first.legs.last.shortName, 'saved');
      expect(cubit.state.error, noRoutesErrorKey);
    },
  );

  test('old write completes before the current successful write', () async {
    final service = _DelayedService();
    final repository = _DelayedRepository();
    final cubit = await _ready(service, repository);
    addTearDown(cubit.close);
    final gate = Completer<void>();
    repository.nextPlanWrite = gate;
    final old = cubit.fetchPlan();
    service.requests[0].answer.complete(_plan('old'));
    await _tick();
    final current = cubit.fetchPlan();
    service.requests[1].answer.complete(_plan('current'));
    await _tick();
    gate.complete();
    await Future.wait([old, current]);
    expect(repository.plan?.itineraries?.first.legs.last.shortName, 'current');
    expect(repository.selected, same(repository.plan!.itineraries!.first));
  });

  test('an explicit clear follows an already started obsolete write', () async {
    final service = _DelayedService();
    final repository = _DelayedRepository();
    final cubit = await _ready(service, repository);
    addTearDown(cubit.close);
    final gate = Completer<void>();
    repository.nextPlanWrite = gate;
    final old = cubit.fetchPlan();
    service.requests[0].answer.complete(_plan('old'));
    await _tick();
    final cleared = cubit.clearPlan();
    gate.complete();
    await Future.wait([old, cleared]);
    expect(repository.plan, isNull);
    expect(repository.selected, isNull);
    expect(cubit.state.plan, isNull);
    expect(cubit.state.isLoading, isFalse);
  });

  test(
    'selection during recalculation cannot restore an old itinerary',
    () async {
      final service = _DelayedService();
      final repository = MemoryHomeRepository();
      final cubit = await _ready(service, repository);
      addTearDown(cubit.close);
      final initial = cubit.fetchPlan();
      service.requests[0].answer.complete(_plan('old'));
      await initial;
      final oldSelection = cubit.state.selectedItinerary!;
      final next = cubit.fetchPlan();
      await cubit.selectItinerary(oldSelection);
      service.requests[1].answer.complete(_plan('new'));
      await next;
      expect(cubit.state.selectedItinerary?.legs.last.shortName, 'new');
      expect(repository.selected?.legs.last.shortName, 'new');
    },
  );

  test(
    'clearing a plan invalidates pending work and persists the clear',
    () async {
      final service = _DelayedService();
      final repository = MemoryHomeRepository();
      final cubit = await _ready(service, repository);
      addTearDown(cubit.close);
      final pending = cubit.fetchPlan();
      await cubit.clearPlan();
      service.requests[0].answer.complete(_plan('late'));
      await pending;
      expect(cubit.state.plan, isNull);
      expect(cubit.state.isLoading, isFalse);
      expect(repository.plan, isNull);
    },
  );

  test('closing discards a pending response without an emission', () async {
    final service = _DelayedService();
    final repository = MemoryHomeRepository();
    final cubit = await _ready(service, repository);
    final pending = cubit.fetchPlan();
    await cubit.close();
    service.requests[0].answer.complete(_plan('late'));
    await pending;
    expect(repository.plan, isNull);
  });

  test(
    'changing the requested time invalidates the prior generation',
    () async {
      final service = _DelayedService();
      final cubit = await _ready(service, MemoryHomeRepository());
      addTearDown(cubit.close);
      final old = cubit.fetchPlan();
      final departure = DateTime(2026, 12, 29, 9);
      cubit.setDateTime(departure);
      cubit.setTimeMode(TimeMode.departAt);
      final current = cubit.fetchPlan();
      expect(service.requests[1].dateTime, departure);
      expect(service.requests[1].arriveBy, isFalse);
      service.requests[1].answer.complete(_plan('current'));
      await current;
      service.requests[0].answer.complete(_plan('old'));
      await old;
      expect(
        cubit.state.plan?.itineraries?.first.legs.last.shortName,
        'current',
      );
      expect(cubit.state.isLoading, isFalse);
    },
  );

  test('adding only an address preserves an active request', () async {
    final service = _DelayedService();
    final cubit = await _ready(service, MemoryHomeRepository());
    addTearDown(cubit.close);
    final pending = cubit.fetchPlan();
    await cubit.setFromPlace(
      const TrufiLocation(
        description: 'Origen',
        latitude: -12.0464,
        longitude: -77.0428,
        address: 'Dirección resuelta',
      ),
    );
    expect(cubit.state.isLoading, isTrue);
    service.requests[0].answer.complete(_plan('current'));
    await pending;
    expect(cubit.state.plan?.itineraries?.first.legs.last.shortName, 'current');
    expect(cubit.state.fromPlace?.address, 'Dirección resuelta');
  });
}
