import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

typedef SyncNetworkSender = Future<bool> Function(Uri endpoint, List<SyncQueueItem> batch);
typedef SyncOnlineProbe = Future<bool> Function();

class SyncQueueService {
  SyncQueueService._();

  static final SyncQueueService instance = SyncQueueService._();

  static const _queueKey = 'sync_queue_items';
  static const _endpointKey = 'sync_endpoint';
  static const _lastSyncedAtKey = 'sync_last_synced_at';
  static const _lastErrorKey = 'sync_last_error';

  Duration _debounceWindow = const Duration(seconds: 4);
  Timer? _debounceTimer;
  bool _isSyncing = false;

  SyncNetworkSender? _networkSender;
  SyncOnlineProbe? _onlineProbe;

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
    await prefs.setString(_endpointKey, value);
  }

  Future<String?> getSyncEndpoint() async {
    final prefs = await SharedPreferences.getInstance();
    final endpoint = prefs.getString(_endpointKey);
    if (endpoint == null || endpoint.trim().isEmpty) {
      return null;
    }
    return endpoint;
  }

  Future<void> enqueueChange({
    required String entityType,
    required String action,
    required Map<String, dynamic> payload,
  }) async {
    final queue = await _loadQueue();
    final item = SyncQueueItem(
      id: '${DateTime.now().microsecondsSinceEpoch}_${queue.length}',
      entityType: entityType,
      action: action,
      payload: payload,
      createdAt: DateTime.now(),
    );

    queue.add(item);
    await _saveQueue(queue);
    _scheduleFlush();
  }

  Future<SyncStatusModel> getStatus() async {
    final queue = await _loadQueue();
    final prefs = await SharedPreferences.getInstance();
    final endpoint = await getSyncEndpoint();
    final isOnline = await _probeOnline();
    final lastSyncedRaw = prefs.getString(_lastSyncedAtKey);
    final lastSyncedAt =
        lastSyncedRaw == null || lastSyncedRaw.isEmpty ? null : DateTime.tryParse(lastSyncedRaw);

    return SyncStatusModel(
      pendingCount: queue.length,
      isOnline: isOnline,
      isSyncEnabled: endpoint != null,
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
      return getStatus();
    }

    final online = await _probeOnline();
    if (!online && !force) {
      return getStatus();
    }

    final endpoint = Uri.tryParse(endpointRaw);
    if (endpoint == null) {
      await _setLastError('Invalid sync endpoint URI.');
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
        final batch = queue.take(25).toList(growable: false);
        final success = await (_networkSender ?? _defaultSender)(endpoint, batch);
        if (!success) {
          final failed = [
            ...batch.map((e) => e.copyWith(retryCount: e.retryCount + 1)),
            ...queue.skip(batch.length),
          ];
          await _saveQueue(failed);
          await _setLastError('Sync request failed. Will retry automatically.');
          return getStatus();
        }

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
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void setTestingHooks({
    SyncOnlineProbe? onlineProbe,
    SyncNetworkSender? networkSender,
    Duration? debounceWindow,
  }) {
    _onlineProbe = onlineProbe;
    _networkSender = networkSender;
    if (debounceWindow != null) {
      _debounceWindow = debounceWindow;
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
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => SyncQueueItem.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return <SyncQueueItem>[];
    }
  }

  Future<void> _saveQueue(List<SyncQueueItem> queue) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(queue.map((e) => e.toMap()).toList());
    await prefs.setString(_queueKey, encoded);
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
    final client = HttpClient();
    try {
      final request = await client.postUrl(endpoint).timeout(const Duration(seconds: 8));
      request.headers.contentType = ContentType.json;
      request.add(
        utf8.encode(
          jsonEncode({
            'sent_at': DateTime.now().toIso8601String(),
            'events': batch.map((e) => e.toMap()).toList(),
          }),
        ),
      );

      final response = await request.close().timeout(const Duration(seconds: 8));
      await response.drain();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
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
