import 'package:device_apps/device_apps.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/locked_app_quiz_service.dart';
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
  final List<StudyFileModel> _studyFiles = [];
  final Map<String, LockedAppQuizConfig> _ruleConfigs =
      <String, LockedAppQuizConfig>{};
  final Map<String, Uint8List?> _iconCache = <String, Uint8List?>{};
  final Set<String> _iconLoading = <String>{};
  bool _isLoading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _loadInstalledApps();
  }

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
    final savedByPackage = {for (final row in savedRows) row.packageName: row};

    final merged =
        installed.map((app) {
          final existing = savedByPackage[app.packageName];
          return LockedAppModel(
            id: existing?.id,
            packageName: app.packageName,
            appName: app.appName,
            isLocked: existing?.isLocked ?? false,
            temporaryUnlockUntil: existing?.temporaryUnlockUntil,
          );
        }).toList()..sort(
          (a, b) => a.appName.toLowerCase().compareTo(b.appName.toLowerCase()),
        );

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
    final configs = await LockedAppQuizService.loadConfigs();
    _ruleConfigs
      ..clear()
      ..addAll(configs);
  }

  Future<void> _persistRuleConfigs() async {
    await LockedAppQuizService.saveConfigs(_ruleConfigs);
  }

  LockedAppQuizConfig _ruleFor(String packageName) {
    return _ruleConfigs[packageName] ?? LockedAppQuizConfig.defaultValue;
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

  Future<List<QuestionModel>> _loadQuestionsForSources(
    List<String> sourceFileNames,
  ) async {
    final normalized = sourceFileNames
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (normalized.isEmpty) {
      return const <QuestionModel>[];
    }
    return _db.getQuestionsBySourceFiles(normalized);
  }

  Map<QuizType, int> _availableCountsForSources({
    required List<QuestionModel> allSourceQuestions,
    required List<String> selectedSourceFiles,
  }) {
    final normalizedSources = selectedSourceFiles
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    final effectiveQuestions = normalizedSources.isEmpty
        ? allSourceQuestions
        : allSourceQuestions
              .where(
                (question) => normalizedSources.contains(
                  (question.sourceFile ?? '').trim(),
                ),
              )
              .toList(growable: false);
    return LockedAppQuizService.availableCountsByType(
      effectiveQuestions,
      quizTypes: studyQuizTypes(),
    );
  }

  LockedAppQuizConfig _sanitizeDraftConfig({
    required LockedAppQuizConfig config,
    required Map<QuizType, int> availableCounts,
  }) {
    return LockedAppQuizService.clampConfigToAvailability(
      config: config,
      availableCounts: availableCounts,
    );
  }

  String _subtitleForRule(LockedAppQuizConfig rule) {
    final totalItems = rule.totalItemCount;
    final typeCount = rule.quizTypes.length;
    return '${totalItems == 1 ? '1 item' : '$totalItems items'} | ${typeCount == 1 ? '1 quiz type' : '$typeCount quiz types'} | ${rule.sourceFilesLabel} | Unlock: ${rule.requiredCorrectAnswers} | ${rule.relockIntervalMinutes}m';
  }

  Future<void> _openRuleEditor(LockedAppModel app) async {
    final current = _ruleFor(app.packageName);
    final availableTypes = studyQuizTypes().toList(growable: false);
    final availableSourceFiles =
        _studyFiles
            .map((file) => file.fileName.trim())
            .where((name) => name.isNotEmpty)
            .toSet()
            .toList()
          ..sort(
            (left, right) => left.toLowerCase().compareTo(right.toLowerCase()),
          );
    final allSourceQuestions = await _loadQuestionsForSources(
      availableSourceFiles,
    );
    var availableCounts = _availableCountsForSources(
      allSourceQuestions: allSourceQuestions,
      selectedSourceFiles: current.sourceFileNames,
    );
    var draft = _sanitizeDraftConfig(
      config: current,
      availableCounts: availableCounts,
    );

    final saved = await showModalBottomSheet<LockedAppQuizConfig>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final theme = Theme.of(context);
            final totalSelectedItems = draft.totalItemCount;
            final maxRequiredCorrectAnswers = totalSelectedItems <= 0
                ? 1
                : totalSelectedItems.clamp(1, 100);

            void updateDraft(LockedAppQuizConfig nextDraft) {
              availableCounts = _availableCountsForSources(
                allSourceQuestions: allSourceQuestions,
                selectedSourceFiles: nextDraft.sourceFileNames,
              );
              draft = _sanitizeDraftConfig(
                config: nextDraft,
                availableCounts: availableCounts,
              );
            }

            return SafeArea(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  16 + MediaQuery.of(context).viewInsets.bottom,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lock Quiz Settings',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      app.appName,
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Source file quiz sets',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Choose which generated quiz sets this locked app can use. Leave everything unselected to use all source quiz sets.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    if (availableSourceFiles.isEmpty)
                      Text(
                        'No source file quiz sets are available yet. Create a quiz set in Upload first.',
                        style: theme.textTheme.bodySmall,
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: availableSourceFiles.map((fileName) {
                          final selected = draft.sourceFileNames.contains(
                            fileName,
                          );
                          return FilterChip(
                            label: Text(
                              fileName,
                              overflow: TextOverflow.ellipsis,
                            ),
                            selected: selected,
                            onSelected: (value) {
                              setModalState(() {
                                final next = draft.sourceFileNames.toSet();
                                if (value) {
                                  next.add(fileName);
                                } else {
                                  next.remove(fileName);
                                }
                                updateDraft(
                                  draft.copyWith(
                                    sourceFileNames: next.toList(
                                      growable: false,
                                    ),
                                  ),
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
                              updateDraft(
                                draft.copyWith(
                                  sourceFileNames: const <String>[],
                                ),
                              );
                            });
                          },
                          icon: const Icon(Icons.clear_all_rounded),
                          label: const Text('Use all source sets'),
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      draft.sourceFileNames.isEmpty
                          ? 'All quiz types with generated questions are available when no source set is selected.'
                          : '${draft.sourceFileNames.length} source set(s) selected for this locked app.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Quiz types and items per unlock round',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Enable the quiz types you want and set how many items each type should show. The count cannot go above the reliable items already generated for the selected source quiz sets.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    ...availableTypes.map((type) {
                      final available = availableCounts[type] ?? 0;
                      final enabled = draft.itemCountFor(type) > 0;
                      final selectedCount = draft.itemCountFor(type);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        type.label,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        available > 0
                                            ? 'Up to $available available'
                                            : 'No reliable items available yet',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: enabled,
                                  onChanged: available <= 0
                                      ? null
                                      : (value) {
                                          setModalState(() {
                                            final nextCounts =
                                                Map<QuizType, int>.from(
                                                  draft.questionCountByType,
                                                );
                                            if (value) {
                                              nextCounts[type] = math.min(
                                                math.max(1, selectedCount),
                                                available,
                                              );
                                            } else {
                                              nextCounts.remove(type);
                                            }
                                            updateDraft(
                                              draft.copyWith(
                                                questionCountByType: nextCounts,
                                                quizTypeIds: nextCounts.keys
                                                    .map((entry) => entry.id)
                                                    .toList(growable: false),
                                              ),
                                            );
                                          });
                                        },
                                ),
                              ],
                            ),
                            if (enabled && available > 0) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  IconButton(
                                    onPressed: selectedCount > 1
                                        ? () {
                                            setModalState(() {
                                              final nextCounts =
                                                  Map<QuizType, int>.from(
                                                    draft.questionCountByType,
                                                  );
                                              nextCounts[type] =
                                                  selectedCount - 1;
                                              updateDraft(
                                                draft.copyWith(
                                                  questionCountByType:
                                                      nextCounts,
                                                  quizTypeIds: nextCounts.keys
                                                      .map((entry) => entry.id)
                                                      .toList(growable: false),
                                                ),
                                              );
                                            });
                                          }
                                        : null,
                                    icon: const Icon(Icons.remove_rounded),
                                    tooltip: 'Decrease item count',
                                  ),
                                  Expanded(
                                    child: Center(
                                      child: Text(
                                        '$selectedCount of $available item${available == 1 ? '' : 's'}',
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: selectedCount < available
                                        ? () {
                                            setModalState(() {
                                              final nextCounts =
                                                  Map<QuizType, int>.from(
                                                    draft.questionCountByType,
                                                  );
                                              nextCounts[type] =
                                                  selectedCount + 1;
                                              updateDraft(
                                                draft.copyWith(
                                                  questionCountByType:
                                                      nextCounts,
                                                  quizTypeIds: nextCounts.keys
                                                      .map((entry) => entry.id)
                                                      .toList(growable: false),
                                                ),
                                              );
                                            });
                                          }
                                        : null,
                                    icon: const Icon(Icons.add_rounded),
                                    tooltip: 'Increase item count',
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Unlock round summary',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            totalSelectedItems > 0
                                ? '$totalSelectedItems item${totalSelectedItems == 1 ? '' : 's'} will appear each unlock round across ${draft.quizTypes.length} quiz type${draft.quizTypes.length == 1 ? '' : 's'}.'
                                : 'Enable at least one quiz type with available items to save this lock quiz setup.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Correct answers needed to unlock: ${draft.requiredCorrectAnswers}',
                      style: theme.textTheme.labelLarge,
                    ),
                    Slider(
                      value: draft.requiredCorrectAnswers.toDouble(),
                      min: 1,
                      max: maxRequiredCorrectAnswers.toDouble(),
                      divisions: maxRequiredCorrectAnswers > 1
                          ? maxRequiredCorrectAnswers - 1
                          : null,
                      label: '${draft.requiredCorrectAnswers}',
                      onChanged: totalSelectedItems <= 0
                          ? null
                          : (value) {
                              setModalState(() {
                                updateDraft(
                                  draft.copyWith(
                                    requiredCorrectAnswers: value.round(),
                                  ),
                                );
                              });
                            },
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Quiz reappears every ${draft.relockIntervalMinutes} minute(s)',
                      style: theme.textTheme.labelLarge,
                    ),
                    Slider(
                      value: draft.relockIntervalMinutes.toDouble(),
                      min: 1,
                      max: 60,
                      divisions: 59,
                      label: '${draft.relockIntervalMinutes}m',
                      onChanged: (value) {
                        setModalState(() {
                          updateDraft(
                            draft.copyWith(
                              relockIntervalMinutes: value.round(),
                            ),
                          );
                        });
                      },
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: totalSelectedItems <= 0
                              ? null
                              : () => Navigator.of(context).pop(draft),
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
                  icon: const Icon(Icons.refresh_rounded),
                  tooltip: 'Refresh installed apps',
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _searchController,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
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
                              _subtitleForRule(rule),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: SizedBox(
                              width: 108,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  IconButton(
                                    onPressed: () => _openRuleEditor(app),
                                    icon: const Icon(Icons.edit_outlined),
                                    tooltip: 'Edit lock quiz settings',
                                  ),
                                  Switch(
                                    value: app.isLocked,
                                    onChanged: (value) =>
                                        _toggleLock(app, value),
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
        child: Icon(Icons.apps_rounded, size: 16),
      );
    }
    return CircleAvatar(
      radius: 16,
      backgroundImage: MemoryImage(bytes),
      backgroundColor: Colors.transparent,
    );
  }
}
