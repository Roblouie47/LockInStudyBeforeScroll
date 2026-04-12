import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/achievement_service.dart';
import '../../../../core/services/locked_app_quiz_service.dart';
import '../../../../core/services/achievement_unlock_feedback_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/sync_queue_service.dart';
import '../../../../core/theme/layout_tokens.dart';
import '../../../../core/widgets/app_surfaces.dart';
import '../../../../core/widgets/inline_banner_ad_slot.dart';

enum _LockedAppsViewFilter { all, locked, available }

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
  _LockedAppsViewFilter _activeFilter = _LockedAppsViewFilter.all;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _db.quizSetCatalogRevisionListenable.addListener(
      _handleQuizSetCatalogChanged,
    );
    _loadInstalledApps();
  }

  @override
  void dispose() {
    _db.quizSetCatalogRevisionListenable.removeListener(
      _handleQuizSetCatalogChanged,
    );
    _searchController
      ..removeListener(_onSearchChanged)
      ..dispose();
    super.dispose();
  }

  void _handleQuizSetCatalogChanged() {
    unawaited(_refreshStudyFilesSnapshot());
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

    final results = await Future.wait<Object?>([
      LockedAppQuizService.loadConfigs(),
      _db.getStudyFiles(),
      NativeChannelService.getLaunchableApps(),
      _db.getLockedApps(),
    ]);
    final configs = results[0] as Map<String, LockedAppQuizConfig>;
    final studyFiles = results[1] as List<StudyFileModel>;
    final installed = (results[2] as List<dynamic>)
        .map((entry) => Map<String, Object?>.from(entry as Map))
        .toList(growable: false);
    final savedRows = results[3] as List<LockedAppModel>;
    final savedByPackage = {for (final row in savedRows) row.packageName: row};

    final merged =
        installed
            .map((app) {
              final packageName =
                  (app['package_name'] as String?)?.trim() ?? '';
              final rawAppName = (app['app_name'] as String?)?.trim() ?? '';
              final appName = rawAppName.isEmpty ? packageName : rawAppName;
              final existing = savedByPackage[packageName];
              return LockedAppModel(
                id: existing?.id,
                packageName: packageName,
                appName: appName,
                isLocked: existing?.isLocked ?? false,
                temporaryUnlockUntil: existing?.temporaryUnlockUntil,
              );
            })
            .where((app) => app.packageName.isNotEmpty)
            .toList()
          ..sort(
            (a, b) =>
                a.appName.toLowerCase().compareTo(b.appName.toLowerCase()),
          );

    if (!mounted) {
      return;
    }

    setState(() {
      _ruleConfigs
        ..clear()
        ..addAll(configs);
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

  Future<void> _refreshInstalledApps() async {
    await _loadInstalledApps();
  }

  Future<void> _refreshStudyFilesSnapshot() async {
    final studyFiles = await _db.getStudyFiles();
    if (!mounted) {
      return;
    }
    setState(() {
      _studyFiles
        ..clear()
        ..addAll(studyFiles);
    });
  }

  void _setActiveFilter(_LockedAppsViewFilter filter) {
    if (_activeFilter == filter || !mounted) {
      return;
    }
    setState(() => _activeFilter = filter);
  }

  List<LockedAppModel> _appsForActiveFilter(List<LockedAppModel> apps) {
    switch (_activeFilter) {
      case _LockedAppsViewFilter.locked:
        return apps.where((app) => app.isLocked).toList(growable: false);
      case _LockedAppsViewFilter.available:
        return apps.where((app) => !app.isLocked).toList(growable: false);
      case _LockedAppsViewFilter.all:
        return apps;
    }
  }

  Future<void> _persistRuleConfigs() async {
    await LockedAppQuizService.saveConfigs(_ruleConfigs);
  }

  LockedAppQuizConfig _ruleFor(String packageName) {
    return _ruleConfigs[packageName] ?? LockedAppQuizConfig.defaultValue;
  }

  Future<void> _toggleLock(LockedAppModel app, bool shouldLock) async {
    if (app.isLocked == shouldLock) {
      return;
    }

    final updated = LockedAppModel(
      id: app.id,
      packageName: app.packageName,
      appName: app.appName,
      isLocked: shouldLock,
      temporaryUnlockUntil: app.temporaryUnlockUntil,
    );

    final currentIndex = _apps.indexWhere(
      (e) => e.packageName == app.packageName,
    );
    final previous = currentIndex >= 0 ? _apps[currentIndex] : null;
    final wasLocked = previous?.isLocked ?? app.isLocked;
    if (wasLocked == shouldLock) {
      return;
    }

    if (mounted && currentIndex >= 0) {
      setState(() {
        _apps[currentIndex] = updated;
      });
    }

    try {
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
    } catch (_) {
      if (mounted && previous != null) {
        setState(() {
          final rollbackIndex = _apps.indexWhere(
            (e) => e.packageName == previous.packageName,
          );
          if (rollbackIndex >= 0) {
            _apps[rollbackIndex] = previous;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not update lock state right now. Please try again.',
            ),
          ),
        );
      }
      return;
    }

    await _syncLockedPackages();
    if (!wasLocked && shouldLock && mounted) {
      await AchievementService.instance.recordLockedAppAdded(app.packageName);
      await AchievementUnlockFeedbackService.checkAndNotify(
        context,
        trigger: 'locked_app_toggled',
      );
    }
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

  String _subtitleForRule(LockedAppQuizConfig rule) {
    final totalItems = rule.totalItemCount;
    final typeCount = rule.quizTypes.length;
    return '${totalItems == 1 ? 'Pool: 1 item' : 'Pool: $totalItems items'} | ${typeCount == 1 ? '1 quiz type' : '$typeCount quiz types'} | ${rule.sourceFilesLabel} | Need ${rule.requiredCorrectAnswers} correct | ${rule.relockIntervalMinutes}m';
  }

  Future<void> _openRuleEditor(LockedAppModel app) async {
    final current = _ruleFor(app.packageName);
    final availableTypes = studyQuizTypes().toList(growable: false);
    final initialSourceData = await _loadLockedAppRuleEditorSourceData(_db);
    if (!mounted) {
      return;
    }
    setState(() {
      _studyFiles
        ..clear()
        ..addAll(initialSourceData.studyFiles);
    });

    final saved = await showModalBottomSheet<LockedAppQuizConfig>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return _LockedAppRuleEditorSheet(
          app: app,
          initialConfig: current,
          availableTypes: availableTypes,
          initialSourceData: initialSourceData,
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
      final icon = await NativeChannelService.getAppIcon(packageName);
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

  Widget _buildAppsList(
    ThemeData theme,
    List<LockedAppModel> visibleApps, {
    required _LockedAppsViewFilter activeFilter,
  }) {
    if (_isLoading) {
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        children: const [
          SizedBox(height: 120),
          Center(child: CircularProgressIndicator()),
          SizedBox(height: 120),
        ],
      );
    }

    if (visibleApps.isEmpty) {
      final hasSearchQuery = _query.trim().isNotEmpty;
      final emptyTitle = hasSearchQuery
          ? 'No apps match your search'
          : (activeFilter == _LockedAppsViewFilter.locked
                ? 'No locked apps yet'
                : (activeFilter == _LockedAppsViewFilter.available
                      ? 'No available apps'
                      : 'No apps found'));
      final emptyMessage = hasSearchQuery
          ? 'Try a different search or switch to another filter.'
          : (activeFilter == _LockedAppsViewFilter.locked
                ? 'Enable lock on an app to see it here.'
                : (activeFilter == _LockedAppsViewFilter.available
                      ? 'All detected apps are currently locked.'
                      : 'Try pulling down to refresh the app list.'));
      return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        children: [
          AppEmptyStateCard(
            icon: Icons.apps_outlined,
            title: emptyTitle,
            message: emptyMessage,
          ),
        ],
      );
    }

    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      cacheExtent: 720,
      itemCount: visibleApps.length,
      itemBuilder: (context, index) {
        final app = visibleApps[index];
        final rule = _ruleFor(app.packageName);
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppSectionCard(
            padding: const EdgeInsets.all(16),
            accentColor: app.isLocked
                ? theme.colorScheme.primary
                : theme.colorScheme.secondary,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _AppIcon(
                  packageName: app.packageName,
                  bytes: _iconCache[app.packageName],
                  onVisible: _loadIconIfNeeded,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              app.appName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  (app.isLocked
                                          ? theme.colorScheme.primary
                                          : theme
                                                .colorScheme
                                                .surfaceContainerHighest)
                                      .withValues(
                                        alpha: app.isLocked ? 0.12 : 1,
                                      ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              app.isLocked ? 'Locked' : 'Open',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: app.isLocked
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _subtitleForRule(rule),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _openRuleEditor(app),
                              icon: const Icon(Icons.edit_rounded),
                              label: const Text('Edit'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Switch(
                            value: app.isLocked,
                            onChanged: (value) => _toggleLock(app, value),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final filteredByLockState = _appsForActiveFilter(_apps);
    final visibleApps = _query.isEmpty
        ? filteredByLockState
        : filteredByLockState
              .where(
                (app) =>
                    app.appName.toLowerCase().contains(_query) ||
                    app.packageName.toLowerCase().contains(_query),
              )
              .toList(growable: false);
    final lockedCount = _apps.where((e) => e.isLocked).length;
    final availableCount = _apps.where((e) => !e.isLocked).length;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final mediaQuery = MediaQuery.of(context);
          final scaffoldConsumedInset = math.max(
            0.0,
            mediaQuery.size.height - constraints.maxHeight,
          );
          final keyboardInset = math.max(
            mediaQuery.viewInsets.bottom,
            scaffoldConsumedInset,
          );
          final keyboardVisible = keyboardInset > 40;
          final compactHeight = constraints.maxHeight < 420;
          final useScrollableShell = compactHeight || keyboardVisible;
          final horizontalPadding =
              AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth);
          final baseVerticalPadding =
              AppLayoutTokens.pageVerticalPaddingForWidth(screenWidth);
          final topPadding = keyboardVisible
              ? math.max(10.0, baseVerticalPadding - 8)
              : baseVerticalPadding;
          final bottomPadding = keyboardVisible ? 8.0 : baseVerticalPadding;
          final framePadding = EdgeInsets.fromLTRB(
            horizontalPadding,
            topPadding,
            horizontalPadding,
            bottomPadding,
          );
          final header = AppSectionCard(
            accentColor: theme.colorScheme.primary,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppSectionHeader(
                  eyebrow: 'Focus control',
                  title: 'Locked apps manager',
                  description: 'Choose locked apps and tune each unlock rule.',
                  icon: Icons.lock_outline_rounded,
                  accentColor: theme.colorScheme.primary,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _searchController,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Search apps to lock',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                Text('Filter apps', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _AppFilterChip(
                      filterKey: const ValueKey<String>(
                        'locked-apps-filter-all',
                      ),
                      label: 'All',
                      count: _apps.length,
                      icon: Icons.apps_rounded,
                      selected: _activeFilter == _LockedAppsViewFilter.all,
                      onTap: () => _setActiveFilter(_LockedAppsViewFilter.all),
                    ),
                    _AppFilterChip(
                      filterKey: const ValueKey<String>(
                        'locked-apps-filter-locked',
                      ),
                      label: 'Locked',
                      count: lockedCount,
                      icon: Icons.lock_rounded,
                      selected: _activeFilter == _LockedAppsViewFilter.locked,
                      onTap: () =>
                          _setActiveFilter(_LockedAppsViewFilter.locked),
                    ),
                    _AppFilterChip(
                      filterKey: const ValueKey<String>(
                        'locked-apps-filter-available',
                      ),
                      label: 'Available',
                      count: availableCount,
                      icon: Icons.lock_open_rounded,
                      selected:
                          _activeFilter == _LockedAppsViewFilter.available,
                      onTap: () =>
                          _setActiveFilter(_LockedAppsViewFilter.available),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    AppMetricPill(
                      label: 'Search results',
                      value: '${visibleApps.length}',
                      icon: Icons.filter_list_rounded,
                      accentColor: theme.colorScheme.tertiary,
                    ),
                  ],
                ),
              ],
            ),
          );
          final contentList = RefreshIndicator.adaptive(
            onRefresh: _refreshInstalledApps,
            child: _buildAppsList(
              theme,
              visibleApps,
              activeFilter: _activeFilter,
            ),
          );

          if (useScrollableShell) {
            final listHeight = keyboardVisible
                ? math.max(180.0, constraints.maxHeight * 0.62)
                : math.max(220.0, constraints.maxHeight * 0.72);
            return AppPageFrame(
              padding: framePadding,
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                children: [
                  const InlineBannerAdSlot(
                    placement: BannerAdPlacement.lockedAppsTop,
                  ),
                  header,
                  const SizedBox(height: AppLayoutTokens.compactSectionGap),
                  SizedBox(height: listHeight, child: contentList),
                ],
              ),
            );
          }

          return AppPageFrame(
            padding: framePadding,
            child: Column(
              children: [
                const InlineBannerAdSlot(
                  placement: BannerAdPlacement.lockedAppsTop,
                ),
                header,
                const SizedBox(height: AppLayoutTokens.compactSectionGap),
                Expanded(child: contentList),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LockedAppRuleEditorSourceData {
  const _LockedAppRuleEditorSourceData({
    required this.studyFiles,
    required this.availableSourceFiles,
    required this.allSourceQuestions,
  });

  final List<StudyFileModel> studyFiles;
  final List<String> availableSourceFiles;
  final List<QuestionModel> allSourceQuestions;
}

Future<_LockedAppRuleEditorSourceData> _loadLockedAppRuleEditorSourceData(
  DatabaseHelper database,
) async {
  final studyFiles = await database.getStudyFiles();
  final availableSourceFiles =
      studyFiles
          .map((file) => file.fileName.trim())
          .where((name) => name.isNotEmpty)
          .toSet()
          .toList(growable: false)
        ..sort(
          (left, right) => left.toLowerCase().compareTo(right.toLowerCase()),
        );
  final allSourceQuestions = availableSourceFiles.isEmpty
      ? const <QuestionModel>[]
      : await database.getQuestionsBySourceFiles(availableSourceFiles);
  return _LockedAppRuleEditorSourceData(
    studyFiles: studyFiles,
    availableSourceFiles: availableSourceFiles,
    allSourceQuestions: allSourceQuestions,
  );
}

Map<QuizType, int> _lockedAppAvailableCountsForSources({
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

LockedAppQuizConfig _sanitizeLockedAppDraftConfig({
  required LockedAppQuizConfig config,
  required Map<QuizType, int> availableCounts,
}) {
  return LockedAppQuizService.clampConfigToAvailability(
    config: config,
    availableCounts: availableCounts,
  ).normalizedForSourceSelection();
}

class _LockedAppRuleEditorSheet extends StatefulWidget {
  const _LockedAppRuleEditorSheet({
    required this.app,
    required this.initialConfig,
    required this.availableTypes,
    required this.initialSourceData,
  });

  final LockedAppModel app;
  final LockedAppQuizConfig initialConfig;
  final List<QuizType> availableTypes;
  final _LockedAppRuleEditorSourceData initialSourceData;

  @override
  State<_LockedAppRuleEditorSheet> createState() =>
      _LockedAppRuleEditorSheetState();
}

class _LockedAppRuleEditorSheetState extends State<_LockedAppRuleEditorSheet> {
  final DatabaseHelper _db = DatabaseHelper.instance;

  late _LockedAppRuleEditorSourceData _sourceData;
  late LockedAppQuizConfig _draft;
  Map<QuizType, int> _availableCounts = const <QuizType, int>{};
  int _removedInitialSourceCount = 0;
  int _sourceDataReloadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _sourceData = widget.initialSourceData;
    _draft = widget.initialConfig;
    _applySourceData(widget.initialSourceData, useCurrentDraft: false);
    _db.quizSetCatalogRevisionListenable.addListener(
      _handleQuizSetCatalogChanged,
    );
  }

  @override
  void dispose() {
    _db.quizSetCatalogRevisionListenable.removeListener(
      _handleQuizSetCatalogChanged,
    );
    super.dispose();
  }

  void _handleQuizSetCatalogChanged() {
    unawaited(_reloadSourceData());
  }

  Future<void> _reloadSourceData() async {
    final generation = ++_sourceDataReloadGeneration;
    final nextSourceData = await _loadLockedAppRuleEditorSourceData(_db);
    if (!mounted || generation != _sourceDataReloadGeneration) {
      return;
    }
    setState(() {
      _sourceData = nextSourceData;
      _applySourceData(nextSourceData, useCurrentDraft: true);
    });
  }

  void _applySourceData(
    _LockedAppRuleEditorSourceData sourceData, {
    required bool useCurrentDraft,
  }) {
    final initialSanitizedSourceFiles =
        LockedAppQuizService.sanitizeSourceFileSelection(
          selectedSourceFiles: widget.initialConfig.sourceFileNames,
          availableSourceFiles: sourceData.availableSourceFiles,
        );
    _removedInitialSourceCount =
        widget.initialConfig.sourceFileNames.toSet().length -
        initialSanitizedSourceFiles.length;

    final baseConfig = useCurrentDraft ? _draft : widget.initialConfig;
    final sanitizedSourceFiles =
        LockedAppQuizService.sanitizeSourceFileSelection(
          selectedSourceFiles: baseConfig.sourceFileNames,
          availableSourceFiles: sourceData.availableSourceFiles,
        );
    final availableCounts = _lockedAppAvailableCountsForSources(
      allSourceQuestions: sourceData.allSourceQuestions,
      selectedSourceFiles: sanitizedSourceFiles,
    );
    _availableCounts = availableCounts;
    _draft = _sanitizeLockedAppDraftConfig(
      config: baseConfig.copyWith(sourceFileNames: sanitizedSourceFiles),
      availableCounts: availableCounts,
    );
  }

  void _updateDraft(LockedAppQuizConfig nextDraft) {
    final sanitizedSourceFiles =
        LockedAppQuizService.sanitizeSourceFileSelection(
          selectedSourceFiles: nextDraft.sourceFileNames,
          availableSourceFiles: _sourceData.availableSourceFiles,
        );
    final availableCounts = _lockedAppAvailableCountsForSources(
      allSourceQuestions: _sourceData.allSourceQuestions,
      selectedSourceFiles: sanitizedSourceFiles,
    );
    setState(() {
      _availableCounts = availableCounts;
      _draft = _sanitizeLockedAppDraftConfig(
        config: nextDraft.copyWith(sourceFileNames: sanitizedSourceFiles),
        availableCounts: availableCounts,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalSelectedItems = _draft.totalItemCount;
    final maxRequiredCorrectAnswers = totalSelectedItems <= 0
        ? 1
        : totalSelectedItems.clamp(1, 100);
    final availableSourceFiles = _sourceData.availableSourceFiles;
    final showMultiSourceMode = _draft.sourceFileNames.length >= 2;
    final activeSourceMode = _draft.effectiveSourceMode;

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
            Text('Lock Quiz Settings', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              widget.app.appName,
              style: theme.textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 14),
            Text('Source file quiz sets', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            Text(
              'Choose the quiz sets this app can use.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (availableSourceFiles.isEmpty)
              Text(
                'No source file quiz sets are available yet. Create a quiz set in Upload first.',
                style: theme.textTheme.bodySmall,
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final maxLabelWidth = math.max(
                    120.0,
                    math.min(240.0, constraints.maxWidth - 104),
                  );
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilterChip(
                        avatar: const Icon(Icons.layers_rounded, size: 18),
                        label: const Text('All source sets'),
                        selected: _draft.sourceFileNames.isEmpty,
                        onSelected: (_) {
                          _updateDraft(
                            _draft.copyWith(sourceFileNames: const <String>[]),
                          );
                        },
                      ),
                      ...availableSourceFiles.map((fileName) {
                        final selected = _draft.sourceFileNames.contains(
                          fileName,
                        );
                        return FilterChip(
                          label: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: maxLabelWidth,
                            ),
                            child: Text(
                              fileName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              softWrap: true,
                            ),
                          ),
                          selected: selected,
                          onSelected: (value) {
                            final next = _draft.sourceFileNames.toSet();
                            if (value) {
                              next.add(fileName);
                            } else {
                              next.remove(fileName);
                            }
                            _updateDraft(
                              _draft.copyWith(
                                sourceFileNames: next.toList(growable: false),
                              ),
                            );
                          },
                        );
                      }),
                    ],
                  );
                },
              ),
            if (_removedInitialSourceCount > 0) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  _removedInitialSourceCount == 1
                      ? '1 unavailable source set was removed from this lock rule.'
                      : '$_removedInitialSourceCount unavailable source sets were removed from this lock rule.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              _draft.sourceFileNames.isEmpty
                  ? 'All source sets are active.'
                  : '${_draft.sourceFileNames.length} source set(s) selected.',
              style: theme.textTheme.bodySmall,
            ),
            if (showMultiSourceMode) ...[
              const SizedBox(height: 12),
              Text(
                'Selected quiz set order',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Choose how the selected quiz sets feed the locked quiz.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final maxLabelWidth = math.max(
                    160.0,
                    math.min(280.0, constraints.maxWidth - 48),
                  );
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: LockedAppQuizSourceMode.multiSourceModes.map((
                      mode,
                    ) {
                      return ChoiceChip(
                        key: ValueKey<String>(
                          'locked-app-source-mode-${mode.id}',
                        ),
                        selected: activeSourceMode == mode,
                        label: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: maxLabelWidth,
                          ),
                          child: Text(
                            mode.label,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            softWrap: true,
                          ),
                        ),
                        onSelected: (_) {
                          _updateDraft(_draft.copyWith(sourceMode: mode));
                        },
                      );
                    }).toList(growable: false),
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Quiz types and item limits',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Text(
              'Set how many questions each quiz type can contribute to the locked quiz pool.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            ...widget.availableTypes.map((type) {
              final available = _availableCounts[type] ?? 0;
              final enabled = _draft.itemCountFor(type) > 0;
              final selectedCount = _draft.itemCountFor(type);
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                type.label,
                                style: theme.textTheme.titleSmall?.copyWith(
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
                                  final nextCounts = Map<QuizType, int>.from(
                                    _draft.questionCountByType,
                                  );
                                  if (value) {
                                    nextCounts[type] = math.min(
                                      math.max(1, selectedCount),
                                      available,
                                    );
                                  } else {
                                    nextCounts.remove(type);
                                  }
                                  _updateDraft(
                                    _draft.copyWith(
                                      questionCountByType: nextCounts,
                                      quizTypeIds: nextCounts.keys
                                          .map((entry) => entry.id)
                                          .toList(growable: false),
                                    ),
                                  );
                                },
                        ),
                      ],
                    ),
                    if (enabled && available > 0) ...[
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final compact = constraints.maxWidth < 360;
                          final decrementButton = _RepeatableIconButton(
                            onPressed: selectedCount > 1
                                ? () {
                                    final nextCounts = Map<QuizType, int>.from(
                                      _draft.questionCountByType,
                                    );
                                    nextCounts[type] = selectedCount - 1;
                                    _updateDraft(
                                      _draft.copyWith(
                                        questionCountByType: nextCounts,
                                        quizTypeIds: nextCounts.keys
                                            .map((entry) => entry.id)
                                            .toList(growable: false),
                                      ),
                                    );
                                  }
                                : null,
                            icon: const Icon(Icons.remove_rounded),
                            tooltip: 'Decrease item count',
                          );
                          final incrementButton = _RepeatableIconButton(
                            onPressed: selectedCount < available
                                ? () {
                                    final nextCounts = Map<QuizType, int>.from(
                                      _draft.questionCountByType,
                                    );
                                    nextCounts[type] = selectedCount + 1;
                                    _updateDraft(
                                      _draft.copyWith(
                                        questionCountByType: nextCounts,
                                        quizTypeIds: nextCounts.keys
                                            .map((entry) => entry.id)
                                            .toList(growable: false),
                                      ),
                                    );
                                  }
                                : null,
                            icon: const Icon(Icons.add_rounded),
                            tooltip: 'Increase item count',
                          );
                          final countText = Text(
                            '$selectedCount of $available item${available == 1 ? '' : 's'}',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          );

                          if (compact) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Center(child: countText),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [decrementButton, incrementButton],
                                ),
                              ],
                            );
                          }

                          return Row(
                            children: [
                              decrementButton,
                              Expanded(child: Center(child: countText)),
                              incrementButton,
                            ],
                          );
                        },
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
                    'Configured quiz pool',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    totalSelectedItems > 0
                        ? '$totalSelectedItems item${totalSelectedItems == 1 ? '' : 's'} are available across ${_draft.quizTypes.length} type${_draft.quizTypes.length == 1 ? '' : 's'}. The unlock target below only controls how many correct answers are needed.'
                        : 'Choose at least one quiz type.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Correct answers needed to unlock: ${_draft.requiredCorrectAnswers}',
              style: theme.textTheme.labelLarge,
            ),
            Slider(
              value: _draft.requiredCorrectAnswers.toDouble(),
              min: 1,
              max: maxRequiredCorrectAnswers.toDouble(),
              divisions: maxRequiredCorrectAnswers > 1
                  ? maxRequiredCorrectAnswers - 1
                  : null,
              label: '${_draft.requiredCorrectAnswers}',
              onChanged: totalSelectedItems <= 0
                  ? null
                  : (value) {
                      _updateDraft(
                        _draft.copyWith(requiredCorrectAnswers: value.round()),
                      );
                    },
            ),
            const SizedBox(height: 4),
            Text(
              'This changes unlock progress only. It does not change the quiz item counts above.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            Text(
              'Quiz reappears every ${_draft.relockIntervalMinutes} minute(s)',
              style: theme.textTheme.labelLarge,
            ),
            Slider(
              value: _draft.relockIntervalMinutes.toDouble(),
              min: 1,
              max: 60,
              divisions: 59,
              label: '${_draft.relockIntervalMinutes}m',
              onChanged: (value) {
                _updateDraft(
                  _draft.copyWith(relockIntervalMinutes: value.round()),
                );
              },
            ),
            AppAdaptiveButtonGroup(
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, AppLayoutTokens.buttonHeight),
                  ),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: totalSelectedItems <= 0
                      ? null
                      : () => Navigator.of(context).pop(_draft),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, AppLayoutTokens.buttonHeight),
                  ),
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AppFilterChip extends StatelessWidget {
  const _AppFilterChip({
    required this.filterKey,
    required this.label,
    required this.count,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final Key filterKey;

  final String label;
  final int count;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      key: filterKey,
      child: ChoiceChip(
        avatar: Icon(
          icon,
          size: 16,
          color: selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
        ),
        label: Text('$label ($count)'),
        selected: selected,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        backgroundColor: colorScheme.surfaceContainerHighest,
        selectedColor: colorScheme.primaryContainer.withValues(alpha: 0.55),
        side: BorderSide(
          color: selected ? colorScheme.primary : colorScheme.outlineVariant,
          width: selected ? 1.4 : 1,
        ),
        labelStyle: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: selected ? colorScheme.primary : colorScheme.onSurface,
        ),
        onSelected: (_) => onTap(),
      ),
    );
  }
}

class _RepeatableIconButton extends StatefulWidget {
  const _RepeatableIconButton({
    required this.onPressed,
    required this.icon,
    this.tooltip,
  });

  final VoidCallback? onPressed;
  final Widget icon;
  final String? tooltip;

  @override
  State<_RepeatableIconButton> createState() => _RepeatableIconButtonState();
}

class _RepeatableIconButtonState extends State<_RepeatableIconButton> {
  static const Duration _repeatInterval = Duration(milliseconds: 90);

  Timer? _repeatTimer;

  @override
  void didUpdateWidget(covariant _RepeatableIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null) {
      _stopRepeating();
    }
  }

  @override
  void dispose() {
    _stopRepeating();
    super.dispose();
  }

  void _startRepeating() {
    if (_repeatTimer != null || widget.onPressed == null) {
      return;
    }
    widget.onPressed?.call();
    _repeatTimer = Timer.periodic(_repeatInterval, (_) {
      final onPressed = widget.onPressed;
      if (!mounted || onPressed == null) {
        _stopRepeating();
        return;
      }
      onPressed();
    });
  }

  void _stopRepeating() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerUp: (_) => _stopRepeating(),
      onPointerCancel: (_) => _stopRepeating(),
      child: IconButton(
        onPressed: widget.onPressed,
        onLongPress: widget.onPressed == null ? null : _startRepeating,
        icon: widget.icon,
        tooltip: widget.tooltip,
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
    return ClipOval(
      child: Image.memory(
        bytes,
        width: 32,
        height: 32,
        fit: BoxFit.cover,
        cacheWidth: 96,
        cacheHeight: 96,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) {
          return const CircleAvatar(
            radius: 16,
            child: Icon(Icons.apps_rounded, size: 16),
          );
        },
      ),
    );
  }
}
