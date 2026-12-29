import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/account_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/sync/sync_api_client.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/sync/sync_test_support.dart';

class _StatusTransport implements SyncTransport {
  _StatusTransport(this.statusCode, this.body);

  final int statusCode;
  final String body;

  @override
  Future<SyncHttpResponse> send({
    required String method,
    required String path,
    Map<String, String> headers = const {},
    Object? body,
  }) async => SyncHttpResponse(statusCode: statusCode, body: this.body);

  @override
  Future<List<int>> fetchBytes({
    required String path,
    Map<String, String> headers = const {},
  }) async => const [];

  @override
  Future<SyncHttpResponse> sendBytes({
    required String method,
    required String path,
    Map<String, String> headers = const {},
    required List<int> body,
  }) async => SyncHttpResponse(statusCode: statusCode, body: this.body);

  @override
  Future<Stream<List<int>>> openStream({
    required String path,
    Map<String, String> headers = const {},
  }) async => const Stream.empty();
}

Future<ProviderContainer> _containerFor(
  int statusCode,
  String body, {
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  final tokens = MemoryTokenStore();
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      syncTokenStoreProvider.overrideWithValue(tokens),
      accountAuthApiFactoryProvider.overrideWithValue(
        (baseUrl) => AuthSyncApiClient(
          transport: _StatusTransport(statusCode, body),
          tokens: tokens,
        ),
      ),
      syncEngineProvider.overrideWithValue(null),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('403 registration_disabled maps to its own error, not authFailed', () async {
    final container = await _containerFor(
      403,
      jsonEncode({
        'error': {
          'code': 'registration_disabled',
          'message': 'open registration is disabled',
        },
      }),
    );
    await container
        .read(accountAuthProvider.notifier)
        .register(
          serverUrl: 'https://sync.example.com',
          email: 'alice@example.com',
          password: 'password123',
        );
    expect(
      container.read(accountAuthProvider).valueOrNull?.error,
      AccountAuthError.registrationDisabled,
    );
  });

  test('403 on sign-in without the code is a server error, not a network failure', () async {
    final container = await _containerFor(
      403,
      jsonEncode({
        'error': {'code': 'forbidden', 'message': 'blocked by proxy'},
      }),
    );
    await container
        .read(accountAuthProvider.notifier)
        .login(
          serverUrl: 'https://sync.example.com',
          email: 'alice@example.com',
          password: 'password123',
        );
    expect(
      container.read(accountAuthProvider).valueOrNull?.error,
      AccountAuthError.serverError,
    );
  });

  test('429 maps to rateLimited', () async {
    final container = await _containerFor(
      429,
      jsonEncode({
        'error': {'code': 'rate_limited', 'message': 'too many requests'},
      }),
    );
    await container
        .read(accountAuthProvider.notifier)
        .login(
          serverUrl: 'https://sync.example.com',
          email: 'alice@example.com',
          password: 'password123',
        );
    expect(
      container.read(accountAuthProvider).valueOrNull?.error,
      AccountAuthError.rateLimited,
    );
  });

  test('500 maps to serverError', () async {
    final container = await _containerFor(500, 'boom');
    await container
        .read(accountAuthProvider.notifier)
        .login(
          serverUrl: 'https://sync.example.com',
          email: 'alice@example.com',
          password: 'password123',
        );
    expect(
      container.read(accountAuthProvider).valueOrNull?.error,
      AccountAuthError.serverError,
    );
  });

  group('parseServerHealth', () {
    test('reads openRegister true and false', () {
      final open = parseServerHealth(
        200,
        jsonEncode({'ok': true, 'version': '0.1.0', 'openRegister': true}),
      );
      expect(open?.openRegister, isTrue);
      final closed = parseServerHealth(
        200,
        jsonEncode({'ok': true, 'version': '0.1.0', 'openRegister': false}),
      );
      expect(closed?.openRegister, isFalse);
      expect(closed?.version, '0.1.0');
    });

    test('older servers that omit openRegister stay unknown', () {
      final health = parseServerHealth(
        200,
        jsonEncode({'ok': true, 'version': '0.1.0'}),
      );
      expect(health, isNotNull);
      expect(health!.openRegister, isNull);
    });

    test('non-200 and malformed bodies yield null', () {
      expect(parseServerHealth(404, 'not found'), isNull);
      expect(parseServerHealth(200, 'not json'), isNull);
      expect(parseServerHealth(200, '[]'), isNull);
    });
  });
}
