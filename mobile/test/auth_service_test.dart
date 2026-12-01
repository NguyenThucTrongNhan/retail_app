import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:retail_store/services/auth_service.dart';

void main() {
  for (final status in [401, 503]) {
    test('refresh HTTP $status clears only definitively rejected credentials',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        'auth_access_token': 'expired',
        'auth_refresh_token': 'saved-refresh',
        'auth_store_code': 'retail',
        'auth_expiry_ms': '0',
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = status;
        await request.response.close();
      });
      try {
        final auth = AuthService.instance;
        await auth.init();
        expect(
            await auth.getValidAccessToken('http://127.0.0.1:${server.port}'),
            isNull);
        final stored = await const FlutterSecureStorage().readAll();
        if (status == 401) {
          expect(stored, isEmpty);
          expect(auth.storeCode, isNull);
        } else {
          expect(stored['auth_refresh_token'], 'saved-refresh');
          expect(auth.storeCode, 'retail');
        }
      } finally {
        await server.close(force: true);
      }
    });
  }
}
