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
    required this.quizTypeIds,
    required this.sourceFileNames,
  });

  static const _defaultRequiredCorrectAnswers = 1;
  static const _defaultRelockIntervalMinutes = 2;
  static const _defaultQuizTypeId = 'true_false';

  final int requiredCorrectAnswers;
  final int relockIntervalMinutes;
  final List<String> quizTypeIds;
  final List<String> sourceFileNames;

  static const defaultValue = _LockRuleConfig(
    requiredCorrectAnswers: _defaultRequiredCorrectAnswers,
    relockIntervalMinutes: _defaultRelockIntervalMinutes,
    quizTypeIds: [_defaultQuizTypeId],
    sourceFileNames: <String>[],
  );

  String get primaryQuizTypeId =>
      quizTypeIds.isEmpty ? _defaultQuizTypeId : quizTypeIds.first;

  String get quizTypeLabel {
    if (quizTypeIds.isEmpty) {
      return QuizTypeX.fromId(_defaultQuizTypeId)?.label ?? 'True/False';
    }
    if (quizTypeIds.length == 1) {
      return QuizTypeX.fromId(quizTypeIds.first)?.label ?? 'True/False';
    }
    return '${quizTypeIds.length} quiz types';
  }

  String get sourceFilesLabel {
    if (sourceFileNames.isEmpty) {
      return 'All source sets';
    }
    if (sourceFileNames.length == 1) {
      return sourceFileNames.first;
    }
    return '${sourceFileNames.length} source sets';
  }

  Map<String, dynamic> toMap() {
    return {
      'requiredCorrectAnswers': requiredCorrectAnswers,
      'relockIntervalMinutes': relockIntervalMinutes,
      // Keep legacy single-key compatibility for native fallback readers.
      'quizType': primaryQuizTypeId,
      'quizTypes': quizTypeIds,
      'sourceFiles': sourceFileNames,
    };
  }

  factory _LockRuleConfig.fromMap(Map<String, dynamic> map) {
    final required = (map['requiredCorrectAnswers'] as num?)?.toInt() ??
        _defaultRequiredCorrectAnswers;
    final relock = (map['relockIntervalMinutes'] as num?)?.toInt() ??
        _defaultRelockIntervalMinutes;
    final allowedTypeIds = studyQuizTypes().map((e) => e.id).toSet();
    final multiQuizTypes = (map['quizTypes'] as List<dynamic>?)
            ?.whereType<String>()
            .map((e) => e.trim().toLowerCase())
            .where((id) => id.isNotEmpty && allowedTypeIds.contains(id))
            .toList() ??
        const <String>[];
    final singleQuizType =
        (map['quizType'] as String?)?.trim().toLowerCase() ?? '';
    final normalizedQuizTypeIds = multiQuizTypes.isNotEmpty
        ? multiQuizTypes
        : (allowedTypeIds.contains(singleQuizType)
            ? <String>[singleQuizType]
            : <String>[_defaultQuizTypeId]);

    final normalizedSourceFiles = (map['sourceFiles'] as List<dynamic>?)
            ?.whereType<String>()
            .map((e) => e.trim())
            .where((name) => name.isNotEmpty)
            .toList() ??
        const <String>[];

    return _LockRuleConfig(
      requiredCorrectAnswers: required.clamp(1, 10),
      relockIntervalMinutes: relock.clamp(1, 60),
      quizTypeIds: normalizedQuizTypeIds.toSet().toList(),
      sourceFileNames: normalizedSourceFiles.toSet().toList(),
    );
  }

  _LockRuleConfig copyWith({
    int? requiredCorrectAnswers,
    int? relockIntervalMinutes,
    List<String>? quizTypeIds,
    List<String>? sourceFileNames,
  }) {
    return _LockRuleConfig(
      requiredCorrectAnswers:
          requiredCorrectAnswers ?? this.requiredCorrectAnswers,
      relockIntervalMinutes:
          relockIntervalMinutes ?? this.relockIntervalMinutes,
      quizTypeIds: quizTypeIds ?? this.quizTypeIds,
      sourceFileNames: sourceFileNames ?? this.sourceFileNames,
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
  final List<StudyFileModel> _studyFiles = [];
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
    final studyFiles = await _db.getStudyFiles();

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
      _studyFiles
        ..clear()
        ..addAll(studyFiles);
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

  Future<Map<String, Set<String>>> _loadQuizTypeIdsBySourceFile(
    List<String> sourceFileNames,
  ) async {
    final knownTypeIds = studyQuizTypes().map((e) => e.id).toSet();
    final entries = await Future.wait(
      sourceFileNames.map((fileName) async {
        final questions = await _db.getQuestionsBySourceFile(fileName);
        final typeIds = questions
            .map(inferQuizType)
            .map((type) => type.id)
            .where(knownTypeIds.contains)
            .toSet();
        return MapEntry(fileName, typeIds);
      }),
    );
    return Map<String, Set<String>>.fromEntries(entries);
  }

  Set<String> _allowedQuizTypeIdsForSources({
    required List<String> selectedSourceFiles,
    required List<QuizType> availableTypes,
    required Map<String, Set<String>> quizTypeIdsBySourceFile,
  }) {
    final allTypeIds = availableTypes.map((type) => type.id).toSet();
    if (selectedSourceFiles.isEmpty) {
      return allTypeIds;
    }

    Set<String>? allowed;
    for (final sourceFile in selectedSourceFiles) {
      final current = quizTypeIdsBySourceFile[sourceFile] ?? <String>{};
      if (allowed == null) {
        allowed = Set<String>.from(current);
      } else {
        allowed = allowed.intersection(current);
      }
    }

    return (allowed ?? <String>{}).intersection(allTypeIds);
  }

  Future<void> _openRuleEditor(LockedAppModel app) async {
    final current = _ruleFor(app.packageName);
    var draft = current;
    final availableTypes = studyQuizTypes().toList(growable: false);
    final availableSourceFiles = _studyFiles
        .map((e) => e.fileName.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final quizTypeIdsBySourceFile =
        await _loadQuizTypeIdsBySourceFile(availableSourceFiles);
    final initialAllowedTypeIds = _allowedQuizTypeIdsForSources(
      selectedSourceFiles: draft.sourceFileNames,
      availableTypes: availableTypes,
      quizTypeIdsBySourceFile: quizTypeIdsBySourceFile,
    );
    draft = draft.copyWith(
      quizTypeIds: draft.quizTypeIds
          .where(initialAllowedTypeIds.contains)
          .toSet()
          .toList(growable: false),
    );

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
                    Text(
                      'Quiz types (choose one or more)',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Builder(
                      builder: (context) {
                        final allowedTypeIds = _allowedQuizTypeIdsForSources(
                          selectedSourceFiles: draft.sourceFileNames,
                          availableTypes: availableTypes,
                          quizTypeIdsBySourceFile: quizTypeIdsBySourceFile,
                        );
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: availableTypes.map((type) {
                            final enabled = allowedTypeIds.contains(type.id);
                            final selected =
                                enabled && draft.quizTypeIds.contains(type.id);
                            return FilterChip(
                              label: Text(
                                type.label,
                                style: TextStyle(
                                  color: enabled
                                      ? null
                                      : Theme.of(context)
                                          .colorScheme
                                          .onSurface
                                          .withValues(alpha: 0.55),
                                ),
                              ),
                              selected: selected,
                              onSelected: enabled
                                  ? (value) {
                                      setModalState(() {
                                        final next = draft.quizTypeIds.toSet();
                                        if (value) {
                                          next.add(type.id);
                                        } else {
                                          next.remove(type.id);
                                        }
                                        draft = draft.copyWith(
                                          quizTypeIds: next.isEmpty
                                              ? <String>[]
                                              : next.toList(growable: false),
                                        );
                                      });
                                    }
                                  : null,
                              disabledColor: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                            );
                          }).toList(),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Source file quiz sets (optional, multi-select)',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    if (availableSourceFiles.isEmpty)
                      Text(
                        'No source file sets yet. Generate quizzes from Upload first.',
                        style: Theme.of(context).textTheme.bodySmall,
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: availableSourceFiles.map((fileName) {
                          final selected =
                              draft.sourceFileNames.contains(fileName);
                          return FilterChip(
                            label:
                                Text(fileName, overflow: TextOverflow.ellipsis),
                            selected: selected,
                            onSelected: (value) {
                              setModalState(() {
                                final next = draft.sourceFileNames.toSet();
                                if (value) {
                                  next.add(fileName);
                                } else {
                                  next.remove(fileName);
                                }
                                final nextSources =
                                    next.toList(growable: false);
                                final allowedTypeIds =
                                    _allowedQuizTypeIdsForSources(
                                  selectedSourceFiles: nextSources,
                                  availableTypes: availableTypes,
                                  quizTypeIdsBySourceFile:
                                      quizTypeIdsBySourceFile,
                                );
                                draft = draft.copyWith(
                                  sourceFileNames: nextSources,
                                  quizTypeIds: draft.quizTypeIds
                                      .where(allowedTypeIds.contains)
                                      .toSet()
                                      .toList(growable: false),
                                );
                              });
                            },
                          );
                        }).toList(),
                      ),
                    if (draft.sourceFileNames.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () {
                            setModalState(() {
                              draft = draft.copyWith(sourceFileNames: const []);
                            });
                          },
                          icon: const Icon(Icons.clear_all_rounded),
                          label: const Text('Use all source sets'),
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Builder(
                      builder: (context) {
                        final allowedTypeIds = _allowedQuizTypeIdsForSources(
                          selectedSourceFiles: draft.sourceFileNames,
                          availableTypes: availableTypes,
                          quizTypeIdsBySourceFile: quizTypeIdsBySourceFile,
                        );
                        if (draft.sourceFileNames.isEmpty) {
                          return Text(
                            'All quiz types are available when no source set is selected.',
                            style: Theme.of(context).textTheme.bodySmall,
                          );
                        }
                        if (allowedTypeIds.isEmpty) {
                          return Text(
                            'No shared quiz type across the selected sets. Choose different sets to enable quiz types.',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: Theme.of(context).colorScheme.error),
                          );
                        }
                        return Text(
                          '${allowedTypeIds.length} quiz type(s) available from selected set(s).',
                          style: Theme.of(context).textTheme.bodySmall,
                        );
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
                          onPressed: () {
                            if (draft.quizTypeIds.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content:
                                      Text('Select at least one quiz type.'),
                                ),
                              );
                              return;
                            }
                            Navigator.of(context).pop(draft);
                          },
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
                                  '${rule.quizTypeLabel} • ${rule.sourceFilesLabel} • ${rule.requiredCorrectAnswers} items • ${rule.relockIntervalMinutes}m interval',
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
