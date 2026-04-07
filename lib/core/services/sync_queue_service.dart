import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'native_channel_service.dart';
import 'operational_event_service.dart';
import 'pinned_http_client.dart';

typedef SyncNetworkSender = Future<bool> Function(Uri endpoint, List<SyncQueueItem> batch);
typedef SyncOnlineProbe = Future<bool> Function();

class _SyncAuthSession {
  const _SyncAuthSession({
    required this.submitToken,
    required this.expiresAtUtc,
  });

  final String submitToken;
  final DateTime expiresAtUtc;
}

class _SyncTransportConfig {
  const _SyncTransportConfig({
    required this.endpoint,
    required this.authSessionEndpoint,
    required this.allowedHosts,
    required this.pins,
  });

  final Uri endpoint;
  final Uri authSessionEndpoint;
  final Set<String> allowedHosts;
  final Set<String> pins;
}

class SyncQueueService {
  SyncQueueService._();

  static final SyncQueueService instance = SyncQueueService._();

  static const _queueKey = 'sync_queue_items';
  static const _endpointKey = 'sync_endpoint';
  static const _syncClientIdKey = 'sync_client_id_v1';
  static const _lastSyncedAtKey = 'sync_last_synced_at';
  static const _lastErrorKey = 'sync_last_error';
  static const _queueEncryptionKeySecureStorageKey =
      'sync_queue_encryption_key_v1';

  static const _syncEndpoint = String.fromEnvironment(
    'SYNC_ENDPOINT',
    defaultValue: '',
  );
  static const _syncAuthSessionEndpoint = String.fromEnvironment(
    'SYNC_AUTH_SESSION_ENDPOINT',
    defaultValue: '',
  );
  static const _syncTlsPins = String.fromEnvironment(
    'SYNC_TLS_PINS',
    defaultValue: '',
  );
  static const _syncAllowedEndpoints = String.fromEnvironment(
    'SYNC_ALLOWED_ENDPOINTS',
    defaultValue: '',
  );
  static const _syncFlowVersion = '1';
  static const _requestTimeout = Duration(seconds: 16);
  static const _maxBatchSize = 25;
  static const _maxServerSessionTtl = Duration(minutes: 8);
  static const _minServerSessionTtl = Duration(seconds: 10);
  static const _maxServerRetryAfter = Duration(minutes: 30);

  static const _encryptedQueueVersion = 2;
  static const _encryptedQueueNonceBytes = 12;
  static const _encryptedQueueKeyBytes = 32;

  static const _maxPayloadDepth = 5;
  static const _maxPayloadKeys = 80;
  static const _maxPayloadListItems = 80;
  static const _maxGenericStringLength = 2048;
  static const _maxContentStringLength = 50000;
  static const _maxBinaryFieldLength = 1024;

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static final AesGcm _queueCipher = AesGcm.with256bits();
  static final Random _secureRandom = Random.secure();

  static final RegExp _secretKeyPattern = RegExp(
    r'(token|authorization|password|secret|bearer|api[_-]?key)',
    caseSensitive: false,
  );
  static final RegExp _binaryKeyPattern = RegExp(
    r'(base64|bytes|blob|image|photo|screenshot)',
    caseSensitive: false,
  );
  static final RegExp _contentKeyPattern = RegExp(
    r'(content|text|description|question|answer|note)',
    caseSensitive: false,
  );

  Duration _debounceWindow = const Duration(seconds: 4);
  Timer? _debounceTimer;
  bool _isSyncing = false;

  SyncNetworkSender? _networkSender;
  SyncOnlineProbe? _onlineProbe;

  String? _lastSendFailureMessage;
  List<int>? _cachedQueueEncryptionKey;
  bool _queueEncryptionAvailabilityLogged = false;
  Set<Uri>? _debugTrustedEndpointAllowlist;

  Future<void> initialize() async {
    await _loadQueue();
  }

  Future<void> setSyncEndpoint(String? endpoint) async {
    final prefs = await SharedPreferences.getInstance();
    final value = endpoint?.trim() ?? '';
    if (value.isEmpty) {
      await prefs.remove(_endpointKey);
      return;
    }

    final normalized = _parseTrustedEndpoint(value);
    if (normalized == null) {
      throw StateError('SYNC_ENDPOINT_NOT_ALLOWED');
    }

    await prefs.setString(_endpointKey, normalized.toString());
  }

  Future<String?> getSyncEndpoint() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = (prefs.getString(_endpointKey) ?? '').trim();
    if (stored.isNotEmpty) {
      final normalized = _parseTrustedEndpoint(stored);
      if (normalized != null) {
        return normalized.toString();
      }
      await prefs.remove(_endpointKey);
      await OperationalEventService.logEvent('sync_endpoint_override_rejected');
    }

    final fallback = _parseTrustedEndpoint(_syncEndpoint);
    return fallback?.toString();
  }

  Future<void> enqueueChange({
    required String entityType,
    required String action,
    required Map<String, dynamic> payload,
  }) async {
    final queue = await _loadQueue();
    final sanitizedPayload = _sanitizePayload(
      payload,
      parentKey: 'payload',
      depth: 0,
    );

    final item = SyncQueueItem(
      id: '${DateTime.now().microsecondsSinceEpoch}_${queue.length}',
      entityType: entityType,
      action: action,
      payload: sanitizedPayload,
      createdAt: DateTime.now(),
    );

    queue.add(item);
    await _saveQueue(queue);
    _scheduleFlush();
  }

  Future<SyncStatusModel> getStatus() async {
    final queue = await _loadQueue();
    final prefs = await SharedPreferences.getInstance();
    final endpointRaw = await getSyncEndpoint();
    final endpoint = endpointRaw == null ? null : Uri.tryParse(endpointRaw);
    final secureTransportReady = endpoint != null &&
      (_networkSender != null ||
        _resolveTransportConfig(endpoint, recordFailureMessage: false) !=
          null);
    final isOnline = await _probeOnline();
    final lastSyncedRaw = prefs.getString(_lastSyncedAtKey);
    final lastSyncedAt =
        lastSyncedRaw == null || lastSyncedRaw.isEmpty ? null : DateTime.tryParse(lastSyncedRaw);

    return SyncStatusModel(
      pendingCount: queue.length,
      isOnline: isOnline,
      isSyncEnabled: secureTransportReady,
      isSyncing: _isSyncing,
      lastSyncedAt: lastSyncedAt,
      lastError: prefs.getString(_lastErrorKey),
    );
  }

  Future<SyncStatusModel> flushPending({bool force = false}) async {
    if (_isSyncing) {
      return getStatus();
    }

    final endpointRaw = await getSyncEndpoint();
    if (endpointRaw == null || endpointRaw.isEmpty) {
      await _setLastError('Sync endpoint is not configured.');
      return getStatus();
    }

    final endpoint = Uri.tryParse(endpointRaw);
    if (endpoint == null) {
      await _setLastError('Invalid sync endpoint URI.');
      return getStatus();
    }

    if (_networkSender == null &&
        _resolveTransportConfig(endpoint, recordFailureMessage: true) == null) {
      await _setLastError(
        _lastSendFailureMessage ??
            'Sync security configuration is incomplete. Requests are blocked.',
      );
      return getStatus();
    }

    final online = await _probeOnline();
    if (!online && !force) {
      return getStatus();
    }

    _isSyncing = true;
    try {
      var queue = await _loadQueue();
      if (queue.isEmpty) {
        await _setLastError(null);
        await _setLastSyncedAt(DateTime.now());
        return getStatus();
      }

      queue = _compactQueue(queue);
      await _saveQueue(queue);

      while (queue.isNotEmpty) {
        final batch = queue.take(_maxBatchSize).toList(growable: false);
        final success = await (_networkSender ?? _defaultSender)(endpoint, batch);
        if (!success) {
          final failed = [
            ...batch.map((e) => e.copyWith(retryCount: e.retryCount + 1)),
            ...queue.skip(batch.length),
          ];
          await _saveQueue(failed);
          await _setLastError(
            _lastSendFailureMessage ??
                'Sync request failed. Will retry automatically.',
          );
          return getStatus();
        }

        _lastSendFailureMessage = null;
        queue = queue.skip(batch.length).toList(growable: false);
        await _saveQueue(queue);
      }

      await _setLastSyncedAt(DateTime.now());
      await _setLastError(null);
      return getStatus();
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> clearQueueForTesting() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_queueKey);
    await prefs.remove(_lastErrorKey);
    await prefs.remove(_lastSyncedAtKey);
    _lastSendFailureMessage = null;
    _cachedQueueEncryptionKey = null;
    _queueEncryptionAvailabilityLogged = false;
    _debugTrustedEndpointAllowlist = null;
    unawaited(
      _secureStorage
          .delete(key: _queueEncryptionKeySecureStorageKey)
          .catchError((Object _) => null),
    );
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void setTestingHooks({
    SyncOnlineProbe? onlineProbe,
    SyncNetworkSender? networkSender,
    Duration? debounceWindow,
    Iterable<String>? trustedEndpointAllowlist,
  }) {
    _onlineProbe = onlineProbe;
    _networkSender = networkSender;
    if (debounceWindow != null) {
      _debounceWindow = debounceWindow;
    }

    if (trustedEndpointAllowlist != null) {
      final parsed = <Uri>{};
      for (final candidate in trustedEndpointAllowlist) {
        final normalized = _parseStrictHttpsUri(candidate);
        if (normalized != null) {
          parsed.add(normalized);
        }
      }
      _debugTrustedEndpointAllowlist = parsed;
    }
  }

  void _scheduleFlush() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceWindow, () {
      unawaited(flushPending());
    });
  }

  Future<List<SyncQueueItem>> _loadQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_queueKey);
    if (raw == null || raw.isEmpty) {
      return <SyncQueueItem>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => SyncQueueItem.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList(growable: true);
      }

      if (decoded is Map) {
        final map = Map<String, Object?>.from(decoded);
        final version = (map['v'] as num?)?.toInt() ?? 0;
        if (version != _encryptedQueueVersion) {
          return <SyncQueueItem>[];
        }

        final decryptedJson = await _decryptQueueEnvelope(map);
        if (decryptedJson == null || decryptedJson.isEmpty) {
          return <SyncQueueItem>[];
        }

        final decryptedDecoded = jsonDecode(decryptedJson);
        if (decryptedDecoded is! List) {
          return <SyncQueueItem>[];
        }

        return decryptedDecoded
            .map(
              (e) => SyncQueueItem.fromMap(Map<String, dynamic>.from(e as Map)),
            )
            .toList(growable: true);
      }

      return <SyncQueueItem>[];
    } catch (_) {
      return <SyncQueueItem>[];
    }
  }

  Future<void> _saveQueue(List<SyncQueueItem> queue) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(queue.map((e) => e.toMap()).toList(growable: false));

    final encryptionKey = await _loadOrCreateQueueEncryptionKey();
    if (encryptionKey == null) {
      await prefs.setString(_queueKey, encoded);
      await _logQueueEncryptionUnavailableOnce();
      return;
    }

    final envelope = await _encryptQueuePayload(
      encoded,
      encryptionKey: encryptionKey,
    );
    await prefs.setString(_queueKey, envelope);
  }

  List<SyncQueueItem> _compactQueue(List<SyncQueueItem> queue) {
    final reduced = <String, SyncQueueItem>{};
    final passthrough = <SyncQueueItem>[];

    for (final item in queue) {
      final entityId = item.entityId;
      if (entityId == null || entityId.isEmpty) {
        passthrough.add(item);
        continue;
      }

      final key = '${item.entityType}:$entityId';
      final existing = reduced[key];
      if (existing == null) {
        reduced[key] = item;
        continue;
      }

      if (item.action == 'delete') {
        reduced[key] = item;
        continue;
      }

      if (existing.action == 'delete') {
        continue;
      }

      if (item.createdAt.isAfter(existing.createdAt)) {
        reduced[key] = item;
      }
    }

    final merged = <SyncQueueItem>[...passthrough, ...reduced.values];
    merged.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return merged;
  }

  Future<bool> _probeOnline() async {
    if (_onlineProbe != null) {
      return _onlineProbe!();
    }

    final connectivity = await Connectivity().checkConnectivity();
    if (connectivity.contains(ConnectivityResult.none)) {
      return false;
    }
    return true;
  }

  Future<bool> _defaultSender(Uri endpoint, List<SyncQueueItem> batch) async {
    _lastSendFailureMessage = null;

    final transport = _resolveTransportConfig(
      endpoint,
      recordFailureMessage: true,
    );
    if (transport == null) {
      return false;
    }

    final nowUtc = DateTime.now().toUtc();
    final requestId = _generateOpaqueId(prefix: 'sync');
    final batchNonce = _generateOpaqueId(prefix: 'batch');
    final clientId = await _getOrCreateSyncClientId();
    final events = batch
        .map((item) => _eventPayloadForTransport(item))
        .toList(growable: false);
    final batchHash = await _sha256Hex(jsonEncode(events));

    final client = PinnedHttpClient(
      allowedHosts: transport.allowedHosts,
      sha256Pins: transport.pins,
      connectTimeout: _requestTimeout,
    );

    try {
      final authSession = await _requestAuthSession(
        client: client,
        transport: transport,
        requestId: requestId,
        clientId: clientId,
        nowUtc: nowUtc,
        batchHash: batchHash,
        batch: batch,
      );
      if (authSession == null) {
        if (_lastSendFailureMessage == null) {
          _lastSendFailureMessage =
              'Sync authorization session was rejected. Will retry automatically.';
        }
        return false;
      }

      if (authSession.expiresAtUtc
          .isBefore(DateTime.now().toUtc().add(const Duration(seconds: 5)))) {
        _lastSendFailureMessage =
            'Sync authorization session expired before submit. Will retry automatically.';
        await OperationalEventService.logEvent('sync_session_expired_before_send');
        return false;
      }

      final requestBody = <String, Object?>{
        'request_id': requestId,
        'flow_version': _syncFlowVersion,
        'client_id': clientId,
        'sent_at_utc': nowUtc.toIso8601String(),
        'batch_nonce': batchNonce,
        'batch_hash': batchHash,
        'event_count': events.length,
        'events': events,
      };

      final submitResponse = await client
          .post(
            transport.endpoint,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'SyncSession ${authSession.submitToken}',
              'X-LockIn-Flow-Version': _syncFlowVersion,
              'X-LockIn-Request-Id': requestId,
            },
            body: jsonEncode(requestBody),
          )
          .timeout(_requestTimeout);

      if (submitResponse.statusCode == HttpStatus.tooManyRequests) {
        final retryAfter =
            _parseRetryAfter(submitResponse.headers['retry-after'], nowUtc) ??
            const Duration(minutes: 5);
        _lastSendFailureMessage =
            'Sync is rate limited. Retry in ${_formatRetryAfter(retryAfter)}.';
        return false;
      }

      if (submitResponse.statusCode < 200 || submitResponse.statusCode >= 300) {
        await OperationalEventService.logEvent(
          'sync_submit_rejected',
          fields: {'status_code': submitResponse.statusCode},
        );
        _lastSendFailureMessage =
            'Sync server rejected the request. Will retry automatically.';
        return false;
      }

      return true;
    } on PinnedTransportException {
      await OperationalEventService.logEvent('sync_transport_pinning_failed');
      _lastSendFailureMessage =
          'Sync transport trust check failed. Will retry automatically.';
      return false;
    } on TimeoutException {
      _lastSendFailureMessage = 'Sync request timed out. Will retry automatically.';
      return false;
    } catch (_) {
      _lastSendFailureMessage = 'Sync request failed. Will retry automatically.';
      return false;
    } finally {
      client.close();
    }
  }

  Future<_SyncAuthSession?> _requestAuthSession({
    required http.Client client,
    required _SyncTransportConfig transport,
    required String requestId,
    required String clientId,
    required DateTime nowUtc,
    required String batchHash,
    required List<SyncQueueItem> batch,
  }) async {
    final payload = await _buildAuthSessionPayload(
      requestId: requestId,
      clientId: clientId,
      nowUtc: nowUtc,
      batchHash: batchHash,
      batch: batch,
    );

    final response = await client
        .post(
          transport.authSessionEndpoint,
          headers: {
            'Content-Type': 'application/json',
            'X-LockIn-Flow-Version': _syncFlowVersion,
            'X-LockIn-Request-Id': requestId,
          },
          body: jsonEncode(payload),
        )
        .timeout(_requestTimeout);

    if (response.statusCode == HttpStatus.tooManyRequests) {
      final retryAfter =
          _parseRetryAfter(response.headers['retry-after'], nowUtc) ??
          const Duration(minutes: 5);
      _lastSendFailureMessage =
          'Sync auth is rate limited. Retry in ${_formatRetryAfter(retryAfter)}.';
      return null;
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      await OperationalEventService.logEvent(
        'sync_session_rejected',
        fields: {'status_code': response.statusCode},
      );
      return null;
    }

    final body = response.body.trim();
    if (body.isEmpty) {
      await OperationalEventService.logEvent('sync_session_payload_invalid');
      return null;
    }

    final decoded = jsonDecode(body);
    if (decoded is! Map) {
      await OperationalEventService.logEvent('sync_session_payload_invalid');
      return null;
    }

    final map = Map<String, Object?>.from(decoded);
    final submitToken = (map['submit_token'] ?? map['token'] ?? '')
        .toString()
        .trim();
    if (submitToken.isEmpty || submitToken.length > 4096) {
      await OperationalEventService.logEvent('sync_session_token_invalid');
      return null;
    }

    final expiresAtUtc = _parseUtc(map['expires_at_utc']?.toString());
    if (expiresAtUtc == null) {
      await OperationalEventService.logEvent('sync_session_expiry_missing');
      return null;
    }

    final ttl = expiresAtUtc.difference(nowUtc);
    if (ttl < _minServerSessionTtl || ttl > _maxServerSessionTtl) {
      await OperationalEventService.logEvent('sync_session_ttl_invalid');
      return null;
    }

    return _SyncAuthSession(
      submitToken: submitToken,
      expiresAtUtc: expiresAtUtc,
    );
  }

  Future<Map<String, Object?>> _buildAuthSessionPayload({
    required String requestId,
    required String clientId,
    required DateTime nowUtc,
    required String batchHash,
    required List<SyncQueueItem> batch,
  }) async {
    final payload = <String, Object?>{
      'request_id': requestId,
      'requested_at_utc': nowUtc.toIso8601String(),
      'purpose': 'sync_batch_submission',
      'client_id': clientId,
      'platform': Platform.operatingSystem,
      'flow_version': _syncFlowVersion,
      'client_nonce': _generateOpaqueId(prefix: 'sync-auth'),
      'batch_hash': batchHash,
      'batch_size': batch.length,
      'event_ids': batch.map((item) => item.id).toList(growable: false),
    };

    final securityPosture = await _buildSyncSecurityPosture();
    if (securityPosture.isNotEmpty) {
      payload['security_posture'] = securityPosture;
    }

    final playIntegrity = await _buildPlayIntegrityProof();
    if (playIntegrity != null) {
      payload['play_integrity'] = playIntegrity;
    }

    return payload;
  }

  Future<Map<String, Object?>> _buildSyncSecurityPosture() async {
    try {
      final posture = await NativeChannelService.getBillingSecurityPosture();
      return <String, Object?>{
        'store_installer_trusted': posture['storeInstallerTrusted'] == true,
        'signing_cert_trusted': posture['signingCertTrusted'] == true,
        'app_debuggable': posture['appDebuggable'] == true,
        'adb_enabled': posture['adbEnabled'] == true,
        'developer_options_enabled': posture['developerOptionsEnabled'] == true,
        'emulator_likely': posture['emulatorLikely'] == true,
        'root_likely': posture['rootLikely'] == true,
        'hook_framework_likely': posture['hookFrameworkLikely'] == true,
        'test_keys_likely': posture['testKeysLikely'] == true,
        'device_binding_hash': '${posture['deviceBindingHash'] ?? ''}',
      };
    } catch (_) {
      return const <String, Object?>{};
    }
  }

  Future<Map<String, Object?>?> _buildPlayIntegrityProof() async {
    int? cloudProjectNumber;
    try {
      final runtimeConfig = await NativeChannelService.getMonetizationRuntimeConfig();
      cloudProjectNumber = _readPositiveInt(
        runtimeConfig['playIntegrityCloudProjectNumber'],
      );
    } catch (_) {
      cloudProjectNumber = null;
    }

    if (cloudProjectNumber == null) {
      return null;
    }

    final nonce = _generateOpaqueId(prefix: 'sync-pi');
    try {
      final token = await NativeChannelService.requestPlayIntegrityToken(
        nonce: nonce,
        cloudProjectNumber: cloudProjectNumber,
      );
      if (token == null || token.trim().isEmpty) {
        return null;
      }
      return <String, Object?>{
        'nonce': nonce,
        'token': token.trim(),
      };
    } catch (_) {
      return null;
    }
  }

  _SyncTransportConfig? _resolveTransportConfig(
    Uri endpoint, {
    required bool recordFailureMessage,
  }) {
    final normalizedEndpoint = _parseTrustedEndpoint(endpoint.toString());
    if (normalizedEndpoint == null) {
      if (recordFailureMessage) {
        _lastSendFailureMessage =
            'Sync endpoint is not in the trusted allowlist.';
      }
      return null;
    }

    final authSessionUri = _resolveAuthSessionUri(normalizedEndpoint);
    if (!_isValidHttpsUri(authSessionUri)) {
      if (recordFailureMessage) {
        _lastSendFailureMessage =
            'Sync auth session endpoint is invalid or insecure.';
      }
      return null;
    }

    if (authSessionUri.host.toLowerCase() != normalizedEndpoint.host.toLowerCase()) {
      if (recordFailureMessage) {
        _lastSendFailureMessage =
            'Sync auth session host does not match sync endpoint host.';
      }
      return null;
    }

    final pins = PinnedHttpClient.parseSha256Pins(_syncTlsPins);
    if (pins.isEmpty) {
      if (recordFailureMessage) {
        _lastSendFailureMessage =
            'Sync TLS pins are not configured. Secure sync is blocked.';
      }
      return null;
    }

    return _SyncTransportConfig(
      endpoint: normalizedEndpoint,
      authSessionEndpoint: authSessionUri,
      allowedHosts: <String>{
        normalizedEndpoint.host.toLowerCase(),
        authSessionUri.host.toLowerCase(),
      },
      pins: pins,
    );
  }

  Uri _resolveAuthSessionUri(Uri syncUri) {
    final explicit = _syncAuthSessionEndpoint.trim();
    if (explicit.isNotEmpty) {
      final parsed = _parseStrictHttpsUri(explicit);
      if (parsed != null) {
        return parsed;
      }
    }

    final lowerPath = syncUri.path.toLowerCase();
    if (lowerPath.endsWith('/events')) {
      final basePath = syncUri.path.substring(0, syncUri.path.length - '/events'.length);
      final normalizedBase = basePath.isEmpty ? '/' : basePath;
      final nextPath = normalizedBase.endsWith('/')
          ? '${normalizedBase}session'
          : '$normalizedBase/session';
      return syncUri.replace(path: nextPath, query: null, fragment: null);
    }

    final path = syncUri.path.endsWith('/')
        ? '${syncUri.path}session'
        : '${syncUri.path}/session';
    return syncUri.replace(path: path, query: null, fragment: null);
  }

  Uri? _parseTrustedEndpoint(String rawValue) {
    final candidate = _parseStrictHttpsUri(rawValue);
    if (candidate == null) {
      return null;
    }

    final allowlist = _trustedEndpointAllowlist();
    if (allowlist.isEmpty) {
      return null;
    }

    final isAllowed = allowlist.any((allowed) => _sameEndpoint(allowed, candidate));
    if (!isAllowed) {
      return null;
    }
    return candidate;
  }

  Set<Uri> _trustedEndpointAllowlist() {
    final values = <String>{};
    final primary = _syncEndpoint.trim();
    if (primary.isNotEmpty) {
      values.add(primary);
    }

    for (final token in _syncAllowedEndpoints.split(RegExp(r'[\s,;]+'))) {
      final value = token.trim();
      if (value.isNotEmpty) {
        values.add(value);
      }
    }

    final out = <Uri>{};
    for (final value in values) {
      final parsed = _parseStrictHttpsUri(value);
      if (parsed != null) {
        out.add(parsed);
      }
    }

    if (!kReleaseMode && _debugTrustedEndpointAllowlist != null) {
      out.addAll(_debugTrustedEndpointAllowlist!);
    }

    return out;
  }

  Uri? _parseStrictHttpsUri(String rawValue) {
    final value = rawValue.trim();
    if (value.isEmpty) {
      return null;
    }
    final parsed = Uri.tryParse(value);
    if (!_isValidHttpsUri(parsed)) {
      return null;
    }
    if (parsed!.userInfo.trim().isNotEmpty) {
      return null;
    }
    if (parsed.query.trim().isNotEmpty || parsed.fragment.trim().isNotEmpty) {
      return null;
    }

    final host = parsed.host.trim().toLowerCase();
    if (_isProhibitedSyncHost(host)) {
      return null;
    }

    final path = parsed.path.isEmpty ? '/' : parsed.path;
    if (parsed.hasPort && parsed.port != 443) {
      return Uri(
        scheme: 'https',
        host: host,
        port: parsed.port,
        path: path,
      );
    }
    return Uri(
      scheme: 'https',
      host: host,
      path: path,
    );
  }

  bool _sameEndpoint(Uri left, Uri right) {
    final leftPort = left.hasPort ? left.port : 443;
    final rightPort = right.hasPort ? right.port : 443;
    final leftPath = left.path.isEmpty ? '/' : left.path;
    final rightPath = right.path.isEmpty ? '/' : right.path;
    return left.scheme.toLowerCase() == right.scheme.toLowerCase() &&
        left.host.toLowerCase() == right.host.toLowerCase() &&
        leftPort == rightPort &&
        leftPath == rightPath;
  }

  bool _isValidHttpsUri(Uri? uri) {
    if (uri == null) {
      return false;
    }
    return uri.scheme.toLowerCase() == 'https' && uri.host.trim().isNotEmpty;
  }

  bool _isProhibitedSyncHost(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) {
      return true;
    }

    if (normalized == 'localhost' ||
        normalized.endsWith('.localhost') ||
        normalized.endsWith('.local')) {
      return true;
    }

    final parsedIp = InternetAddress.tryParse(normalized);
    if (parsedIp == null) {
      return false;
    }

    if (parsedIp.isLoopback) {
      return true;
    }

    if (parsedIp.type == InternetAddressType.IPv4) {
      return _isProhibitedIpv4Host(normalized);
    }

    return _isProhibitedIpv6Host(normalized);
  }

  bool _isProhibitedIpv4Host(String host) {
    final octets = host.split('.').map(int.tryParse).toList(growable: false);
    if (octets.length != 4 || octets.any((value) => value == null)) {
      return true;
    }

    final first = octets[0]!;
    final second = octets[1]!;
    if (first == 0 || first == 10 || first == 127) {
      return true;
    }
    if (first == 169 && second == 254) {
      return true;
    }
    if (first == 172 && second >= 16 && second <= 31) {
      return true;
    }
    if (first == 192 && second == 168) {
      return true;
    }
    if (first == 100 && second >= 64 && second <= 127) {
      return true;
    }
    if (first == 198 && (second == 18 || second == 19)) {
      return true;
    }

    return false;
  }

  bool _isProhibitedIpv6Host(String host) {
    final normalized = host.toLowerCase();
    if (normalized == '::1') {
      return true;
    }
    if (normalized.startsWith('fe80:')) {
      return true;
    }
    if (normalized.startsWith('fc') || normalized.startsWith('fd')) {
      return true;
    }
    return false;
  }

  Map<String, dynamic> _sanitizePayload(
    Map<String, dynamic> payload, {
    required String parentKey,
    required int depth,
  }) {
    final sanitized = _sanitizeValue(
      payload,
      parentKey: parentKey,
      depth: depth,
    );
    if (sanitized is Map<String, Object?>) {
      return Map<String, dynamic>.from(sanitized);
    }
    return <String, dynamic>{};
  }

  Object? _sanitizeValue(
    Object? value, {
    required String parentKey,
    required int depth,
  }) {
    if (depth > _maxPayloadDepth) {
      return null;
    }
    if (value == null) {
      return null;
    }
    if (value is bool || value is num) {
      return value;
    }
    if (value is String) {
      return _sanitizeString(value, key: parentKey);
    }
    if (value is Map) {
      final out = <String, Object?>{};
      var kept = 0;
      for (final entry in value.entries) {
        if (kept >= _maxPayloadKeys) {
          break;
        }
        final key = '${entry.key}'.trim();
        if (key.isEmpty) {
          continue;
        }
        if (_secretKeyPattern.hasMatch(key)) {
          continue;
        }
        final sanitized = _sanitizeValue(
          entry.value,
          parentKey: key,
          depth: depth + 1,
        );
        if (sanitized == null) {
          continue;
        }
        out[key] = sanitized;
        kept += 1;
      }
      return out;
    }
    if (value is Iterable) {
      final out = <Object?>[];
      var kept = 0;
      for (final item in value) {
        if (kept >= _maxPayloadListItems) {
          break;
        }
        final sanitized = _sanitizeValue(
          item,
          parentKey: parentKey,
          depth: depth + 1,
        );
        if (sanitized == null) {
          continue;
        }
        out.add(sanitized);
        kept += 1;
      }
      return out;
    }

    return _sanitizeString('$value', key: parentKey);
  }

  String _sanitizeString(String input, {required String key}) {
    final normalized = input
        .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]'), ' ')
        .trim();

    if (normalized.isEmpty) {
      return '';
    }

    final isBinaryLike = _binaryKeyPattern.hasMatch(key);
    if (isBinaryLike && normalized.length > _maxBinaryFieldLength) {
      return normalized.substring(0, _maxBinaryFieldLength);
    }

    final maxLength = _contentKeyPattern.hasMatch(key)
        ? _maxContentStringLength
        : _maxGenericStringLength;
    if (normalized.length <= maxLength) {
      return normalized;
    }
    return normalized.substring(0, maxLength);
  }

  Map<String, Object?> _eventPayloadForTransport(SyncQueueItem item) {
    return <String, Object?>{
      'id': item.id,
      'entity_type': item.entityType,
      'action': item.action,
      'payload': _sanitizePayload(item.payload, parentKey: 'payload', depth: 0),
      'created_at': item.createdAt.toUtc().toIso8601String(),
      'retry_count': item.retryCount,
    };
  }

  Future<String> _encryptQueuePayload(
    String payload, {
    required List<int> encryptionKey,
  }) async {
    final nonce = _randomBytes(_encryptedQueueNonceBytes);
    final secretBox = await _queueCipher.encrypt(
      utf8.encode(payload),
      secretKey: SecretKey(encryptionKey),
      nonce: nonce,
    );

    return jsonEncode(<String, Object?>{
      'v': _encryptedQueueVersion,
      'alg': 'AES_GCM_256',
      'nonce_b64': base64Encode(secretBox.nonce),
      'cipher_b64': base64Encode(secretBox.cipherText),
      'mac_b64': base64Encode(secretBox.mac.bytes),
    });
  }

  Future<String?> _decryptQueueEnvelope(Map<String, Object?> envelope) async {
    final nonceB64 = '${envelope['nonce_b64'] ?? ''}'.trim();
    final cipherB64 = '${envelope['cipher_b64'] ?? ''}'.trim();
    final macB64 = '${envelope['mac_b64'] ?? ''}'.trim();
    if (nonceB64.isEmpty || cipherB64.isEmpty || macB64.isEmpty) {
      return null;
    }

    final encryptionKey = await _loadOrCreateQueueEncryptionKey();
    if (encryptionKey == null) {
      return null;
    }

    try {
      final nonce = base64Decode(nonceB64);
      final cipher = base64Decode(cipherB64);
      final mac = base64Decode(macB64);
      final clearBytes = await _queueCipher.decrypt(
        SecretBox(cipher, nonce: nonce, mac: Mac(mac)),
        secretKey: SecretKey(encryptionKey),
      );
      return utf8.decode(clearBytes);
    } catch (_) {
      await OperationalEventService.logEvent('sync_queue_decrypt_failed');
      return null;
    }
  }

  Future<List<int>?> _loadOrCreateQueueEncryptionKey() async {
    final cached = _cachedQueueEncryptionKey;
    if (cached != null && cached.length == _encryptedQueueKeyBytes) {
      return cached;
    }

    try {
      final existingRaw =
          (await _secureStorage.read(key: _queueEncryptionKeySecureStorageKey))
              ?.trim();
      if (existingRaw != null && existingRaw.isNotEmpty) {
        final decoded = base64Decode(existingRaw);
        if (decoded.length == _encryptedQueueKeyBytes) {
          _cachedQueueEncryptionKey = decoded;
          return decoded;
        }
      }

      final generated = _randomBytes(_encryptedQueueKeyBytes);
      final encoded = base64Encode(generated);
      await _secureStorage.write(
        key: _queueEncryptionKeySecureStorageKey,
        value: encoded,
      );

      final persisted =
          (await _secureStorage.read(key: _queueEncryptionKeySecureStorageKey))
              ?.trim();
      if (persisted == encoded) {
        _cachedQueueEncryptionKey = generated;
        return generated;
      }

      await _secureStorage.delete(key: _queueEncryptionKeySecureStorageKey);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _logQueueEncryptionUnavailableOnce() async {
    if (_queueEncryptionAvailabilityLogged) {
      return;
    }
    _queueEncryptionAvailabilityLogged = true;
    await OperationalEventService.logEvent('sync_queue_encryption_unavailable');
  }

  List<int> _randomBytes(int length) {
    return List<int>.generate(
      length,
      (_) => _secureRandom.nextInt(256),
      growable: false,
    );
  }

  Future<String> _sha256Hex(String raw) async {
    final digest = await Sha256().hash(utf8.encode(raw));
    final buffer = StringBuffer();
    for (final byte in digest.bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  Future<String> _getOrCreateSyncClientId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_syncClientIdKey)?.trim();
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final next = _generateOpaqueId(prefix: 'sync-client');
    await prefs.setString(_syncClientIdKey, next);
    return next;
  }

  int? _readPositiveInt(Object? value) {
    if (value is int) {
      return value > 0 ? value : null;
    }
    if (value is num) {
      final parsed = value.toInt();
      return parsed > 0 ? parsed : null;
    }
    final parsed = int.tryParse('${value ?? ''}'.trim());
    if (parsed == null || parsed <= 0) {
      return null;
    }
    return parsed;
  }

  String _generateOpaqueId({String prefix = 'id'}) {
    final bytes = List<int>.generate(
      18,
      (_) => _secureRandom.nextInt(256),
      growable: false,
    );
    final token = base64UrlEncode(bytes).replaceAll('=', '');
    return '$prefix-$token';
  }

  DateTime? _parseUtc(String? value) {
    if (value == null || value.trim().isEmpty) {
      return null;
    }
    final parsed = DateTime.tryParse(value.trim());
    if (parsed == null) {
      return null;
    }
    return parsed.toUtc();
  }

  Duration? _parseRetryAfter(String? rawValue, DateTime nowUtc) {
    final raw = rawValue?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }

    final asSeconds = int.tryParse(raw);
    if (asSeconds != null && asSeconds > 0) {
      final clamped = asSeconds.clamp(1, _maxServerRetryAfter.inSeconds);
      return Duration(seconds: clamped);
    }

    final asDate = _parseUtc(raw);
    if (asDate == null) {
      return null;
    }

    final diff = asDate.difference(nowUtc);
    if (diff <= Duration.zero) {
      return null;
    }
    if (diff > _maxServerRetryAfter) {
      return _maxServerRetryAfter;
    }
    return diff;
  }

  String _formatRetryAfter(Duration retryAfter) {
    if (retryAfter <= Duration.zero) {
      return 'a moment';
    }
    if (retryAfter.inMinutes >= 1) {
      final minutes = retryAfter.inSeconds.remainder(60) == 0
          ? retryAfter.inMinutes
          : retryAfter.inMinutes + 1;
      return '$minutes minute${minutes == 1 ? '' : 's'}';
    }
    final seconds = retryAfter.inSeconds.clamp(1, 59);
    return '$seconds second${seconds == 1 ? '' : 's'}';
  }

  Future<void> _setLastSyncedAt(DateTime dateTime) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastSyncedAtKey, dateTime.toIso8601String());
  }

  Future<void> _setLastError(String? error) async {
    final prefs = await SharedPreferences.getInstance();
    if (error == null || error.isEmpty) {
      await prefs.remove(_lastErrorKey);
      return;
    }
    await prefs.setString(_lastErrorKey, error);
  }
}
