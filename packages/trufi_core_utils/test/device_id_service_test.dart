import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The platform interface is already provided by shared_preferences.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

class FailingStore extends InMemorySharedPreferencesStore {
  FailingStore() : super.empty();
  final attempted = <Object>[];

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    attempted.add(value);
    if (attempted.length == 1) throw StateError('write failed');
    if (attempted.length == 2) return false;
    return super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('generates one persisted UUID v4 across concurrent instances', () async {
    SharedPreferences.setMockInitialValues({});
    final first = SharedPreferencesDeviceIdService();
    final ids = await Future.wait([
      first.getDeviceId(),
      first.getDeviceId(),
      SharedPreferencesDeviceIdService().getDeviceId(),
    ]);
    expect(ids.toSet(), hasLength(1));
    expect(
      ids.first,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    expect(
      (await SharedPreferences.getInstance()).getString('trufi.device_id'),
      ids.first,
    );
    expect(await SharedPreferencesDeviceIdService().getDeviceId(), ids.first);
  });

  test('reuses an existing installation identifier', () async {
    SharedPreferences.setMockInitialValues({'trufi.device_id': 'existing-id'});
    expect(
      await SharedPreferencesDeviceIdService().getDeviceId(),
      'existing-id',
    );
  });

  test(
    'retries failed persistence without returning an unpersisted ID',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = FailingStore();
      SharedPreferencesStorePlatform.instance = store;
      final service = SharedPreferencesDeviceIdService();
      await expectLater(service.getDeviceId(), throwsStateError);
      await expectLater(service.getDeviceId(), throwsStateError);
      final id = await service.getDeviceId();
      expect(store.attempted, [id, id, id]);
      expect((await store.getAll())['flutter.trufi.device_id'], id);
    },
  );
}
