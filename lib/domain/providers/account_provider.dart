import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/feature_flags_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/sync_api_client.dart';
import 'package:dayspark/domain/sync/sync_config.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';

enum AccountAuthError {
  invalidUrl,
  invalidEmail,
  passwordRequired,
  passwordTooShort,
  emailExists,
  invalidCredentials,
  registrationDisabled,
  rateLimited,
  serverError,
  failed,
}

class AccountAuthState {
  const AccountAuthState({this.email, this.busy = false, this.error});

  /// Non-null only while tokens are configured — the logged-in signal.
  final String? email;
  final bool busy;
  final AccountAuthError? error;

  AccountAuthState copyWith({String? email, bool? busy, AccountAuthError? error}) {
    return AccountAuthState(
      email: email ?? this.email,
      busy: busy ?? this.busy,
      error: error,
    );
  }
}

/// Builds the auth client for a server base URL — the test seam that
/// swaps dio out for a fake without touching the network.
final accountAuthApiFactoryProvider = Provider<AuthApi Function(String baseUrl)>((
  ref,
) {
  return (baseUrl) => AuthSyncApiClient(
    transport: DioSyncTransport(baseUrl: baseUrl),
    tokens: ref.read(syncTokenStoreProvider),
  );
});

const _accountEmailKey = 'account_email';

/// What the server's public `/health` endpoint reports about self-registration.
/// [openRegister] is null when the response omits the field (older server) or
/// the server could not be reached, so the UI can only act on a definite false.
class ServerHealth {
  const ServerHealth({required this.ok, this.openRegister, this.version});

  final bool ok;
  final bool? openRegister;
  final String? version;
}

/// Lightweight probe seam for `GET /health`. Tests override it so no network
/// call is made while the account form is open.
final accountServerHealthProbeProvider =
    Provider<Future<ServerHealth?> Function(String baseUrl)>((ref) {
      return probeServerHealth;
    });

/// Reads `GET /health` from [baseUrl]. Returns null when the server cannot be
/// reached or the body is not the expected JSON envelope.
Future<ServerHealth?> probeServerHealth(String baseUrl) async {
  try {
    final transport = DioSyncTransport(
      baseUrl: baseUrl,
      dio: Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
          responseType: ResponseType.plain,
        ),
      ),
    );
    final response = await transport.send(method: 'GET', path: '/health');
    return parseServerHealth(response.statusCode, response.body);
  } catch (_) {
    return null;
  }
}

/// Parses a `/health` response. Non-200 or malformed bodies yield null; an
/// older server that omits `openRegister` keeps it null so callers do not
/// treat "unknown" as "closed".
ServerHealth? parseServerHealth(int statusCode, String body) {
  if (statusCode != 200) return null;
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return null;
    final open = decoded['openRegister'];
    final version = decoded['version'];
    return ServerHealth(
      ok: decoded['ok'] == true,
      openRegister: open is bool ? open : null,
      version: version is String ? version : null,
    );
  } on FormatException {
    return null;
  }
}

/// Previous sync identity (normalized baseUrl + userId), compared at
/// every login to decide whether the stored watermark still belongs to
/// the dataset the user is authenticating against now.
///
/// Shared with the device-label derivation in [syncSettingsProvider] so both
/// read the same preference key.
const syncIdentityKey = 'last_sync_identity';

class AccountAuthNotifier extends AsyncNotifier<AccountAuthState> {
  @override
  Future<AccountAuthState> build() async {
    var configured = false;
    try {
      configured = await ref.read(syncTokenStoreProvider).isConfigured();
    } catch (_) {
      // Secure storage unavailable (tests / web cold start) = logged out.
    }
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString(_accountEmailKey);
    return AccountAuthState(email: configured ? email : null);
  }

  Future<void> login({
    required String serverUrl,
    required String email,
    required String password,
  }) =>
      _authenticate(
        registering: false,
        serverUrl: serverUrl,
        email: email,
        password: password,
      );

  Future<void> register({
    required String serverUrl,
    required String email,
    required String password,
  }) =>
      _authenticate(
        registering: true,
        serverUrl: serverUrl,
        email: email,
        password: password,
      );

  Future<void> _authenticate({
    required bool registering,
    required String serverUrl,
    required String email,
    required String password,
  }) async {
    final previous = state.valueOrNull ?? const AccountAuthState();
    final normalizedUrl = _normalizeServerUrl(serverUrl);
    final validation = _validate(
      normalizedUrl: normalizedUrl,
      email: email,
      password: password,
      requireStrongPassword: registering,
    );
    if (validation != null) {
      state = AsyncData(previous.copyWith(error: validation));
      return;
    }
    state = const AsyncData(AccountAuthState(busy: true));
    final trimmedEmail = email.trim();
    try {
      final api = ref.read(accountAuthApiFactoryProvider)(normalizedUrl!);
      final session = registering
          ? await api.register(email: trimmedEmail, password: password)
          : await api.login(email: trimmedEmail, password: password);
      await ref
          .read(syncTokenStoreProvider)
          .saveTokens(
            accessToken: session.accessToken,
            refreshToken: session.refreshToken,
          );
      final prefs = await SharedPreferences.getInstance();
      // Identity-change detection: the pull watermark, snapshots and row
      // sync state only mean anything relative to the (server, user) they
      // were raised against — keeping them across a switch would skip
      // everything <= the stale cursor forever (pull never rewinds).
      final newIdentity = '$normalizedUrl|${session.userId}';
      final previousIdentity = prefs.getString(syncIdentityKey);
      final sourceStore = PrefsCloudSyncSourceStore(prefs);
      final currentSource = sourceStore.read() ?? CloudSyncSource.daysparkServer;
      if (currentSource.isCloudDrive) {
        await CloudSourceSwitch(
          sources: sourceStore,
          stateStore: PrefsCloudSyncStateStore(prefs),
          cursorStore: PrefsSyncCursorStore(prefs),
          snapshots: PrefsSyncSnapshotStore(prefs),
        ).switchTo(CloudSyncSource.daysparkServer);
        ref.invalidate(cloudSyncEngineProvider);
      }
      if (previousIdentity != null && previousIdentity != newIdentity) {
        await _resetSyncStateForIdentityChange(prefs);
      }
      await prefs.setString(syncIdentityKey, newIdentity);
      await prefs.setString(_accountEmailKey, trimmedEmail);
      await PrefsSyncConfigStore(prefs).save(
        SyncConfig(baseUrl: normalizedUrl),
      );
      await ref.read(setFeatureFlagProvider)(FeatureFlag.sync, true);
      await _restartEngine();
      state = AsyncData(AccountAuthState(email: trimmedEmail));
    } on SyncApiException catch (e) {
      state = AsyncData(
        previous.copyWith(error: _mapApiError(e, registering: registering)),
      );
    } catch (_) {
      state = AsyncData(previous.copyWith(error: AccountAuthError.failed));
    }
  }

  Future<void> logout() async {
    state = const AsyncData(AccountAuthState(busy: true));
    await ref.read(syncTokenStoreProvider).clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accountEmailKey);
    // If signing out while a cloud-drive source (WebDAV / S3) was active,
    // clear its runtime state and return the active source to the default
    // self-hosted server so no cloud sync cursor/ETag lingers across sign-out.
    final sourceStore = PrefsCloudSyncSourceStore(prefs);
    if (sourceStore.read()?.isCloudDrive ?? false) {
      await PrefsCloudSyncStateStore(prefs).clear();
      await PrefsSyncSnapshotStore(prefs).clear();
      await sourceStore.write(CloudSyncSource.daysparkServer);
      ref.invalidate(syncSettingsProvider);
      ref.invalidate(cloudSyncEngineProvider);
    }
    // The sync identity pref survives logout so a same-identity relogin
    // keeps continuity (the reset above runs only on a real switch).
    await ref.read(setFeatureFlagProvider)(FeatureFlag.sync, false);
    // T5 carry: engine only runs when tokens exist — invalidate so the
    // old instance stops and the next build comes up unauthenticated
    // (syncStatusProvider watches it and resets to a fresh status).
    ref.invalidate(syncEngineProvider);
    state = const AsyncData(AccountAuthState());
  }

  /// Data domain isolation after an identity/server switch (DS-001):
  /// Drop the pull watermark and snapshots, and clear the pending outbox
  /// to prevent previous account pending operations from leaking into the new account.
  /// Pre-existing rows retain their sync identity so they are NOT wiped and
  /// re-uploaded to the new identity via baseline sweep.
  Future<void> _resetSyncStateForIdentityChange(SharedPreferences prefs) async {
    await PrefsSyncCursorStore(prefs).clear();
    await PrefsSyncSnapshotStore(prefs).clear();
    final db = ref.read(databaseProvider);
    await SyncOutbox.clearAll(db);
  }

  Future<void> _restartEngine() async {
    ref.invalidate(syncSettingsProvider);
    await ref.read(syncSettingsProvider.future);
    ref.invalidate(syncEngineProvider);
    final engine = ref.read(syncEngineProvider);
    // The provider's own start() kicks the first round once tokens exist;
    // requestRound here covers the manual Sync-now expectation directly.
    if (engine != null) await engine.requestRound();
  }

  AccountAuthError? _validate({
    required String? normalizedUrl,
    required String email,
    required String password,
    required bool requireStrongPassword,
  }) {
    if (normalizedUrl == null) return AccountAuthError.invalidUrl;
    if (!_isAccountIdentifier(email.trim())) {
      return AccountAuthError.invalidEmail;
    }
    if (password.isEmpty) return AccountAuthError.passwordRequired;
    if (requireStrongPassword && password.length < 8) {
      return AccountAuthError.passwordTooShort;
    }
    return null;
  }

  AccountAuthError? _mapApiError(
    SyncApiException e, {
    required bool registering,
  }) {
    switch (e.statusCode) {
      case 409:
        return AccountAuthError.emailExists;
      case 401:
        return AccountAuthError.invalidCredentials;
      case 403:
        // The server reports closed self-registration as 403
        // `registration_disabled`. Any other 403 on the register path is the
        // same policy enforced by a proxy; elsewhere it is a server rejection.
        if (e.code == 'registration_disabled' || registering) {
          return AccountAuthError.registrationDisabled;
        }
        return AccountAuthError.serverError;
      case 429:
        return AccountAuthError.rateLimited;
      default:
        if (e.statusCode >= 400) return AccountAuthError.serverError;
        return AccountAuthError.failed;
    }
  }
}

/// Returns the URL with trailing slashes stripped, or null when it is
/// not an absolute http(s) address.
String? _normalizeServerUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return null;
  url = url.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return null;
  if (!uri.isScheme('http') && !uri.isScheme('https')) return null;
  return url;
}

/// Accepts a plain username or a legacy email address, matching the server's
/// normalizer. Kept private so the enum and call sites stay unchanged.
bool _isAccountIdentifier(String value) {
  if (value.length < 2 || value.length > 254) return false;
  final lowered = value.toLowerCase();
  if (RegExp(r'^[a-z0-9][a-z0-9._-]{1,63}$').hasMatch(lowered)) return true;
  return _isEmail(lowered);
}

bool _isEmail(String value) {
  if (value.isEmpty || value.length > 254 || value.contains(RegExp(r'\s'))) {
    return false;
  }
  final at = value.indexOf('@');
  if (at <= 0 || at != value.lastIndexOf('@') || at == value.length - 1) {
    return false;
  }
  final local = value.substring(0, at);
  final domain = value.substring(at + 1);
  if (!RegExp(r'^[a-z0-9._%+-]+$').hasMatch(local)) return false;
  if (!RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$')
      .hasMatch(domain)) {
    return false;
  }
  return true;
}

final accountAuthProvider =
    AsyncNotifierProvider<AccountAuthNotifier, AccountAuthState>(
      AccountAuthNotifier.new,
    );
