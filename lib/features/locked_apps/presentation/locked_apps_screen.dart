import 'package:device_apps/device_apps.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/billing_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/sync_queue_service.dart';

class _LockRuleConfig {
  const _LockRuleConfig({
    required this.requiredCorrectAnswers,
    required this.relockIntervalMinutes,
    required this.quizTypeId,
  });

  static const _defaultRequiredCorrectAnswers = 1;
  static const _defaultRelockIntervalMinutes = 2;
  static const _defaultQuizTypeId = 'true_false';

  final int requiredCorrectAnswers;
  final int relockIntervalMinutes;
  final String quizTypeId;

  static const defaultValue = _LockRuleConfig(
    requiredCorrectAnswers: _defaultRequiredCorrectAnswers,
    relockIntervalMinutes: _defaultRelockIntervalMinutes,
    quizTypeId: _defaultQuizTypeId,
  );

  String get quizTypeLabel =>
      QuizTypeX.fromId(quizTypeId)?.label ?? 'True/False';

  Map<String, dynamic> toMap() {
    return {
      'requiredCorrectAnswers': requiredCorrectAnswers,
      'relockIntervalMinutes': relockIntervalMinutes,
      'quizType': quizTypeId,
    };
  }

  factory _LockRuleConfig.fromMap(Map<String, dynamic> map) {
    final required = (map['requiredCorrectAnswers'] as num?)?.toInt() ??
        _defaultRequiredCorrectAnswers;
    final relock = (map['relockIntervalMinutes'] as num?)?.toInt() ??
        _defaultRelockIntervalMinutes;
    final quizType = (map['quizType'] as String?)?.trim().toLowerCase();

    return _LockRuleConfig(
      requiredCorrectAnswers: required.clamp(1, 10),
      relockIntervalMinutes: relock.clamp(1, 60),
      quizTypeId: QuizTypeX.fromId(quizType ?? '')?.id ?? _defaultQuizTypeId,
    );
  }

  _LockRuleConfig copyWith({
    int? requiredCorrectAnswers,
    int? relockIntervalMinutes,
    String? quizTypeId,
  }) {
    return _LockRuleConfig(
      requiredCorrectAnswers:
          requiredCorrectAnswers ?? this.requiredCorrectAnswers,
      relockIntervalMinutes:
          relockIntervalMinutes ?? this.relockIntervalMinutes,
      quizTypeId: quizTypeId ?? this.quizTypeId,
    );
  }
}

class LockedAppsScreen extends StatefulWidget {
  const LockedAppsScreen({super.key});

  @override
  State<LockedAppsScreen> createState() => _LockedAppsScreenState();
}

class _LockedAppsScreenState extends State<LockedAppsScreen> {
  static const _lockRulesPrefsKey = 'locked_app_quiz_rules_v1';

  final _db = DatabaseHelper.instance;
  final _sync = SyncQueueService.instance;
  final _searchController = TextEditingController();

  final List<LockedAppModel> _apps = [];
  final Map<String, _LockRuleConfig> _ruleConfigs = <String, _LockRuleConfig>{};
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
    final hasAccess = await BillingService.hasEntitlementAccess();
    final snapshot =
        await BillingService.getSnapshot(refreshIfStale: !hasAccess);
    if (!mounted) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
  }

  bool get _canManageLocks =>
      _billingSnapshot != null &&
      _billingSnapshot!.verifiedPurchase &&
      (_billingSnapshot!.storeAvailable ||
          _billingSnapshot!.offlineGraceActive);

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

    await _loadRuleConfigs();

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
      ..sort(
          (a, b) => a.appName.toLowerCase().compareTo(b.appName.toLowerCase()));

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

  Future<void> _loadRuleConfigs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lockRulesPrefsKey);
    if (raw == null || raw.isEmpty) {
      _ruleConfigs.clear();
      return;
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        _ruleConfigs.clear();
        return;
      }
      _ruleConfigs
        ..clear()
        ..addAll(
          decoded.map((key, value) {
            final map = value is Map<String, dynamic>
                ? value
                : Map<String, dynamic>.from(value as Map);
            return MapEntry(key, _LockRuleConfig.fromMap(map));
          }),
        );
    } catch (_) {
      _ruleConfigs.clear();
    }
  }

  Future<void> _persistRuleConfigs() async {
    final prefs = await SharedPreferences.getInstance();
    final payload =
        _ruleConfigs.map((key, value) => MapEntry(key, value.toMap()));
    await prefs.setString(_lockRulesPrefsKey, jsonEncode(payload));
  }

  _LockRuleConfig _ruleFor(String packageName) {
    return _ruleConfigs[packageName] ?? _LockRuleConfig.defaultValue;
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
      configs: {
        for (final app in _apps.where((e) => e.isLocked))
          app.packageName: _ruleFor(app.packageName).toMap(),
      },
    );
  }

  Future<void> _openRuleEditor(LockedAppModel app) async {
    final current = _ruleFor(app.packageName);
    var draft = current;

    final saved = await showModalBottomSheet<_LockRuleConfig>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  16 + MediaQuery.of(context).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lock Quiz Settings',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      app.appName,
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: draft.quizTypeId,
                      decoration: const InputDecoration(
                        labelText: 'Quiz type',
                        border: OutlineInputBorder(),
                      ),
                      items: QuizType.values
                          .map(
                            (type) => DropdownMenuItem<String>(
                              value: type.id,
                              child: Text(type.label),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        setModalState(() {
                          draft = draft.copyWith(quizTypeId: value);
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    Text(
                        'Required correct answers: ${draft.requiredCorrectAnswers}'),
                    Slider(
                      value: draft.requiredCorrectAnswers.toDouble(),
                      min: 1,
                      max: 10,
                      divisions: 9,
                      label: '${draft.requiredCorrectAnswers}',
                      onChanged: (value) {
                        setModalState(() {
                          draft = draft.copyWith(
                              requiredCorrectAnswers: value.round());
                        });
                      },
                    ),
                    const SizedBox(height: 6),
                    Text(
                        'Quiz reappears every ${draft.relockIntervalMinutes} minute(s)'),
                    Slider(
                      value: draft.relockIntervalMinutes.toDouble(),
                      min: 1,
                      max: 60,
                      divisions: 59,
                      label: '${draft.relockIntervalMinutes}m',
                      onChanged: (value) {
                        setModalState(() {
                          draft = draft.copyWith(
                              relockIntervalMinutes: value.round());
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () => Navigator.of(context).pop(draft),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (saved == null) {
      return;
    }

    setState(() {
      _ruleConfigs[app.packageName] = saved;
    });
    await _persistRuleConfigs();
    await _syncLockedPackages();
  }

  Future<void> _loadIconIfNeeded(String packageName) async {
    if (_iconCache.containsKey(packageName) ||
        _iconLoading.contains(packageName)) {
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
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _billingSnapshot?.statusMessage ??
                        'Entitlement verification is required to manage locked apps.',
                  ),
                ),
              ),
            if (!_canManageLocks) const SizedBox(height: 8),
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
                            final rule = _ruleFor(app.packageName);
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: _AppIcon(
                                  packageName: app.packageName,
                                  bytes: _iconCache[app.packageName],
                                  onVisible: _loadIconIfNeeded,
                                ),
                                title: Text(
                                  app.appName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${rule.quizTypeLabel} • ${rule.requiredCorrectAnswers} items • ${rule.relockIntervalMinutes}m interval',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: SizedBox(
                                  width: 108,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      IconButton(
                                        onPressed: _canManageLocks
                                            ? () => _openRuleEditor(app)
                                            : null,
                                        icon: const Icon(Icons.edit_outlined),
                                        tooltip: 'Edit lock quiz settings',
                                      ),
                                      Switch(
                                        value: app.isLocked,
                                        onChanged: _canManageLocks
                                            ? (value) => _toggleLock(app, value)
                                            : null,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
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
