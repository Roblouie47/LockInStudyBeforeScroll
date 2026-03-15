import 'package:device_apps/device_apps.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/services/billing_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/sync_queue_service.dart';

class LockedAppsScreen extends StatefulWidget {
  const LockedAppsScreen({super.key});

  @override
  State<LockedAppsScreen> createState() => _LockedAppsScreenState();
}

class _LockedAppsScreenState extends State<LockedAppsScreen> {
  final _db = DatabaseHelper.instance;
  final _sync = SyncQueueService.instance;
  final _searchController = TextEditingController();

  final List<LockedAppModel> _apps = [];
  final Map<String, Uint8List?> _iconCache = <String, Uint8List?>{};
  final Set<String> _iconLoading = <String>{};
  bool _isLoading = true;
  String _query = '';
  BillingSnapshot? _billingSnapshot;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _loadBilling();
    _loadInstalledApps();
  }

  Future<void> _loadBilling() async {
    final snapshot = await BillingService.getSnapshot();
    if (!mounted) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
  }

  bool get _canManageLocks => _billingSnapshot?.verifiedPurchase == true;

  @override
  void dispose() {
    _searchController
      ..removeListener(_onSearchChanged)
      ..dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    if (!mounted) {
      return;
    }
    setState(() {
      _query = _searchController.text.trim().toLowerCase();
    });
  }

  Future<void> _loadInstalledApps() async {
    if (mounted) {
      setState(() => _isLoading = true);
    }

    final installed = await DeviceApps.getInstalledApplications(
      includeAppIcons: false,
      includeSystemApps: false,
      onlyAppsWithLaunchIntent: true,
    );

    final savedRows = await _db.getLockedApps();
    final savedByPackage = {
      for (final row in savedRows) row.packageName: row,
    };

    final merged = installed.map((app) {
      final existing = savedByPackage[app.packageName];
      return LockedAppModel(
        id: existing?.id,
        packageName: app.packageName,
        appName: app.appName,
        isLocked: existing?.isLocked ?? false,
        temporaryUnlockUntil: existing?.temporaryUnlockUntil,
      );
    }).toList()
      ..sort((a, b) => a.appName.toLowerCase().compareTo(b.appName.toLowerCase()));

    if (!mounted) {
      return;
    }

    setState(() {
      _apps
        ..clear()
        ..addAll(merged);
      _isLoading = false;
    });

    await _syncLockedPackages();
  }

  Future<void> _toggleLock(LockedAppModel app, bool shouldLock) async {
    final updated = LockedAppModel(
      id: app.id,
      packageName: app.packageName,
      appName: app.appName,
      isLocked: shouldLock,
      temporaryUnlockUntil: app.temporaryUnlockUntil,
    );

    await _db.upsertLockedApp(updated);
    await _sync.enqueueChange(
      entityType: 'locked_app',
      action: 'upsert',
      payload: {
        'id': updated.packageName,
        'package_name': updated.packageName,
        'is_locked': shouldLock,
        'updated_at': DateTime.now().toIso8601String(),
      },
    );

    if (!mounted) {
      return;
    }

    setState(() {
      final index = _apps.indexWhere((e) => e.packageName == app.packageName);
      if (index >= 0) {
        _apps[index] = updated;
      }
    });

    await _syncLockedPackages();
  }

  Future<void> _syncLockedPackages() async {
    await NativeChannelService.syncLockedApps(
      _apps.where((e) => e.isLocked).map((e) => e.packageName).toList(),
    );
  }

  Future<void> _loadIconIfNeeded(String packageName) async {
    if (_iconCache.containsKey(packageName) || _iconLoading.contains(packageName)) {
      return;
    }
    _iconLoading.add(packageName);

    try {
      final app = await DeviceApps.getApp(packageName, true);
      final icon = app is ApplicationWithIcon ? app.icon : null;
      if (!mounted) {
        return;
      }
      setState(() {
        _iconCache[packageName] = icon;
      });
    } finally {
      _iconLoading.remove(packageName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleApps = _query.isEmpty
        ? _apps
        : _apps
            .where(
              (app) =>
                  app.appName.toLowerCase().contains(_query) ||
                  app.packageName.toLowerCase().contains(_query),
            )
            .toList();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (!_canManageLocks)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Premium verification is required to manage locked apps.'),
                ),
              ),
            if (!_canManageLocks)
              const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Locked Apps Manager',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                IconButton(
                  onPressed: _loadInstalledApps,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Refresh installed apps',
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _searchController,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search apps to lock',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Locked: ${_apps.where((e) => e.isLocked).length} / ${_apps.length}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : visibleApps.isEmpty
                      ? const Center(child: Text('No apps found.'))
                      : ListView.builder(
                          itemCount: visibleApps.length,
                          itemBuilder: (context, index) {
                            final app = visibleApps[index];
                            return SwitchListTile(
                              dense: true,
                              secondary: _AppIcon(
                                packageName: app.packageName,
                                bytes: _iconCache[app.packageName],
                                onVisible: _loadIconIfNeeded,
                              ),
                              title: Text(app.appName),
                              subtitle: Text(app.packageName),
                              value: app.isLocked,
                              onChanged: _canManageLocks ? (value) => _toggleLock(app, value) : null,
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIcon extends StatefulWidget {
  const _AppIcon({
    required this.packageName,
    required this.bytes,
    required this.onVisible,
  });

  final String packageName;
  final Uint8List? bytes;
  final Future<void> Function(String packageName) onVisible;

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  bool _requested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _requestIcon();
  }

  @override
  void didUpdateWidget(covariant _AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageName != widget.packageName) {
      _requested = false;
      _requestIcon();
    }
  }

  void _requestIcon() {
    if (_requested || widget.bytes != null) {
      return;
    }
    _requested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onVisible(widget.packageName);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.bytes;
    if (bytes == null) {
      return const CircleAvatar(
        radius: 16,
        child: Icon(Icons.apps, size: 16),
      );
    }
    return CircleAvatar(
      radius: 16,
      backgroundImage: MemoryImage(bytes),
      backgroundColor: Colors.transparent,
    );
  }
}
