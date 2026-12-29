import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../domain/providers/account_provider.dart';
import '../../../../domain/providers/cloud_sync_provider.dart';
import '../../../../domain/providers/sync_client_provider.dart';
import '../../../../domain/sync/cloud/cloud_s3_config.dart';
import '../../../../domain/sync/cloud/cloud_sync_backend.dart';
import '../../../../domain/sync/cloud/cloud_sync_settings.dart';
import '../../../../domain/sync/cloud/cloud_webdav_config.dart';
import '../../../../domain/sync/sync_config.dart';
import '../../../../domain/sync/sync_engine.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../data.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// Settings · 账号与同步. Choose between the self-hosted DaySpark server,
/// WebDAV or S3-compatible object storage (with optional E2E encryption),
/// inspect the active sync state, test the connection, run a manual round and
/// manage devices / sign-out.
class R9AccountSettings extends ConsumerStatefulWidget {
  const R9AccountSettings({super.key});

  @override
  ConsumerState<R9AccountSettings> createState() => _R9AccountSettingsState();
}

class _R9AccountSettingsState extends ConsumerState<R9AccountSettings> {
  final _server = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _davUrl = TextEditingController();
  final _davPath = TextEditingController(
    text: CloudWebDavConfig.defaultDocumentPath,
  );
  final _davUser = TextEditingController();
  final _davSecret = TextEditingController();
  final _davPassphrase = TextEditingController();
  final _s3Endpoint = TextEditingController();
  final _s3Region = TextEditingController(text: CloudS3Config.defaultRegion);
  final _s3Bucket = TextEditingController();
  final _s3Prefix = TextEditingController();
  final _s3AccessKey = TextEditingController();
  final _s3SecretKey = TextEditingController();
  final _s3Passphrase = TextEditingController();
  bool _seeded = false;
  bool _seedingServer = false;
  /// Result of the last `/health` probe for the server URL in the form.
  /// null = unknown (no probe yet, unreachable, or an older server that does
  /// not report `openRegister`); the register button is only disabled on an
  /// explicit false.
  bool? _openRegister;
  String? _probedServer;
  bool _confirmingSwitch = false;
  bool _davSeeded = false;
  bool _davSaving = false;
  bool _davTesting = false;
  bool _s3Seeded = false;
  bool _s3ForcePathStyle = true;
  bool _s3Saving = false;
  bool _s3Testing = false;
  bool _switchingSource = false;
  bool _syncing = false;
  bool _clearing = false;
  bool _confirmingClear = false;
  String? _davError;
  String? _davNotice;
  String? _s3Error;
  String? _s3Notice;

  @override
  void initState() {
    super.initState();
    _server.addListener(_onServerChanged);
  }

  @override
  void dispose() {
    _server.removeListener(_onServerChanged);
    _server.dispose();
    _email.dispose();
    _password.dispose();
    _davUrl.dispose();
    _davPath.dispose();
    _davUser.dispose();
    _davSecret.dispose();
    _davPassphrase.dispose();
    _s3Endpoint.dispose();
    _s3Region.dispose();
    _s3Bucket.dispose();
    _s3Prefix.dispose();
    _s3AccessKey.dispose();
    _s3SecretKey.dispose();
    _s3Passphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.r9s;
    final ds = context.r9;
    final auth = ref.watch(accountAuthProvider);
    final state = auth.valueOrNull;
    final serverSync = ref.watch(syncStatusProvider);
    final cloudSync = ref.watch(cloudSyncStatusProvider);
    final davConfig = ref.watch(cloudWebDavConfigProvider).valueOrNull;
    final s3ConfigAsync = ref.watch(cloudS3ConfigProvider);
    final s3Config = s3ConfigAsync.valueOrNull;
    final pendingSync = ref.watch(r9PendingSyncCountProvider).valueOrNull ?? 0;
    final settings = ref.watch(syncSettingsProvider).valueOrNull;
    if (!_seeded && settings?.baseUrl != null) {
      _seedingServer = true;
      _server.text = settings!.baseUrl!;
      _seedingServer = false;
      _seeded = true;
    }
    final source = settings?.source ?? CloudSyncSource.daysparkServer;
    final webDav = source == CloudSyncSource.webdav;
    final s3 = source == CloudSyncSource.s3;
    final isCloud = source.isCloudDrive;
    final sync = isCloud ? cloudSync : serverSync;
    if (webDav && !_davSeeded && davConfig != null) {
      _davUrl.text = davConfig.baseUrl;
      _davPath.text = davConfig.documentPath;
      _davUser.text = davConfig.username ?? '';
      _davSecret.text = davConfig.password ?? '';
      _davPassphrase.text = davConfig.passphrase ?? '';
      _davSeeded = true;
    }
    if (s3 && !_s3Seeded && !s3ConfigAsync.isLoading && s3Config != null) {
      _s3Endpoint.text = s3Config.endpoint;
      _s3Region.text = s3Config.region;
      _s3Bucket.text = s3Config.bucket;
      _s3Prefix.text = s3Config.pathPrefix;
      _s3AccessKey.text = s3Config.accessKey;
      _s3SecretKey.text = s3Config.secretKey;
      _s3Passphrase.text = s3Config.passphrase ?? '';
      _s3ForcePathStyle = s3Config.forcePathStyle;
      _s3Seeded = true;
    }
    final loggedIn = state?.email != null;
    if (!loggedIn && !webDav && !s3 && _probedServer == null) {
      // Once the signed-out server form is visible, check its health so the
      // create-user button can reflect closed registration before a submit.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onServerChanged();
      });
    }
    final configured = switch (source) {
      CloudSyncSource.webdav => davConfig?.isComplete ?? false,
      CloudSyncSource.s3 => s3Config?.isComplete ?? false,
      _ => loggedIn,
    };
    final syncState = r9SyncStateOf(
      configured: configured,
      status: sync,
      pending: pendingSync,
    );

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.accountTitle, intro: s.accountIntro),
        _sourceSelector(context, s, source),
        const SizedBox(height: 18),
        if (webDav)
          _webDav(context, s, sync, syncState, davConfig)
        else if (s3)
          _s3(context, s, sync, syncState, s3Config)
        else if (auth.isLoading && state == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (auth.hasError)
          Row(
            children: [
              Expanded(
                child: Text(
                  s.accountLoadFailed,
                  style: R9Type.body.copyWith(color: ds.danger),
                ),
              ),
              R9Button(
                label: s.retry,
                variant: R9ButtonVariant.ghost,
                small: true,
                onPressed: () => ref.invalidate(accountAuthProvider),
              ),
            ],
          )
        else if (!loggedIn)
          _loggedOut(context, s, state)
        else
          _loggedIn(context, s, state!, sync, syncState, settings?.baseUrl),
      ],
    );
  }

  Widget _sourceSelector(
    BuildContext context,
    R9SettingsStrings s,
    CloudSyncSource source,
  ) {
    final busy =
        _switchingSource ||
        _davSaving ||
        _davTesting ||
        _s3Saving ||
        _s3Testing ||
        _syncing ||
        _clearing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Text(
            s.syncSourceTitle,
            style: R9Type.micro.copyWith(
              fontSize: 10.5,
              letterSpacing: 0.06,
              color: context.r9.muted,
            ),
          ),
        ),
        R9SettingsCard(
          children: [
            _SourceRow(
              icon: Icons.dns_outlined,
              title: s.sourceServerTitle,
              subtitle: s.sourceServerSubtitle,
              selected: source == CloudSyncSource.daysparkServer,
              enabled: !busy,
              onTap: () => _selectSource(CloudSyncSource.daysparkServer),
            ),
            _SourceRow(
              icon: Icons.folder_shared_outlined,
              title: s.sourceWebDavTitle,
              subtitle: s.sourceWebDavSubtitle,
              selected: source == CloudSyncSource.webdav,
              enabled: !busy,
              onTap: () => _selectSource(CloudSyncSource.webdav),
            ),
            _SourceRow(
              icon: Icons.cloud_upload_outlined,
              title: s.sourceS3Title,
              subtitle: s.sourceS3Subtitle,
              selected: source == CloudSyncSource.s3,
              enabled: !busy,
              divider: false,
              onTap: () => _selectSource(CloudSyncSource.s3),
            ),
          ],
        ),
        R9SettingsNote(s.syncSourceNote),
        R9SettingsNote(s.webDavScopeNote),
      ],
    );
  }

  Future<void> _selectSource(CloudSyncSource next) async {
    if (_confirmingSwitch ||
        _switchingSource ||
        _davSaving ||
        _davTesting ||
        _s3Saving ||
        _s3Testing ||
        _syncing ||
        _clearing) {
      return;
    }
    final current =
        ref.read(syncSettingsProvider).valueOrNull?.source ??
        CloudSyncSource.daysparkServer;
    if (current == next) return;
    // Switching migrates: the cursor, diff snapshots and validator are reset
    // and every local record is re-queued for the new destination. Ask first
    // whenever sync is already configured so the reset is expected.
    if (ref.read(syncConfiguredProvider)) {
      _confirmingSwitch = true;
      final bool confirmed;
      try {
        confirmed = await r9Confirm(
          context,
          title: context.r9s.switchSourceConfirmTitle,
          body: context.r9s.switchSourceConfirmBody,
          confirmLabel: context.r9s.switchSourceConfirmAction,
        );
      } finally {
        _confirmingSwitch = false;
      }
      if (!confirmed || !mounted) return;
    }
    setState(() {
      _switchingSource = true;
      _davError = null;
      _davNotice = null;
      _s3Error = null;
      _s3Notice = null;
      if (next == CloudSyncSource.webdav) _davSeeded = false;
      if (next == CloudSyncSource.s3) _s3Seeded = false;
    });
    try {
      await ref.read(cloudSyncControllerProvider).selectSource(next);
    } finally {
      if (mounted) setState(() => _switchingSource = false);
    }
  }

  Widget _webDav(
    BuildContext context,
    R9SettingsStrings s,
    SyncStatus sync,
    R9SyncState syncState,
    CloudWebDavConfig? config,
  ) {
    final busy = _davSaving || _davTesting || _syncing || _clearing;
    final statusText = _statusText(s, syncState);
    final failure = _webDavFailure(s, sync);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SettingsForm(
          children: [
            R9SettingsFormField(
              label: s.webDavAddress,
              controller: _davUrl,
              hint: s.webDavAddressHint,
              keyboardType: TextInputType.url,
            ),
            R9SettingsFormField(
              label: s.webDavPath,
              controller: _davPath,
              hint: s.webDavPathHint,
            ),
            R9SettingsFormField(
              label: s.webDavUsername,
              controller: _davUser,
              hint: s.webDavUsernameHint,
            ),
            R9SettingsFormField(
              label: s.webDavPassword,
              controller: _davSecret,
              hint: s.webDavPasswordHint,
              obscure: true,
            ),
            R9SettingsFormField(
              label: s.webDavPassphrase,
              controller: _davPassphrase,
              hint: s.webDavPassphraseHint,
              obscure: true,
            ),
            if (_davError != null) R9SettingsFormError(_davError!),
            if (_davNotice != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _davNotice!,
                  style: R9Type.meta.copyWith(color: context.r9.success),
                ),
              ),
            if (failure != null) R9SettingsFormError(failure),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            R9Button(
              label: s.webDavTestConnection,
              large: true,
              onPressed: busy ? null : _testWebDav,
            ),
            R9Button(
              label: s.save,
              large: true,
              onPressed: busy ? null : () => _saveWebDav(notify: true),
            ),
            R9Button(
              label: s.syncNow,
              icon: Icons.sync,
              variant: R9ButtonVariant.primary,
              large: true,
              onPressed: busy ? null : _syncWebDavNow,
            ),
            if (busy)
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.r9.primary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        R9SettingsCard(
          children: [
            R9Field(
              label: s.syncStatusLabel,
              value: statusText,
              mutedValue: true,
            ),
            R9Field(
              label: s.lastSyncLabel,
              value: sync.lastSyncAt == null
                  ? s.neverSynced
                  : s.shortDateTime(sync.lastSyncAt!.toLocal()),
              mutedValue: true,
            ),
            R9Field(
              label: s.webDavTarget,
              value: config?.documentUri.toString() ?? s.notSet,
              icon: Icons.link,
            ),
            R9Field(
              label: s.webDavEncryptionLabel,
              value: (config?.isEncrypted ?? false)
                  ? s.webDavEncryptionOn
                  : s.webDavEncryptionOff,
              icon: Icons.lock_outline,
              mutedValue: true,
            ),
          ],
        ),
        if (config != null) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: R9Button(
              label: s.webDavClear,
              variant: R9ButtonVariant.danger,
              onPressed: busy ? null : () => _clearWebDav(context, s),
            ),
          ),
        ],
        R9SettingsNote(s.webDavSecurityNote),
      ],
    );
  }

  CloudWebDavConfig? _buildValidatedWebDavConfig(R9SettingsStrings s) {
    final raw = _davUrl.text.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.host.isEmpty ||
        (!uri.isScheme('http') && !uri.isScheme('https'))) {
      setState(() {
        _davError = s.webDavInvalidAddress;
        _davNotice = null;
      });
      return null;
    }
    final path = _davPath.text.trim().isEmpty
        ? CloudWebDavConfig.defaultDocumentPath
        : _davPath.text.trim();
    if (!path.startsWith('/')) {
      setState(() {
        _davError = s.webDavInvalidPath;
        _davNotice = null;
      });
      return null;
    }
    final username = _davUser.text.trim();
    final passphrase = _davPassphrase.text;
    return CloudWebDavConfig(
      baseUrl: raw,
      documentPath: path,
      username: username.isEmpty ? null : username,
      password: _davSecret.text,
      passphrase: passphrase.isEmpty ? null : passphrase,
    );
  }

  Future<void> _testWebDav() async {
    if (_davTesting || _davSaving || _syncing || _clearing) return;
    final s = context.r9s;
    final config = _buildValidatedWebDavConfig(s);
    if (config == null) return;
    setState(() {
      _davTesting = true;
      _davError = null;
      _davNotice = null;
    });
    try {
      final probe = await ref
          .read(cloudSyncControllerProvider)
          .testWebDav(config);
      if (!mounted) return;
      setState(() {
        if (!probe.documentExists) {
          _davNotice = s.webDavTestOkEmpty;
        } else if (probe.documentEncrypted) {
          _davNotice = s.webDavTestOkEncrypted;
        } else {
          _davNotice = s.webDavTestOkPlain;
        }
      });
    } on CloudBackendException catch (error) {
      if (!mounted) return;
      setState(() => _davError = _webDavErrorMessage(s, '$error'));
    } catch (error) {
      debugPrint('settings: test WebDAV failed: $error');
      if (!mounted) return;
      setState(() => _davError = _webDavErrorMessage(s, '$error'));
    } finally {
      if (mounted) setState(() => _davTesting = false);
    }
  }

  Future<bool> _saveWebDav({
    required bool notify,
    bool ignoreSyncGuard = false,
  }) async {
    if (_davSaving || _davTesting || _clearing || (!ignoreSyncGuard && _syncing)) {
      return false;
    }
    final s = context.r9s;
    final config = _buildValidatedWebDavConfig(s);
    if (config == null) return false;
    setState(() {
      _davSaving = true;
      _davError = null;
      _davNotice = null;
    });
    try {
      await ref.read(cloudSyncControllerProvider).saveWebDav(config);
      if (notify && mounted) r9Toast(context, s.webDavSaved);
      return true;
    } catch (error) {
      debugPrint('settings: save WebDAV config failed: $error');
      if (mounted) setState(() => _davError = s.error);
      return false;
    } finally {
      if (mounted) setState(() => _davSaving = false);
    }
  }

  Future<void> _syncWebDavNow() async {
    if (_syncing || _davSaving || _davTesting || _clearing) return;
    final s = context.r9s;
    setState(() => _syncing = true);
    try {
      if (!await _saveWebDav(notify: false, ignoreSyncGuard: true)) return;
      final ok = await ref.read(cloudSyncControllerProvider).syncNow();
      if (!ok && mounted) {
        final failure = _webDavFailure(s, ref.read(cloudSyncStatusProvider));
        r9Toast(context, failure ?? s.error);
      }
    } catch (error) {
      debugPrint('settings: sync WebDAV failed: $error');
      if (mounted) {
        final message = _webDavErrorMessage(s, '$error');
        setState(() => _davError = message);
        r9Toast(context, message);
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _clearWebDav(
    BuildContext context,
    R9SettingsStrings s,
  ) async {
    if (_confirmingClear || _clearing || _syncing || _davSaving || _davTesting) {
      return;
    }
    _confirmingClear = true;
    final bool confirmed;
    try {
      confirmed = await r9Confirm(
        context,
        title: s.webDavClearTitle,
        body: s.webDavClearBody,
        confirmLabel: s.webDavClear,
        danger: true,
      );
    } finally {
      _confirmingClear = false;
    }
    if (!confirmed || !mounted) return;
    setState(() => _clearing = true);
    try {
      await ref.read(cloudSyncControllerProvider).clearWebDav();
      if (!mounted) return;
      setState(() {
        _davUrl.clear();
        _davPath.text = CloudWebDavConfig.defaultDocumentPath;
        _davUser.clear();
        _davSecret.clear();
        _davPassphrase.clear();
        _davError = null;
        _davNotice = null;
        _davSeeded = false;
      });
      if (context.mounted) r9Toast(context, s.webDavCleared);
    } catch (error) {
      debugPrint('settings: clear WebDAV config failed: $error');
      if (mounted) {
        setState(() => _davError = s.error);
        if (context.mounted) r9Toast(context, s.error);
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  String? _webDavFailure(R9SettingsStrings s, SyncStatus sync) {
    if (sync.phase != SyncPhase.error) return null;
    final error = sync.lastError;
    if (error == null) return null;
    return _webDavErrorMessage(s, error);
  }

  String _webDavErrorMessage(R9SettingsStrings s, String error) {
    if (error.contains('Remote document is encrypted')) {
      return s.webDavEncryptedNeedsSecret;
    }
    if (error.contains('CloudDecryptionException')) {
      return s.webDavDecryptFailed;
    }
    if (error.contains('ETag')) return s.webDavNoEtag;
    if (error.contains('MKCOL')) return s.webDavFolderFailed;
    if (error.contains('401') || error.contains('403')) {
      return s.webDavUnauthorized;
    }
    return s.webDavSyncFailed;
  }

  Widget _s3(
    BuildContext context,
    R9SettingsStrings s,
    SyncStatus sync,
    R9SyncState syncState,
    CloudS3Config? config,
  ) {
    final busy = _s3Saving || _s3Testing || _syncing || _clearing;
    final statusText = _statusText(s, syncState);
    final failure = _s3Failure(s, sync);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SettingsForm(
          children: [
            R9SettingsFormField(
              label: s.s3Endpoint,
              controller: _s3Endpoint,
              hint: s.s3EndpointHint,
              keyboardType: TextInputType.url,
            ),
            R9SettingsFormField(
              label: s.s3Region,
              controller: _s3Region,
              hint: s.s3RegionHint,
            ),
            R9SettingsFormField(
              label: s.s3Bucket,
              controller: _s3Bucket,
              hint: s.s3BucketHint,
            ),
            R9SettingsFormField(
              label: s.s3PathPrefix,
              controller: _s3Prefix,
              hint: s.s3PathPrefixHint,
            ),
            R9SettingsFormField(
              label: s.s3AccessKey,
              controller: _s3AccessKey,
              hint: s.s3AccessKeyHint,
            ),
            R9SettingsFormField(
              label: s.s3SecretKey,
              controller: _s3SecretKey,
              hint: s.s3SecretKeyHint,
              obscure: true,
            ),
            R9SettingsFormField(
              label: s.webDavPassphrase,
              controller: _s3Passphrase,
              hint: s.webDavPassphraseHint,
              obscure: true,
            ),
            R9SettingsToggleRow(
              label: s.s3ForcePathStyle,
              description: s.s3ForcePathStyleDesc,
              value: _s3ForcePathStyle,
              divider: false,
              onChanged: busy
                  ? null
                  : (value) => setState(() => _s3ForcePathStyle = value),
            ),
            if (_s3Error != null) R9SettingsFormError(_s3Error!),
            if (_s3Notice != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _s3Notice!,
                  style: R9Type.meta.copyWith(color: context.r9.success),
                ),
              ),
            if (failure != null) R9SettingsFormError(failure),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            R9Button(
              label: s.webDavTestConnection,
              large: true,
              onPressed: busy ? null : _testS3,
            ),
            R9Button(
              label: s.save,
              large: true,
              onPressed: busy ? null : () => _saveS3(notify: true),
            ),
            R9Button(
              label: s.syncNow,
              icon: Icons.sync,
              variant: R9ButtonVariant.primary,
              large: true,
              onPressed: busy ? null : _syncS3Now,
            ),
            if (busy)
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.r9.primary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        R9SettingsCard(
          children: [
            R9Field(
              label: s.syncStatusLabel,
              value: statusText,
              mutedValue: true,
            ),
            R9Field(
              label: s.lastSyncLabel,
              value: sync.lastSyncAt == null
                  ? s.neverSynced
                  : s.shortDateTime(sync.lastSyncAt!.toLocal()),
              mutedValue: true,
            ),
            R9Field(
              label: s.webDavTarget,
              value: config?.documentUri.toString() ?? s.notSet,
              icon: Icons.link,
            ),
            R9Field(
              label: s.webDavEncryptionLabel,
              value: (config?.isEncrypted ?? false)
                  ? s.webDavEncryptionOn
                  : s.webDavEncryptionOff,
              icon: Icons.lock_outline,
              mutedValue: true,
            ),
          ],
        ),
        if (config != null) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: R9Button(
              label: s.s3Clear,
              variant: R9ButtonVariant.danger,
              onPressed: busy ? null : () => _clearS3(context, s),
            ),
          ),
        ],
        R9SettingsNote(s.s3SecurityNote),
        R9SettingsNote(s.s3ConditionalNote),
      ],
    );
  }

  CloudS3Config? _buildValidatedS3Config(R9SettingsStrings s) {
    final raw = _s3Endpoint.text.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.host.isEmpty ||
        (!uri.isScheme('http') && !uri.isScheme('https'))) {
      setState(() {
        _s3Error = s.s3InvalidEndpoint;
        _s3Notice = null;
      });
      return null;
    }
    final bucket = _s3Bucket.text.trim();
    final accessKey = _s3AccessKey.text.trim();
    final secretKey = _s3SecretKey.text;
    if (bucket.isEmpty || accessKey.isEmpty || secretKey.isEmpty) {
      setState(() {
        _s3Error = s.s3MissingRequired;
        _s3Notice = null;
      });
      return null;
    }
    final region = _s3Region.text.trim();
    final passphrase = _s3Passphrase.text;
    return CloudS3Config(
      endpoint: raw,
      region: region.isEmpty ? CloudS3Config.defaultRegion : region,
      bucket: bucket,
      pathPrefix: _s3Prefix.text.trim(),
      accessKey: accessKey,
      secretKey: secretKey,
      passphrase: passphrase.isEmpty ? null : passphrase,
      forcePathStyle: _s3ForcePathStyle,
    );
  }

  Future<void> _testS3() async {
    if (_s3Testing || _s3Saving || _syncing || _clearing) return;
    final s = context.r9s;
    final config = _buildValidatedS3Config(s);
    if (config == null) return;
    setState(() {
      _s3Testing = true;
      _s3Error = null;
      _s3Notice = null;
    });
    try {
      final probe = await ref.read(cloudSyncControllerProvider).testS3(config);
      if (!mounted) return;
      setState(() {
        if (!probe.documentExists) {
          _s3Notice = s.webDavTestOkEmpty;
        } else if (probe.documentEncrypted) {
          _s3Notice = s.webDavTestOkEncrypted;
        } else {
          _s3Notice = s.webDavTestOkPlain;
        }
      });
    } on CloudBackendException catch (error) {
      if (!mounted) return;
      setState(() => _s3Error = _s3ErrorMessage(s, '$error'));
    } catch (error) {
      debugPrint('settings: test S3 failed: $error');
      if (!mounted) return;
      setState(() => _s3Error = _s3ErrorMessage(s, '$error'));
    } finally {
      if (mounted) setState(() => _s3Testing = false);
    }
  }

  Future<bool> _saveS3({
    required bool notify,
    bool ignoreSyncGuard = false,
  }) async {
    if (_s3Saving || _s3Testing || _clearing || (!ignoreSyncGuard && _syncing)) {
      return false;
    }
    final s = context.r9s;
    final config = _buildValidatedS3Config(s);
    if (config == null) return false;
    setState(() {
      _s3Saving = true;
      _s3Error = null;
      _s3Notice = null;
    });
    try {
      await ref.read(cloudSyncControllerProvider).saveS3(config);
      if (notify && mounted) r9Toast(context, s.s3Saved);
      return true;
    } catch (error) {
      debugPrint('settings: save S3 config failed: $error');
      if (mounted) setState(() => _s3Error = s.error);
      return false;
    } finally {
      if (mounted) setState(() => _s3Saving = false);
    }
  }

  Future<void> _syncS3Now() async {
    if (_syncing || _s3Saving || _s3Testing || _clearing) return;
    final s = context.r9s;
    setState(() => _syncing = true);
    try {
      if (!await _saveS3(notify: false, ignoreSyncGuard: true)) return;
      final ok = await ref.read(cloudSyncControllerProvider).syncNow();
      if (!ok && mounted) {
        final failure = _s3Failure(s, ref.read(cloudSyncStatusProvider));
        r9Toast(context, failure ?? s.error);
      }
    } catch (error) {
      debugPrint('settings: sync S3 failed: $error');
      if (mounted) {
        final message = _s3ErrorMessage(s, '$error');
        setState(() => _s3Error = message);
        r9Toast(context, message);
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _clearS3(BuildContext context, R9SettingsStrings s) async {
    if (_confirmingClear || _clearing || _syncing || _s3Saving || _s3Testing) {
      return;
    }
    _confirmingClear = true;
    final bool confirmed;
    try {
      confirmed = await r9Confirm(
        context,
        title: s.s3ClearTitle,
        body: s.s3ClearBody,
        confirmLabel: s.s3Clear,
        danger: true,
      );
    } finally {
      _confirmingClear = false;
    }
    if (!confirmed || !mounted) return;
    setState(() => _clearing = true);
    try {
      await ref.read(cloudSyncControllerProvider).clearS3();
      if (!mounted) return;
      setState(() {
        _s3Endpoint.clear();
        _s3Region.text = CloudS3Config.defaultRegion;
        _s3Bucket.clear();
        _s3Prefix.clear();
        _s3AccessKey.clear();
        _s3SecretKey.clear();
        _s3Passphrase.clear();
        _s3ForcePathStyle = true;
        _s3Error = null;
        _s3Notice = null;
        _s3Seeded = false;
      });
      if (context.mounted) r9Toast(context, s.s3Cleared);
    } catch (error) {
      debugPrint('settings: clear S3 config failed: $error');
      if (mounted) {
        setState(() => _s3Error = s.error);
        if (context.mounted) r9Toast(context, s.error);
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  String? _s3Failure(R9SettingsStrings s, SyncStatus sync) {
    if (sync.phase != SyncPhase.error) return null;
    final error = sync.lastError;
    if (error == null) return null;
    return _s3ErrorMessage(s, error);
  }

  String _s3ErrorMessage(R9SettingsStrings s, String error) {
    if (error.contains('Remote document is encrypted')) {
      return s.webDavEncryptedNeedsSecret;
    }
    if (error.contains('CloudDecryptionException')) {
      return s.webDavDecryptFailed;
    }
    if (error.contains('ETag')) return s.s3NoEtag;
    if (error.contains('404') || error.contains('not found')) {
      return s.s3BucketNotFound;
    }
    if (error.contains('401') || error.contains('403')) {
      return s.s3Unauthorized;
    }
    return s.webDavSyncFailed;
  }

  /// Probes the server URL currently typed in the form. Any valid change
  /// resets the previous answer so a stale "registration closed" never sticks
  /// to a different server; results from superseded URLs are ignored.
  void _onServerChanged() {
    if (_seedingServer) return;
    final raw = _server.text.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(raw);
    final valid =
        uri != null &&
        uri.host.isNotEmpty &&
        (uri.isScheme('http') || uri.isScheme('https'));
    if (!valid) {
      _probedServer = null;
      if (_openRegister != null && mounted) {
        setState(() => _openRegister = null);
      }
      return;
    }
    if (raw == _probedServer) return;
    _probedServer = raw;
    if (_openRegister != null && mounted) {
      setState(() => _openRegister = null);
    }
    ref.read(accountServerHealthProbeProvider)(raw).then((health) {
      if (!mounted || _probedServer != raw) return;
      if (health?.openRegister != _openRegister) {
        setState(() => _openRegister = health?.openRegister);
      }
    }, onError: (Object _) {
      if (!mounted || _probedServer != raw) return;
      if (_openRegister != null) setState(() => _openRegister = null);
    });
  }

  Widget _loggedOut(
    BuildContext context,
    R9SettingsStrings s,
    AccountAuthState? state,
  ) {
    final busy = state?.busy ?? false;
    final registrationClosed = _openRegister == false;
    final showClosedHint =
        registrationClosed &&
        state?.error != AccountAuthError.registrationDisabled;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SettingsForm(
          children: [
            R9SettingsFormField(
              label: s.serverUrl,
              controller: _server,
              hint: s.serverUrlHint,
              keyboardType: TextInputType.url,
            ),
            R9SettingsFormField(
              label: s.email,
              controller: _email,
              hint: s.emailHint,
              keyboardType: TextInputType.emailAddress,
            ),
            R9SettingsFormField(
              label: s.password,
              controller: _password,
              hint: s.passwordHint,
              obscure: true,
            ),
            if (state?.error != null)
              R9SettingsFormError(_errorText(s, state!.error!)),
            if (showClosedHint)
              R9SettingsFormError(
                s.registrationDisabled,
                key: const ValueKey('account:registration-disabled-note'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: R9Button(
                key: const ValueKey('account:register'),
                label: s.register,
                large: true,
                stretch: true,
                onPressed: busy || registrationClosed
                    ? null
                    : () => _submit(context, registering: true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: R9Button(
                label: s.login,
                variant: R9ButtonVariant.primary,
                large: true,
                stretch: true,
                onPressed: busy
                    ? null
                    : () => _submit(context, registering: false),
              ),
            ),
            if (busy) ...[
              const SizedBox(width: 12),
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.r9.primary,
                ),
              ),
            ],
          ],
        ),
        R9SettingsNote(s.localOnlyNote),
        R9SettingsNote(s.accountSignInNote),
      ],
    );
  }

  Widget _loggedIn(
    BuildContext context,
    R9SettingsStrings s,
    AccountAuthState state,
    SyncStatus sync,
    R9SyncState syncState,
    String? baseUrl,
  ) {
    final ds = context.r9;
    final server = baseUrl ?? s.notSet;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SettingsCard(
          children: [
            R9Field(
              label: s.email,
              value: state.email!,
              icon: Icons.person_outline,
            ),
            R9Field(
              label: s.serverLabel,
              value: server,
              icon: Icons.cloud_outlined,
              trailing: R9Button(
                label: s.changeServer,
                small: true,
                variant: R9ButtonVariant.ghost,
                onPressed: state.busy
                    ? null
                    : () => _changeServer(
                        context,
                        server == s.notSet ? '' : server,
                      ),
              ),
            ),
            R9Field(
              label: s.syncStatusLabel,
              value: _statusText(s, syncState),
              mutedValue: true,
            ),
            R9Field(
              label: s.lastSyncLabel,
              value: sync.lastSyncAt == null
                  ? s.neverSynced
                  : s.shortDateTime(sync.lastSyncAt!.toLocal()),
              mutedValue: true,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            R9Button(
              label: s.syncNow,
              icon: Icons.sync,
              onPressed: _syncing || state.busy
                  ? null
                  : () => _syncNow(context, s),
            ),
            const SizedBox(width: 8),
            R9Button(
              label: s.devices,
              onPressed: () => _showDevices(context, s),
            ),
            if (_syncing) ...[
              const SizedBox(width: 10),
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: ds.primary,
                ),
              ),
            ],
          ],
        ),
        if (sync.lastFailure == SyncFailure.authRequired) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: R9Button(
              label: s.signInAgain,
              variant: R9ButtonVariant.primary,
              onPressed: state.busy ? null : () => _reauthenticate(context, s),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            label: s.logout,
            variant: R9ButtonVariant.danger,
            onPressed: state.busy ? null : () => _logout(context, s),
          ),
        ),
        R9SettingsNote(s.confirmLogoutBody),
        Text(
          s.localOnlyNote,
          style: R9Type.micro.copyWith(color: ds.muted, height: 1.6),
        ),
        R9SettingsNote(s.accountSignInNote),
      ],
    );
  }

  Future<void> _submit(
    BuildContext context, {
    required bool registering,
  }) async {
    final notifier = ref.read(accountAuthProvider.notifier);
    final server = _server.text;
    final email = _email.text;
    final password = _password.text;
    if (registering) {
      await notifier.register(
        serverUrl: server,
        email: email,
        password: password,
      );
    } else {
      await notifier.login(serverUrl: server, email: email, password: password);
    }
    final state = ref.read(accountAuthProvider).valueOrNull;
    if (state?.email != null) _password.clear();
  }

  Future<void> _syncNow(BuildContext context, R9SettingsStrings s) async {
    if (_syncing) return;
    final engine = ref.read(syncEngineProvider);
    if (engine == null) {
      r9Toast(context, s.error);
      return;
    }
    setState(() => _syncing = true);
    try {
      await engine.requestRound();
    } catch (error) {
      debugPrint('settings: server sync failed: $error');
      if (context.mounted) r9Toast(context, s.error);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _logout(BuildContext context, R9SettingsStrings s) async {
    final confirmed = await r9Confirm(
      context,
      title: s.confirmLogoutTitle,
      body: s.confirmLogoutBody,
      confirmLabel: s.logout,
      danger: true,
    );
    if (!confirmed) return;
    await ref.read(accountAuthProvider.notifier).logout();
  }

  Future<void> _reauthenticate(
    BuildContext context,
    R9SettingsStrings s,
  ) async {
    final confirmed = await r9Confirm(
      context,
      title: s.signInAgain,
      body: s.reauthBody,
      confirmLabel: s.signInAgain,
    );
    if (!confirmed) return;
    await ref.read(accountAuthProvider.notifier).logout();
  }

  Future<void> _changeServer(BuildContext context, String current) async {
    final s = context.r9s;
    final url = await showR9SettingsSheet<String>(
      context,
      title: s.changeServerTitle,
      children: [_ServerEditor(initial: current)],
    );
    if (url == null || !mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await PrefsSyncConfigStore(prefs).save(SyncConfig(baseUrl: url));
      ref.invalidate(syncSettingsProvider);
      ref.invalidate(syncEngineProvider);
      await ref.read(accountAuthProvider.notifier).logout();
      if (!context.mounted) return;
      _seedingServer = true;
      _server.text = url;
      _seedingServer = false;
      _seeded = true;
      _onServerChanged();
      r9Toast(context, s.changeServerBody);
    } catch (error) {
      debugPrint('settings: change server failed: $error');
      if (context.mounted) r9Toast(context, s.error);
    }
  }

  void _showDevices(BuildContext context, R9SettingsStrings s) {
    showR9SettingsSheet<void>(
      context,
      title: s.devices,
      children: [
        Consumer(
          builder: (ctx, ref, _) {
            final devices = ref.watch(connectedDevicesProvider);
            return devices.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, stack) => Row(
                children: [
                  Expanded(
                    child: Text(
                      s.devicesLoadFailed,
                      style: R9Type.body.copyWith(color: ctx.r9.danger),
                    ),
                  ),
                  R9Button(
                    label: s.retry,
                    variant: R9ButtonVariant.ghost,
                    small: true,
                    onPressed: () => ref.invalidate(connectedDevicesProvider),
                  ),
                ],
              ),
              data: (list) {
                if (list.isEmpty) {
                  return R9SettingsNote(s.devicesEmpty);
                }
                return R9SettingsCard(
                  children: [
                    for (var i = 0; i < list.length; i++)
                      R9Field(
                        label: list[i].name ?? s.deviceUnknown,
                        value: s.deviceLastSeen(
                          s.shortDateTime(list[i].lastSeen.toLocal()),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ],
      footer: [
        R9Button(
          label: s.ok,
          variant: R9ButtonVariant.primary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  String _statusText(R9SettingsStrings s, R9SyncState state) {
    return switch (state) {
      R9SyncState.localOnly => s.syncNotSynced,
      R9SyncState.syncing => s.syncSyncing,
      R9SyncState.synced => s.syncSynced,
      R9SyncState.waiting => s.syncNotSynced,
      R9SyncState.offline => s.syncOfflinePending,
      R9SyncState.authRequired => s.syncActionRequired,
      R9SyncState.rejected => s.syncActionRejected,
      R9SyncState.failed => s.syncPhaseError,
    };
  }

  String _errorText(R9SettingsStrings s, AccountAuthError error) {
    return switch (error) {
      AccountAuthError.invalidUrl => s.invalidUrl,
      AccountAuthError.invalidEmail => s.invalidEmail,
      AccountAuthError.passwordRequired => s.passwordRequired,
      AccountAuthError.passwordTooShort => s.passwordTooShort,
      AccountAuthError.emailExists => s.emailExists,
      AccountAuthError.invalidCredentials => s.invalidCredentials,
      AccountAuthError.registrationDisabled => s.registrationDisabled,
      AccountAuthError.rateLimited => s.rateLimitedError,
      AccountAuthError.serverError => s.serverError,
      AccountAuthError.failed => s.authFailed,
    };
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.divider = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return InkWell(
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          border: divider
              ? Border(bottom: BorderSide(color: ds.line))
              : null,
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: selected ? ds.primary : ds.muted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: R9Type.body.copyWith(
                      color: ds.ink,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: R9Type.micro.copyWith(color: ds.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 18,
              color: selected ? ds.primary : ds.faint,
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerEditor extends StatefulWidget {
  const _ServerEditor({required this.initial});

  final String initial;

  @override
  State<_ServerEditor> createState() => _ServerEditorState();
}

class _ServerEditorState extends State<_ServerEditor> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _apply() {
    final s = context.r9s;
    final raw = _controller.text.trim();
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.host.isEmpty ||
        (!uri.isScheme('http') && !uri.isScheme('https'))) {
      setState(() => _error = s.invalidUrl);
      return;
    }
    Navigator.of(context).pop(raw.replaceAll(RegExp(r'/+$'), ''));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.r9s;
    final ds = context.r9;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SettingsTextField(
          label: s.serverUrl,
          controller: _controller,
          hint: s.serverUrlHint,
          keyboardType: TextInputType.url,
          autofocus: true,
          onSubmitted: (_) => _apply(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: R9Type.meta.copyWith(color: ds.danger)),
        ],
        R9SettingsNote(s.changeServerBody),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            R9Button(
              label: s.cancel,
              variant: R9ButtonVariant.ghost,
              onPressed: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 8),
            R9Button(
              label: s.save,
              variant: R9ButtonVariant.primary,
              onPressed: _apply,
            ),
          ],
        ),
      ],
    );
  }
}
