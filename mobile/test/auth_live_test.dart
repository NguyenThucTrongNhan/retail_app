import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:retail_store/services/auth_service.dart';

// Opt in explicitly; default suites do not contact services or use demo accounts.
const baseUrl = String.fromEnvironment('RETAIL_AUTH_BASE_URL');

void main() {
  test('live Flutter login, secure-storage reload, refresh and logout',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final auth = AuthService.instance;
    await auth.init();
    expect(await auth.login(baseUrl, 'retail', 'demo_retail_acc', 'incorrect'),
        false);
    expect(auth.isAuthenticated, false);
    expect(await auth.login(baseUrl, 'retail', 'demo_retail_acc', 'nothing'),
        true);
    expect(auth.storeCode, 'retail');
    expect(auth.isAuthenticated, true);
    await auth.init();
    expect(auth.isAuthenticated, true);
    const storage = FlutterSecureStorage();
    final saved = await storage.readAll();
    saved['auth_expiry_ms'] = '0';
    FlutterSecureStorage.setMockInitialValues(saved);
    await auth.init();
    expect(auth.isAuthenticated, false);
    expect(await auth.getValidAccessToken(baseUrl), isNotNull);
    expect(auth.isAuthenticated, true);
    await auth.logout(baseUrl);
    await auth.init();
    expect(auth.isAuthenticated, false);
    expect(auth.storeCode, isNull);
    expect(await storage.readAll(), isEmpty);
  }, skip: baseUrl.isEmpty);
}
