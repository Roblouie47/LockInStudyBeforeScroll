import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/services/quiz_personalization_service.dart';
import '../../../core/services/quiz_source_review_service.dart';
import '../../../core/services/lock_flow_service.dart';
import '../../../core/services/locked_app_quiz_service.dart';
import '../../../core/services/native_channel_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/services/evaluation_answer_service.dart';
import '../../../core/services/achievement_service.dart';
import '../../../core/services/achievement_unlock_feedback_service.dart';
import '../../../core/services/ad_consent_service.dart';
import '../../../core/services/billing_service.dart';
import '../../../core/services/monetization_runtime_config_service.dart';
import '../../../core/services/operational_event_service.dart';
import '../../../core/services/quiz_session_service.dart';
import '../../../core/services/scoped_quiz_selection_service.dart';
import '../../../core/services/study_file_integrity_service.dart';
import '../../../core/services/sync_queue_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';

class QuizUnlockScreen extends StatefulWidget {
  const QuizUnlockScreen({
    super.key,
    required this.packageName,
    this.requiredCorrectAnswers = 3,
    this.onUnlocked,
    this.lockRequestToken,
    this.initialDifficulty,
    this.initialSourceFile,
    this.initialSourceFiles,
    this.initialQuizTypeIds,
    this.initialUnlockIntervalMinutes,
    this.enforceAssignedQuiz = false,
    this.practiceMode = false,
    this.shuffleQuestions = true,
    this.practiceQuizSetTitle,
    this.practiceQuestionCountByType,
    this.practiceQuestionLimit,
    this.frozenPracticeQuestionIds,
    this.resetPersistedSessionOnLoad = false,
  });

  final String packageName;
  final int requiredCorrectAnswers;
  final VoidCallback? onUnlocked;
  final String? lockRequestToken;
  final String? initialDifficulty;
  final String? initialSourceFile;
  final List<String>? initialSourceFiles;
  final List<String>? initialQuizTypeIds;
  final int? initialUnlockIntervalMinutes;
  final bool enforceAssignedQuiz;
  final bool practiceMode;
  final bool shuffleQuestions;
  final String? practiceQuizSetTitle;
  final Map<QuizType, int>? practiceQuestionCountByType;
  final int? practiceQuestionLimit;
  final List<int>? frozenPracticeQuestionIds;
  final bool resetPersistedSessionOnLoad;

  @override
  State<QuizUnlockScreen> createState() => _QuizUnlockScreenState();
}

class _QuizUnlockScreenState extends State<QuizUnlockScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const double _matchingAutoScrollActivationEdge = 104;
  static const double _matchingAutoScrollMinVelocity = 140;
  static const double _matchingAutoScrollMaxVelocity = 560;
  static const Set<int> _quizNativeMilestones = <int>{5, 10, 15};

  final _db = DatabaseHelper.instance;
  final _sync = SyncQueueService.instance;
  late final Future<SharedPreferences> _prefsFuture =
      SharedPreferences.getInstance();
  final _unlockMinutesController = TextEditingController();
  final _typedAnswerController = TextEditingController();
  final _quizScrollController = ScrollController();
  final _quizScrollViewKey = GlobalKey();
  Timer? _sessionPersistDebounce;
  Timer? _matchingAutoScrollTimer;

  List<QuestionModel> _questions = [];
  List<QuestionModel> _challengeQuestions = [];
  List<StudyFileModel> _availableFiles = [];
  int _correctCount = 0;
  int _questionIndex = 0;
  int? _selectedOption;
  final Set<int> _selectedMultipleOptions = <int>{};
  final Map<int, int> _matchingSelections = <int, int>{};
  bool _flashcardRevealed = false;
  bool? _flashcardRemembered;
  bool _typedAnswerHasContent = false;
  bool _isSubmitting = false;
  bool _isCompletingUnlock = false;
  bool _showingExitQuizDialog = false;
  bool _configReady = false;
  bool _initialUnlockFlowLoading = true;
  Map<String, LockedAppQuizConfig>? _pendingStrictConfigsBootstrap;
  Map<String, LockedAppQuizProgress>? _pendingStrictProgressBootstrap;
  String _selectedDifficulty = 'medium';
  String? _selectedSourceFile;
  Set<QuizType> _selectedQuizTypes = <QuizType>{};
  Set<QuizType> _lockedActivatedQuizTypes = const <QuizType>{};
  Set<String> _openConsumedQuestionKeys = const <String>{};
  Map<QuizType, int> _openRemainingAvailableCountsByType =
      const <QuizType, int>{};
  Map<QuizType, int> _openTotalAvailableCountsByType = const <QuizType, int>{};
  bool _weakTopicFocus = false;
  List<WeakTopicPerformance> _weakTopics = const [];
  String _adaptiveDifficultyHint = '';
  Duration? _emergencyCooldown;
  int _unlockIntervalMinutes = 10;
  final DateTime _sessionStartedAt = DateTime.now();
  final Map<int, Map<String, Object?>> _answerStatesByQuestionKey =
      <int, Map<String, Object?>>{};
  final Map<String, PracticeQuizQuestionProgress>
  _practiceProgressByQuestionKey = <String, PracticeQuizQuestionProgress>{};
  bool _attemptedSessionRestore = false;
  bool _handledFreshPracticeSessionReset = false;
  bool _quizSessionRecorded = false;
  bool _suspendSessionPersistence = false;
  List<QuestionModel> _practiceSessionQuestions = const <QuestionModel>[];
  bool _practiceRetryWrongOnlyRound = false;
  LockedAppQuizConfig _lockedQuizConfig = LockedAppQuizConfig.defaultValue;
  LockedAppQuizProgress _lockedQuizProgress = LockedAppQuizProgress.empty;
  LockedAppQuizSelectionResult? _lockedQuizSelection;
  LockedAppQuizScoreSummary _lockedSessionScore =
      LockedAppQuizScoreSummary.empty;
  Set<String> _lockedScopedQuestionKeys = const <String>{};
  Set<String> _lockedAllPoolQuestionKeys = const <String>{};
  Set<String> _lockedExhaustedQuestionKeys = const <String>{};
  Map<String, dynamic>? _bootstrappedSessionState;
  String _lastPersistedSessionPayloadJson = '';
  int _lockedAnsweredAcrossPoolCount = 0;
  int _lockedAnsweredAcrossPoolCountAtRoundStart = 0;
  int _lockedTotalAcrossPoolCount = 0;
  bool _lockedSharedScopeIncludesOtherApps = false;
  int _lockedAnsweredByOtherAppsCount = 0;
  Map<QuizType, int> _lockedRemainingAvailableCountsByType =
      const <QuizType, int>{};
  List<String> _assignedSourceFiles = const <String>[];
  Map<QuizType, int> _assignedQuestionCountByType = const <QuizType, int>{};
  bool _hasAssignedLockedQuizSet = false;
  int _requiredCorrectAnswersForSession = 3;
  bool _matchingDragActive = false;
  double _matchingAutoScrollVelocity = 0;
  Offset? _matchingDragGlobalPosition;
  bool _lockedReviewWrongOnlyRound = false;
  List<String> _lockedRetryWrongQuestionKeys = const <String>[];
  bool _lockRouteDisplayReported = false;
  Future<void>? _drainQuestionLoadFuture;
  bool _questionLoadQueued = false;
  bool _getNewOpenQuizItemsInFlight = false;
  Future<void> _answerPostProcessingQueue = Future<void>.value();
  bool _quizNativeAdConfigured = false;
  bool _quizNativeAdLoading = false;
  bool _quizNativeAdLoaded = false;
  int _quizNativeAdGeneration = 0;
  int? _quizNativeAdPrivacyRevision;
  NativeAd? _quizNativeAd;
  int? _quizNativeVisibleMilestone;
  final Set<int> _quizNativeShownMilestones = <int>{};
  String _quizNativeAdUnitId = '';
  final String _quizNativeSessionId =
      'quiz-native-${DateTime.now().microsecondsSinceEpoch}';
  final Set<int> _debugQuizNativeAvailableMilestones = <int>{};
  bool _debugQuizNativeForceEnabled = false;
  String _requestedSourceFilesCacheSignature = '';
  List<String> _requestedSourceFilesCache = const <String>[];
  List<StudyFileModel>? _effectiveAvailableFilesCache;
  List<StudyFileModel>? _effectiveAvailableFilesCacheSourceRef;
  List<String>? _effectiveAvailableFilesCacheRequestedRef;
  bool? _effectiveAvailableFilesCacheScopedFlag;
  List<String>? _effectiveScopedSourceFilesCache;
  String? _effectiveScopedSourceFilesCacheSelectedSource;
  List<String>? _effectiveScopedSourceFilesCacheRequestedRef;
  List<StudyFileModel>? _effectiveScopedSourceFilesCacheAvailableRef;
  bool? _effectiveScopedSourceFilesCacheStrictAssigned;
  String _openModeCandidateQuestionsCacheKey = '';
  bool _openModeCandidateQuestionsCacheReady = false;
  List<QuestionModel> _openModeCandidateQuestionsCache =
      const <QuestionModel>[];

  late final AnimationController _animationController;
  late final Animation<double> _fadeIn;

  Map<String, int> _countByQuizTypeId(Iterable<QuestionModel> questions) {
    final counts = <String, int>{};
    for (final question in questions) {
      final id = _quizTypeFor(question).id;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts;
  }

  Set<QuizType> _normalizedStudyQuizTypes(Iterable<QuizType> quizTypes) {
    return {
      for (final type in quizTypes)
        if (studyQuizTypes().contains(type)) type,
    };
  }

  Set<QuizType> _quizTypesFromRawIds(Iterable<dynamic> rawIds) {
    return _normalizedStudyQuizTypes(
      rawIds.map((value) => QuizTypeX.fromId('$value')).whereType<QuizType>(),
    );
  }

  void _debugPracticeCountTrace({
    required int rawExtractedItemCount,
    required int canonicalUniqueItemCount,
    required Map<String, int> generatedCountByType,
    required List<String> selectedQuizTypeIds,
    required int activeSessionItemCount,
    required String displayedCountSourceField,
  }) {
    if (!kDebugMode || !_isPracticeMode) {
      return;
    }
    debugPrint(
      'QuizUnlockScreen: '
      'raw_extracted_item_count=$rawExtractedItemCount '
      'canonical_unique_item_count=$canonicalUniqueItemCount '
      'generated_count_per_quiz_type=$generatedCountByType '
      'selected_quiz_type=$selectedQuizTypeIds '
      'active_session_item_count=$activeSessionItemCount '
      'displayed_count_source_field=$displayedCountSourceField '
      'displayed_count_value=$activeSessionItemCount',
    );
  }

  void _debugPracticeQuestionIds({
    required String label,
    required List<int> questionIds,
  }) {
    if (!kDebugMode || !_isPracticeMode) {
      return;
    }
    debugPrint('QuizUnlockScreen: $label=$questionIds');
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _fadeIn = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    );
    GestureBinding.instance.pointerRouter.addGlobalRoute(
      _handleGlobalPointerEvent,
    );

    _loadConfigAndQuestions();
    if (!_isPracticeMode) {
      _loadEmergencyCooldown();
      _loadUnlockInterval();
    }
    _scheduleLockRouteDisplayReport();
    unawaited(_initializeQuizNativeMilestoneAds());
  }

  @override
  void dispose() {
    _reportLockRouteDismissed();
    WidgetsBinding.instance.removeObserver(this);
    _animationController.dispose();
    _sessionPersistDebounce?.cancel();
    _matchingAutoScrollTimer?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(
      _handleGlobalPointerEvent,
    );
    if (_configReady && !_suspendSessionPersistence) {
      unawaited(_persistSessionState());
    }
    _unlockMinutesController.dispose();
    _typedAnswerController.dispose();
    _quizScrollController.dispose();
    _disposeQuizNativeAd();
    unawaited(_recordQuizSessionIfNeeded());
    super.dispose();
  }

  String get _quizModeForAnalytics {
    if (_isPracticeMode) {
      return 'practice';
    }
    return _hasStrictAssignedQuiz ? 'locked' : 'open';
  }

  String get _quizIdForAnalytics =>
      _isPracticeMode ? _sessionScopeKey : widget.packageName;

  bool get _isQuizNativeCardVisible => _quizNativeVisibleMilestone != null;

  bool get _quizNativeMilestoneFeatureEnabled {
    if (widget.lockRequestToken != null) return false;
    if (_debugQuizNativeForceEnabled) {
      return true;
    }
    return _quizNativeAdConfigured;
  }

  bool _isQuizNativeMilestoneAdReady(int milestone) {
    if (_debugQuizNativeAvailableMilestones.contains(milestone)) {
      return true;
    }
    return _quizNativeAdLoaded &&
        _quizNativeAd != null &&
        _quizNativeAdPrivacyRevision == AdConsentService.privacyRevision.value;
  }

  Future<void> _logQuizNativeEvent(
    String event, {
    required int milestone,
    String? reason,
  }) {
    return OperationalEventService.logEvent(
      event,
      fields: <String, Object?>{
        'session_id': _quizNativeSessionId,
        'quiz_id_hash': _quizIdForAnalytics.hashCode.toString(),
        'milestone': milestone,
        'mode': _quizModeForAnalytics,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason,
      },
    );
  }

  Future<void> _initializeQuizNativeMilestoneAds() async {
    if (widget.lockRequestToken != null ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    final adUnitId =
        MonetizationRuntimeConfigService.instance.config.nativeAdUnitId.trim();
    _quizNativeAdUnitId = adUnitId;
    if (adUnitId.isEmpty) {
      _quizNativeAdConfigured = false;
      return;
    }

    var entitlementActive = false;
    try {
      entitlementActive = await BillingService.hasEntitlementAccess(
        forceRefresh: false,
      );
    } catch (_) {
      entitlementActive = BillingService.adFreeEntitlementActive;
    }

    if (entitlementActive) {
      _quizNativeAdConfigured = false;
      return;
    }

    _quizNativeAdConfigured = true;
    unawaited(_loadQuizNativeAd());
  }

  Future<void> _loadQuizNativeAd() async {
    if (!_quizNativeAdConfigured ||
        _quizNativeAdLoading ||
        _quizNativeAdUnitId.isEmpty) {
      return;
    }

    _disposeQuizNativeAd();
    _quizNativeAdLoading = true;
    final generation = _quizNativeAdGeneration;
    final privacyRevision = AdConsentService.privacyRevision.value;
    final allowed = await AdConsentService.canRequestAds();
    if (!mounted || generation != _quizNativeAdGeneration) return;
    if (!allowed || privacyRevision != AdConsentService.privacyRevision.value) {
      _quizNativeAdLoading = false;
      return;
    }

    final nativeAd = NativeAd(
      adUnitId: _quizNativeAdUnitId,
      request: const AdRequest(),
      nativeTemplateStyle: NativeTemplateStyle(
        templateType: TemplateType.medium,
        mainBackgroundColor: Colors.white,
        cornerRadius: 16,
      ),
      listener: NativeAdListener(
        onAdLoaded: (ad) {
          if (!mounted || generation != _quizNativeAdGeneration) {
            ad.dispose();
            return;
          }
          if (privacyRevision != AdConsentService.privacyRevision.value) {
            _quizNativeAdLoading = false;
            ad.dispose();
            return;
          }
          _quizNativeAd = ad as NativeAd;
          _quizNativeAdPrivacyRevision = privacyRevision;
          _quizNativeAdLoaded = true;
          _quizNativeAdLoading = false;
          if (mounted) {
            setState(() {});
          }
        },
        onAdFailedToLoad: (ad, _) {
          ad.dispose();
          if (generation == _quizNativeAdGeneration) {
            _quizNativeAdLoading = false;
            _quizNativeAdLoaded = false;
          }
        },
        onAdClicked: (ad) {
          final milestone = _quizNativeVisibleMilestone;
          if (milestone != null) {
            unawaited(
              _logQuizNativeEvent(
                'quiz_native_ad_clicked',
                milestone: milestone,
              ),
            );
          }
        },
      ),
    );

    try {
      await nativeAd.load();
    } catch (_) {
      if (generation == _quizNativeAdGeneration) {
        _quizNativeAdLoading = false;
        _quizNativeAdLoaded = false;
      }
      nativeAd.dispose();
    }
  }

  void _disposeQuizNativeAd() {
    _quizNativeAdGeneration++;
    _quizNativeAdPrivacyRevision = null;
    _quizNativeAdLoaded = false;
    _quizNativeAdLoading = false;
    _quizNativeAd?.dispose();
    _quizNativeAd = null;
  }

  void _scheduleLockRouteDisplayReport() {
    if (_lockRouteDisplayReported) {
      return;
    }
    final requestToken = widget.lockRequestToken?.trim();
    if (requestToken == null || requestToken.isEmpty) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lockRouteDisplayReported) {
        return;
      }
      _lockRouteDisplayReported = true;
      unawaited(
        NativeChannelService.reportLockOverlayLaunchEvent(
          event: 'route_displayed',
          packageName: widget.packageName,
          requestToken: requestToken,
        ),
      );
    });
  }

  void _reportLockRouteDismissed() {
    final requestToken = widget.lockRequestToken?.trim();
    if (requestToken == null || requestToken.isEmpty) {
      return;
    }
    unawaited(
      NativeChannelService.reportLockOverlayLaunchEvent(
        event: 'route_dismissed',
        packageName: widget.packageName,
        requestToken: requestToken,
      ),
    );
  }

  bool get _isPracticeMode => widget.practiceMode;

  bool get _strictQuestionOnlyMode => true;

  String get _screenTitle =>
      _isPracticeMode ? 'Take a Quiz' : 'Unlock by Studying';

  String get _sessionOrderKey =>
      _isPracticeMode ? (widget.shuffleQuestions ? 'shuffle' : 'ordered') : '';

  String get _sessionStorageKey => _sessionStorageScopedKey;

  List<String> get _requestedSourceFiles {
    final assignedSignature = _assignedSourceFiles
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join('\u0001');
    final initialSignature = (widget.initialSourceFiles ?? const <String>[])
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join('\u0001');
    final signature =
        '$assignedSignature|${widget.initialSourceFile?.trim() ?? ''}|$initialSignature';
    if (signature == _requestedSourceFilesCacheSignature) {
      return _requestedSourceFilesCache;
    }

    final assigned =
        _assignedSourceFiles
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();
    if (assigned.isNotEmpty) {
      _requestedSourceFilesCacheSignature = signature;
      _requestedSourceFilesCache = assigned;
      return assigned;
    }

    final requested =
        <String>[
              ...?widget.initialSourceFiles,
              if ((widget.initialSourceFile ?? '').trim().isNotEmpty)
                widget.initialSourceFile!.trim(),
            ]
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();
    _requestedSourceFilesCacheSignature = signature;
    _requestedSourceFilesCache = requested;
    return requested;
  }

  bool get _hasScopedSourceSet =>
      _hasStrictAssignedQuiz || _requestedSourceFiles.isNotEmpty;

  bool get _hasStrictAssignedQuiz => widget.enforceAssignedQuiz;

  int get _requiredCorrectAnswers => _requiredCorrectAnswersForSession <= 0
      ? widget.requiredCorrectAnswers
      : _requiredCorrectAnswersForSession;

  int get _lockedQuizConfiguredTotal {
    final configuredCounts = _assignedQuestionCountByType.isNotEmpty
        ? _assignedQuestionCountByType
        : _lockedQuizProgress.activeQuestionCountByType.isNotEmpty
        ? _lockedQuizProgress.activeQuestionCountByType
        : _lockedQuizConfig.questionCountByType;
    final total = configuredCounts.values.fold<int>(
      0,
      (sum, value) => sum + (value > 0 ? value : 0),
    );
    if (total > 0) {
      return total;
    }
    return _lockedQuizConfig.totalItemCount;
  }

  ({
    int answeredInConfiguredPoolCount,
    int answeredAcrossDisplayPoolCount,
    int totalAcrossDisplayPoolCount,
    int answeredByOtherAppsCount,
  })
  _calculateLockedPoolProgress({
    required Set<String> configuredPoolQuestionKeys,
    required Set<String> sharedScopeQuestionKeys,
    required Set<String> exhaustedQuestionKeys,
    required Set<String> packageExhaustedQuestionKeys,
  }) {
    final answeredInConfiguredPoolCount = configuredPoolQuestionKeys
        .where(exhaustedQuestionKeys.contains)
        .length;
    final answeredByOtherAppsCount = sharedScopeQuestionKeys
        .where(
          (questionKey) =>
              exhaustedQuestionKeys.contains(questionKey) &&
              !packageExhaustedQuestionKeys.contains(questionKey),
        )
        .length;
    final displayPoolQuestionKeys = sharedScopeQuestionKeys.isNotEmpty
        ? sharedScopeQuestionKeys
        : configuredPoolQuestionKeys;
    final answeredAcrossDisplayPoolCount = displayPoolQuestionKeys
        .where(exhaustedQuestionKeys.contains)
        .length;
    return (
      answeredInConfiguredPoolCount: answeredInConfiguredPoolCount,
      answeredAcrossDisplayPoolCount: answeredAcrossDisplayPoolCount,
      totalAcrossDisplayPoolCount: displayPoolQuestionKeys.length,
      answeredByOtherAppsCount: answeredByOtherAppsCount,
    );
  }

  bool _lockedQuestionKeyMapEquals(
    Map<QuizType, Set<String>> left,
    Map<QuizType, Set<String>> right,
  ) {
    if (left.length != right.length) {
      return false;
    }
    for (final entry in left.entries) {
      if (!setEquals(entry.value, right[entry.key] ?? const <String>{})) {
        return false;
      }
    }
    return true;
  }

  int get _lockedQuizCompletedCount {
    final completedKeys = _lockedExhaustedQuestionKeys.isNotEmpty
        ? _lockedExhaustedQuestionKeys
        : _lockedQuizProgress.attemptedQuestionKeys;
    final scopedKeys = _lockedScopedQuestionKeys;
    final completed = scopedKeys.isEmpty
        ? completedKeys.length
        : completedKeys.where(scopedKeys.contains).length;
    final total = _lockedQuizConfiguredTotal;
    if (total <= 0) {
      return completed;
    }
    if (completed <= 0) {
      return 0;
    }
    if (completed >= total) {
      return total;
    }
    return completed;
  }

  int get _lockedQuizTotalAcrossPool {
    if (_lockedTotalAcrossPoolCount > 0) {
      return _lockedTotalAcrossPoolCount;
    }
    if (_lockedAllPoolQuestionKeys.isNotEmpty) {
      return _lockedAllPoolQuestionKeys.length;
    }
    return _lockedQuizConfiguredTotal;
  }

  int get _lockedQuizAnsweredAcrossPool {
    final total = _lockedQuizTotalAcrossPool;
    final fallback = _lockedQuizCompletedCount;
    if (total <= 0) {
      return fallback;
    }
    final answered =
        _lockedAnsweredAcrossPoolCount > 0 || _lockedTotalAcrossPoolCount > 0
        ? _lockedAnsweredAcrossPoolCount
        : fallback;
    return answered.clamp(0, total);
  }

  bool get _isFullLockedQuizCompleted =>
      _hasStrictAssignedQuiz &&
      !_isPracticeMode &&
      _lockedQuizConfiguredTotal > 0 &&
      _lockedQuizCompletedCount >= _lockedQuizConfiguredTotal;

  Map<QuizType, int> get _requestedPracticeQuestionCountByType => {
    for (final entry
        in (widget.practiceQuestionCountByType ?? const <QuizType, int>{})
            .entries)
      if (entry.value > 0) entry.key: entry.value,
  };

  List<int> get _frozenPracticeQuestionIds {
    final seen = <int>{};
    final ids = <int>[];
    for (final value in widget.frozenPracticeQuestionIds ?? const <int>[]) {
      if (value <= 0 || !seen.add(value)) {
        continue;
      }
      ids.add(value);
    }
    return ids;
  }

  bool get _hasFrozenPracticeQuestionIds =>
      _isPracticeMode && _frozenPracticeQuestionIds.isNotEmpty;

  String get _sessionScopeKey {
    final practiceTypeCounts = _requestedPracticeQuestionCountByType;
    final typeIds =
        ((_assignedQuestionCountByType.isNotEmpty
                    ? _assignedQuestionCountByType.keys
                          .map((type) => type.id)
                          .toList(growable: false)
                    : practiceTypeCounts.isNotEmpty
                    ? practiceTypeCounts.keys
                          .map((type) => type.id)
                          .toList(growable: false)
                    : widget.initialQuizTypeIds) ??
                const <String>[])
            .map((value) => value.trim().toLowerCase())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();
    final typeCounts =
        ((_assignedQuestionCountByType.isNotEmpty
                    ? _assignedQuestionCountByType.entries
                    : practiceTypeCounts.entries)
                .toList(growable: false)
              ..sort((left, right) => left.key.id.compareTo(right.key.id)))
            .map((entry) => '${entry.key.id}:${entry.value}')
            .join(',');

    final parts = <String>[
      widget.packageName.trim().toLowerCase(),
      _sessionOrderKey,
      widget.initialDifficulty?.trim().toLowerCase() ?? '',
      _unlockIntervalMinutes.toString(),
      widget.practiceQuestionLimit?.toString() ?? '',
      _isPracticeMode
          ? 'practice'
          : (widget.enforceAssignedQuiz ? 'locked' : 'open'),
      _requestedSourceFiles.join(','),
      typeIds.join(','),
      typeCounts,
    ];
    return base64Url.encode(utf8.encode(parts.join('|')));
  }

  String get _sessionStorageScopedKey =>
      'quiz_unlock_session_$_sessionScopeKey';

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _persistSessionState();
    }
  }

  void _scheduleSessionPersist() {
    if (!_configReady || _suspendSessionPersistence) {
      return;
    }
    _sessionPersistDebounce?.cancel();
    _sessionPersistDebounce = Timer(const Duration(milliseconds: 260), () {
      _sessionPersistDebounce = null;
      unawaited(_persistSessionState());
    });
  }

  void _handleTypedAnswerChanged(String value) {
    final nextHasContent = value.trim().isNotEmpty;
    if (_typedAnswerHasContent != nextHasContent && mounted) {
      setState(() => _typedAnswerHasContent = nextHasContent);
    }
    _scheduleSessionPersist();
  }

  Future<Map<String, dynamic>?> _readSessionState() async {
    final prefs = await _prefsFuture;
    final raw = prefs.getString(_sessionStorageKey);
    if (raw == null || raw.isEmpty) {
      _lastPersistedSessionPayloadJson = '';
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _lastPersistedSessionPayloadJson = raw;
        return decoded;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> _persistSessionState() async {
    if (!_configReady || _suspendSessionPersistence) {
      return;
    }

    final payload = <String, Object?>{
      'difficulty': _selectedDifficulty,
      'selected_source_file': _selectedSourceFile,
      'selected_quiz_type_ids': _selectedQuizTypes
          .map((e) => e.id)
          .toList(growable: false),
      'open_consumed_question_keys': _openConsumedQuestionKeys.toList(
        growable: false,
      )..sort(),
      'unlock_interval_minutes': _unlockIntervalMinutes,
      'question_index': _questionIndex,
      'correct_count': _correctCount,
      'selected_option': _selectedOption,
      'selected_multiple_options': _selectedMultipleOptions.toList(
        growable: false,
      )..sort(),
      'matching_selections': {
        for (final entry in _matchingSelections.entries)
          entry.key.toString(): entry.value,
      },
      'typed_answer_text': _typedAnswerController.text,
      'flashcard_revealed': _flashcardRevealed,
      'flashcard_remembered': _flashcardRemembered,
      'challenge_question_ids': _challengeQuestions
          .map((q) => q.id)
          .whereType<int>()
          .toList(growable: false),
      'practice_pool_question_ids': _practiceSessionQuestions
          .map((q) => q.id)
          .whereType<int>()
          .toList(growable: false),
      'practice_retry_wrong_only_round': _practiceRetryWrongOnlyRound,
      'locked_review_wrong_only_round': _lockedReviewWrongOnlyRound,
      'locked_retry_wrong_question_keys': _lockedRetryWrongQuestionKeys,
      'locked_activated_quiz_type_ids':
          _lockedActivatedQuizTypes
              .map((type) => type.id)
              .toList(growable: false)
            ..sort(),
      'answer_states': {
        for (final entry in _answerStatesByQuestionKey.entries)
          entry.key.toString(): entry.value,
      },
      'practice_progress': {
        for (final entry in _practiceProgressByQuestionKey.entries)
          entry.key.toString(): entry.value.toJson(),
      },
      'answer_selections': {
        for (final entry in _answerStatesByQuestionKey.entries)
          if (entry.value['selected_index'] is int)
            entry.key.toString(): entry.value['selected_index'],
      },
    };

    final payloadJson = jsonEncode(payload);
    if (payloadJson == _lastPersistedSessionPayloadJson) {
      return;
    }

    final prefs = await _prefsFuture;
    await prefs.setString(_sessionStorageKey, payloadJson);
    _lastPersistedSessionPayloadJson = payloadJson;
  }

  Future<void> _clearSessionState({bool suspendPersistence = false}) async {
    _sessionPersistDebounce?.cancel();
    _sessionPersistDebounce = null;
    _bootstrappedSessionState = null;
    if (suspendPersistence) {
      _suspendSessionPersistence = true;
    }
    final prefs = await _prefsFuture;
    await prefs.remove(_sessionStorageKey);
    _lastPersistedSessionPayloadJson = '';
  }

  Future<void> _loadUnlockInterval() async {
    if (_isPracticeMode) {
      return;
    }
    final initialMinutes = widget.initialUnlockIntervalMinutes?.clamp(1, 240);
    if (initialMinutes != null) {
      if (!mounted) {
        return;
      }
      setState(() => _unlockIntervalMinutes = initialMinutes);
      _unlockMinutesController.text = initialMinutes.toString();
      return;
    }

    final saved = await LockFlowService.getUnlockIntervalMinutes();
    if (!mounted) {
      return;
    }
    setState(() => _unlockIntervalMinutes = saved);
    _unlockMinutesController.text = saved.toString();
  }

  void _applyUnlockInterval(int minutes) {
    final normalized = minutes < 1 ? 1 : minutes;
    setState(() => _unlockIntervalMinutes = normalized);
    _unlockMinutesController.text = normalized.toString();
  }

  Future<void> _onUnlockMinutesSubmitted(String raw) async {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 1 || parsed > 240) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid interval from 1 to 240 minutes.'),
        ),
      );
      _unlockMinutesController.text = _unlockIntervalMinutes.toString();
      return;
    }
    _applyUnlockInterval(parsed);
    await LockFlowService.setUnlockIntervalMinutes(parsed);
  }

  Future<void> _loadEmergencyCooldown() async {
    if (_isPracticeMode) {
      return;
    }
    final cooldown = await LockFlowService.emergencyUnlockCooldownRemaining();
    if (!mounted) {
      return;
    }
    setState(() => _emergencyCooldown = cooldown);
  }

  void _resetAnswerReactionState() {
    // Reaction overlays were removed from the quiz flow.
  }

  Future<void> _loadConfigAndQuestions() async {
    _suspendSessionPersistence = false;
    _initialUnlockFlowLoading = true;
    _bootstrappedSessionState = null;
    final strictAssignedSession = _hasStrictAssignedQuiz && !_isPracticeMode;
    Future<List<StudyFileModel>>? deferredStudyFilesFuture;
    List<StudyFileModel> preloadedStrictFiles = const <StudyFileModel>[];
    Set<QuizType> activatedLockedQuizTypes = const <QuizType>{};

    if (strictAssignedSession) {
      final lockedPayload = await Future.wait<Object?>([
        LockedAppQuizService.loadConfigs(),
        LockedAppQuizService.loadAllProgress(),
      ]);
      final allLockedConfigs =
          lockedPayload[0] as Map<String, LockedAppQuizConfig>;
      final storedLockedConfig =
          allLockedConfigs[widget.packageName] ??
          LockedAppQuizConfig.defaultValue;
      _hasAssignedLockedQuizSet = allLockedConfigs.containsKey(
        widget.packageName,
      );
      final allLockedProgress =
          lockedPayload[1] as Map<String, LockedAppQuizProgress>;
      _pendingStrictConfigsBootstrap = allLockedConfigs;
      _pendingStrictProgressBootstrap = allLockedProgress;
      final lockedProgress =
          allLockedProgress[widget.packageName] ?? LockedAppQuizProgress.empty;
      final lockedConfig = LockedAppQuizService.resolveEffectiveConfig(
        baseConfig: storedLockedConfig,
        progress: lockedProgress,
      );
      activatedLockedQuizTypes = LockedAppQuizService.resolveActivatedQuizTypes(
        baseConfig: storedLockedConfig,
        progress: lockedProgress,
      );
      final sharedScopePackages =
          LockedAppQuizService.resolveSharedScopePackages(
            packageName: widget.packageName,
            configs: allLockedConfigs,
            sourceFileNames: storedLockedConfig.sourceFileNames,
          );
      _lockedQuizConfig = lockedConfig;
      _lockedQuizProgress = lockedProgress;
      _lockedExhaustedQuestionKeys =
          LockedAppQuizService.aggregateExhaustedQuestionKeysForPackages(
            allLockedProgress,
            sharedScopePackages,
          );
      _lockedSharedScopeIncludesOtherApps = sharedScopePackages.any(
        (name) => name != widget.packageName,
      );
      _assignedSourceFiles = lockedConfig.sourceFileNames;
      _assignedQuestionCountByType = lockedConfig.questionCountByType;
      _requiredCorrectAnswersForSession = lockedConfig.requiredCorrectAnswers;
      _unlockIntervalMinutes = lockedConfig.relockIntervalMinutes;

      if (_requestedSourceFiles.isEmpty) {
        preloadedStrictFiles = await _db.getStudyFiles();
      } else {
        deferredStudyFilesFuture = _db.getStudyFiles();
      }
    } else {
      _hasAssignedLockedQuizSet = false;
      _requiredCorrectAnswersForSession = widget.requiredCorrectAnswers;
      _pendingStrictConfigsBootstrap = null;
      _pendingStrictProgressBootstrap = null;
    }

    if (_hasFrozenPracticeQuestionIds) {
      _debugPracticeQuestionIds(
        label: 'frozen_question_ids',
        questionIds: _frozenPracticeQuestionIds,
      );
    }

    if (_isPracticeMode &&
        widget.resetPersistedSessionOnLoad &&
        !_handledFreshPracticeSessionReset) {
      _handledFreshPracticeSessionReset = true;
      await _clearSessionState();
      _attemptedSessionRestore = true;
    }

    if (strictAssignedSession) {
      if (!mounted) {
        return;
      }

      final strictRequestedTypes = _assignedQuestionCountByType.isNotEmpty
          ? _assignedQuestionCountByType.keys.toSet()
          : _lockedQuizConfig.quizTypes;
      final initialUnlockMinutes = widget.initialUnlockIntervalMinutes?.clamp(
        1,
        240,
      );

      setState(() {
        if (preloadedStrictFiles.isNotEmpty) {
          _availableFiles = preloadedStrictFiles;
        }
        _selectedDifficulty = (widget.initialDifficulty ?? 'medium')
            .toLowerCase();
        _selectedSourceFile = null;
        _selectedQuizTypes = strictRequestedTypes.isNotEmpty
            ? strictRequestedTypes
            : Set<QuizType>.from(allQuizTypes());
        _lockedActivatedQuizTypes = _normalizedStudyQuizTypes(
          activatedLockedQuizTypes.isNotEmpty
              ? activatedLockedQuizTypes
              : strictRequestedTypes,
        );
        _openConsumedQuestionKeys = const <String>{};
        _unlockIntervalMinutes = initialUnlockMinutes ?? _unlockIntervalMinutes;
        _requiredCorrectAnswersForSession = _requiredCorrectAnswers.clamp(
          1,
          math.max(
            1,
            _assignedQuestionCountByType.values.fold<int>(
              0,
              (sum, value) => sum + value,
            ),
          ),
        );
        _configReady = true;
      });
      _unlockMinutesController.text = _unlockIntervalMinutes.toString();

      try {
        await _loadQuestions();
        if (deferredStudyFilesFuture != null) {
          final deferredFiles = await deferredStudyFilesFuture;
          if (mounted) {
            setState(() => _availableFiles = deferredFiles);
          } else {
            _availableFiles = deferredFiles;
          }
        }
        unawaited(_refreshAdaptiveSignals());
      } finally {
        if (mounted) {
          setState(() => _initialUnlockFlowLoading = false);
        } else {
          _initialUnlockFlowLoading = false;
        }
      }
      return;
    }

    final bootstrapPayload = await Future.wait<Object?>([
      _db.getStudyFiles(),
      OnboardingService.getProgress(),
      _readSessionState(),
    ]);
    final files = bootstrapPayload[0] as List<StudyFileModel>;
    final progress = bootstrapPayload[1] as OnboardingProgress;
    final persisted = bootstrapPayload[2] as Map<String, dynamic>?;
    _bootstrappedSessionState = persisted;
    final isFirstTimeUser =
        !progress.uploaded && !progress.generated && !progress.unlocked;
    if (!mounted) {
      return;
    }

    final persistedDifficulty = (persisted?['difficulty'] as String?)
        ?.trim()
        .toLowerCase();
    final persistedSourceFile = (persisted?['selected_source_file'] as String?)
        ?.trim();
    final persistedTypeIds =
        (persisted?['selected_quiz_type_ids'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
    final persistedOpenConsumedQuestionKeys =
        (persisted?['open_consumed_question_keys'] as List<dynamic>? ??
                const <dynamic>[])
            .map((value) => '$value'.trim())
            .where((value) => value.isNotEmpty)
            .toSet();
    final persistedUnlockMinutes =
        (persisted?['unlock_interval_minutes'] as num?)?.toInt();
    final requestedSourceFiles = _requestedSourceFiles.toSet();
    final requestedPracticeTypeCounts = _requestedPracticeQuestionCountByType;
    final initialRequestedQuizTypes =
        ((_assignedQuestionCountByType.isNotEmpty
                    ? _assignedQuestionCountByType.keys
                          .map((type) => type.id)
                          .toList(growable: false)
                    : requestedPracticeTypeCounts.isNotEmpty
                    ? requestedPracticeTypeCounts.keys
                          .map((type) => type.id)
                          .toList(growable: false)
                    : widget.initialQuizTypeIds) ??
                const <String>[])
            .map(QuizTypeX.fromId)
            .whereType<QuizType>()
            .where((type) => studyQuizTypes().contains(type))
            .toSet();
    final initialSourceFile = (widget.initialSourceFile ?? '').trim().isEmpty
        ? null
        : widget.initialSourceFile!.trim();
    final canUsePersistedSource =
        persistedSourceFile != null &&
        persistedSourceFile.isNotEmpty &&
        (requestedSourceFiles.isEmpty ||
            requestedSourceFiles.contains(persistedSourceFile));
    final defaultSourceFile = strictAssignedSession
        ? null
        : canUsePersistedSource
        ? persistedSourceFile
        : requestedSourceFiles.length == 1
        ? requestedSourceFiles.first
        : (initialSourceFile != null &&
              (requestedSourceFiles.isEmpty ||
                  requestedSourceFiles.contains(initialSourceFile)))
        ? initialSourceFile
        : null;
    final sanitizedSourceFile =
        StudyFileIntegrityService.sanitizeSelectedFileName(
          defaultSourceFile,
          availableFiles: files,
          allowedFileNames: requestedSourceFiles,
        );
    final initialUnlockMinutes = widget.initialUnlockIntervalMinutes?.clamp(
      1,
      240,
    );

    setState(() {
      _availableFiles = files;
      _selectedDifficulty =
          persistedDifficulty ??
          (widget.initialDifficulty ?? 'medium').toLowerCase();
      _selectedSourceFile = _isPracticeMode ? sanitizedSourceFile : null;
      _lockedActivatedQuizTypes = const <QuizType>{};
      _selectedQuizTypes = initialRequestedQuizTypes.isNotEmpty
          ? Set<QuizType>.from(initialRequestedQuizTypes)
          : isFirstTimeUser
          ? <QuizType>{}
          : Set<QuizType>.from(allQuizTypes());
      _openConsumedQuestionKeys = !_isPracticeMode && !_hasStrictAssignedQuiz
          ? persistedOpenConsumedQuestionKeys
          : const <String>{};

      if (persistedTypeIds.isNotEmpty) {
        final restored = persistedTypeIds
            .map(QuizTypeX.fromId)
            .whereType<QuizType>()
            .where((type) => studyQuizTypes().contains(type))
            .toSet();
        if (restored.isNotEmpty) {
          _selectedQuizTypes = restored;
        }
      }

      _unlockIntervalMinutes =
          persistedUnlockMinutes?.clamp(1, 240) ??
          initialUnlockMinutes ??
          _unlockIntervalMinutes;
      _requiredCorrectAnswersForSession = _requiredCorrectAnswers.clamp(
        1,
        math.max(
          1,
          _assignedQuestionCountByType.values.fold<int>(
            0,
            (sum, value) => sum + value,
          ),
        ),
      );

      _configReady = true;
    });
    _unlockMinutesController.text = _unlockIntervalMinutes.toString();
    try {
      if (_hasStrictAssignedQuiz && !_isPracticeMode) {
        await _loadQuestions();
        unawaited(_refreshAdaptiveSignals());
      } else {
        await _refreshAdaptiveSignals();
        await _loadQuestions();
      }
    } finally {
      if (mounted) {
        setState(() => _initialUnlockFlowLoading = false);
      } else {
        _initialUnlockFlowLoading = false;
      }
    }
  }

  Future<void> _refreshAdaptiveSignals() async {
    final weakTopics = _isPracticeMode
        ? await QuizPersonalizationService.getWeakTopics()
        : const <WeakTopicPerformance>[];
    final suggestion =
        await QuizPersonalizationService.suggestDifficultyForWeakAreas(
          _selectedDifficulty,
        );
    if (!mounted) {
      return;
    }
    setState(() {
      _weakTopics = weakTopics;
      _adaptiveDifficultyHint = suggestion;
    });
  }

  Future<List<QuestionModel>> _loadScopedSourceQuestions(
    List<String> sourceFiles,
  ) async {
    if (sourceFiles.isEmpty) {
      return const <QuestionModel>[];
    }
    return _db.getQuestionsBySourceFiles(sourceFiles);
  }

  List<String> _effectiveScopedSourceFiles() {
    final requestedSourceFiles = _requestedSourceFiles;
    final selectedSource = _selectedSourceFile?.trim();
    final strictAssigned = _hasStrictAssignedQuiz;
    if (_effectiveScopedSourceFilesCache != null &&
        _effectiveScopedSourceFilesCacheStrictAssigned == strictAssigned &&
        _effectiveScopedSourceFilesCacheSelectedSource == selectedSource &&
        identical(
          _effectiveScopedSourceFilesCacheRequestedRef,
          requestedSourceFiles,
        ) &&
        identical(
          _effectiveScopedSourceFilesCacheAvailableRef,
          _availableFiles,
        )) {
      return _effectiveScopedSourceFilesCache!;
    }

    late final List<String> resolvedFiles;
    if (_hasStrictAssignedQuiz) {
      if (requestedSourceFiles.isNotEmpty) {
        resolvedFiles = requestedSourceFiles;
      } else {
        resolvedFiles =
            _availableFiles
                .map((file) => file.fileName.trim())
                .where((value) => value.isNotEmpty)
                .toSet()
                .toList(growable: false)
              ..sort();
      }
    } else if (selectedSource != null &&
        selectedSource.isNotEmpty &&
        (requestedSourceFiles.isEmpty ||
            requestedSourceFiles.contains(selectedSource))) {
      resolvedFiles = <String>[selectedSource];
    } else if (requestedSourceFiles.isNotEmpty) {
      resolvedFiles = requestedSourceFiles;
    } else {
      resolvedFiles = const <String>[];
    }

    _effectiveScopedSourceFilesCache = resolvedFiles;
    _effectiveScopedSourceFilesCacheStrictAssigned = strictAssigned;
    _effectiveScopedSourceFilesCacheSelectedSource = selectedSource;
    _effectiveScopedSourceFilesCacheRequestedRef = requestedSourceFiles;
    _effectiveScopedSourceFilesCacheAvailableRef = _availableFiles;
    return resolvedFiles;
  }

  Map<QuizType, int> _effectiveLockedQuestionPoolCounts(
    Set<QuizType> selectedTypes,
  ) {
    final configuredCounts = _assignedQuestionCountByType.isNotEmpty
        ? _assignedQuestionCountByType
        : _lockedQuizProgress.activeQuestionCountByType.isNotEmpty
        ? _lockedQuizProgress.activeQuestionCountByType
        : _lockedQuizConfig.questionCountByType;
    if (configuredCounts.isNotEmpty) {
      return {
        for (final entry in configuredCounts.entries)
          if (selectedTypes.contains(entry.key) && entry.value > 0)
            entry.key: entry.value,
      };
    }
    if (selectedTypes.isEmpty) {
      return const <QuizType, int>{};
    }
    return {
      for (final type in selectedTypes)
        if (studyQuizTypes().contains(type)) type: 1,
    };
  }

  List<QuestionModel> _prepareChallengeQuestions(
    List<QuestionModel> questions,
  ) {
    final practiceLimit = widget.practiceQuestionLimit;
    return QuizSessionService.prepareChallengeQuestions(
      questions: questions,
      practiceMode: _isPracticeMode,
      shuffleQuestions: widget.shuffleQuestions,
      maxQuestionCount: _isPracticeMode
          ? (practiceLimit != null && practiceLimit > 0 ? practiceLimit : null)
          : (widget.requiredCorrectAnswers > 0
                ? widget.requiredCorrectAnswers
                : null),
    );
  }

  List<QuestionModel> _resolveFrozenPracticeQuestions(
    List<QuestionModel> candidates,
  ) {
    final frozenIds = _frozenPracticeQuestionIds;
    if (frozenIds.isEmpty) {
      return const <QuestionModel>[];
    }

    final deduplicatedCandidates =
        QuizSessionService.deduplicateSessionQuestions(candidates);
    final byId = <int, QuestionModel>{
      for (final question in deduplicatedCandidates)
        if (question.id != null) question.id!: question,
    };

    final selected = <QuestionModel>[];
    for (final id in frozenIds) {
      final question = byId[id];
      if (question != null) {
        selected.add(question);
      }
    }

    final resolved = QuizSessionService.deduplicateSessionQuestions(selected);
    if (!widget.shuffleQuestions) {
      return resolved;
    }

    final shuffled = List<QuestionModel>.from(resolved);
    shuffled.shuffle();
    return shuffled;
  }

  int? _nextUnmasteredQuestionIndex(int startIndex) {
    if (!_hasStrictAssignedQuiz || _isPracticeMode) {
      return null;
    }
    final masteredKeys = _lockedQuizProgress.masteredQuestionKeys;
    for (var index = startIndex; index < _challengeQuestions.length; index++) {
      final key = _overallQuestionKey(_challengeQuestions[index]);
      if (!masteredKeys.contains(key)) {
        return index;
      }
    }
    return null;
  }

  void _invalidateOpenModeCandidateQuestionsCache() {
    _openModeCandidateQuestionsCacheKey = '';
    _openModeCandidateQuestionsCacheReady = false;
    _openModeCandidateQuestionsCache = const <QuestionModel>[];
  }

  Future<void> _loadQuestions() {
    _questionLoadQueued = true;
    final existingDrain = _drainQuestionLoadFuture;
    if (existingDrain != null) {
      return existingDrain;
    }

    final drainFuture = _drainQueuedQuestionLoads();
    _drainQuestionLoadFuture = drainFuture;
    return drainFuture;
  }

  Future<void> _drainQueuedQuestionLoads() async {
    try {
      while (_questionLoadQueued) {
        _questionLoadQueued = false;
        await _loadQuestionsOnce();
      }
    } finally {
      _drainQuestionLoadFuture = null;
    }
  }

  Future<void> _loadQuestionsOnce() async {
    _invalidateOpenModeCandidateQuestionsCache();
    final effectiveDifficulty = _selectedDifficulty == 'exact'
        ? 'exact'
        : (_adaptiveDifficultyHint.isEmpty
              ? _selectedDifficulty
              : _adaptiveDifficultyHint);
    final selectedTypes = _selectedQuizTypes.isEmpty
        ? allQuizTypes()
        : _selectedQuizTypes;
    List<QuestionModel> questions;
    LockedAppQuizSelectionResult? lockedSelection;
    Set<QuizType>? nextSelectedQuizTypesOverride;
    String? nextSelectedDifficultyOverride;
    LockedAppQuizConfig? nextLockedQuizConfig;
    Map<QuizType, int>? nextAssignedQuestionCountByType;
    int? nextRequiredCorrectAnswersForSession;
    Map<QuizType, int>? nextRemainingCountsByType;
    Map<QuizType, int>? nextOpenRemainingCountsByType;
    Map<QuizType, int>? nextOpenTotalCountsByType;
    List<QuestionModel>? preselectedPracticeQuestions;
    List<QuestionModel>? nextOpenRemainingQuestions;
    Set<String>? nextLockedAllPoolQuestionKeys;
    Set<String>? nextLockedExhaustedQuestionKeys;
    Set<QuizType>? nextLockedActivatedQuizTypes;
    int? nextLockedAnsweredAcrossPoolCount;
    int? nextLockedTotalAcrossPoolCount;
    bool? nextLockedSharedScopeIncludesOtherApps;
    int? nextLockedAnsweredByOtherAppsCount;
    LockedAppQuizProgress? nextLockedProgress;
    var rawExtractedItemCount = 0;
    var canonicalUniqueItemCount = 0;
    var generatedCountByTypeForLog = <String, int>{};

    if (_hasScopedSourceSet) {
      final effectiveSourceFiles = _effectiveScopedSourceFiles();
      final scopedQuestions = await _loadScopedSourceQuestions(
        effectiveSourceFiles,
      );
      rawExtractedItemCount = scopedQuestions.length;
      canonicalUniqueItemCount = QuizSessionService.deduplicateSessionQuestions(
        scopedQuestions,
      ).length;
      if (_hasStrictAssignedQuiz && !_isPracticeMode) {
        final bootstrapConfigs = _pendingStrictConfigsBootstrap;
        final bootstrapProgress = _pendingStrictProgressBootstrap;
        late final Map<String, LockedAppQuizConfig> allLockedConfigs;
        late final Map<String, LockedAppQuizProgress> allLockedProgress;
        if (bootstrapConfigs != null && bootstrapProgress != null) {
          allLockedConfigs = bootstrapConfigs;
          allLockedProgress = bootstrapProgress;
          _pendingStrictConfigsBootstrap = null;
          _pendingStrictProgressBootstrap = null;
        } else {
          final lockedPayload = await Future.wait<Object?>([
            LockedAppQuizService.loadConfigs(),
            LockedAppQuizService.loadAllProgress(),
          ]);
          allLockedConfigs =
              lockedPayload[0] as Map<String, LockedAppQuizConfig>;
          allLockedProgress =
              lockedPayload[1] as Map<String, LockedAppQuizProgress>;
        }
        final storedLockedConfig =
            allLockedConfigs[widget.packageName] ??
            LockedAppQuizConfig.defaultValue;
        final storedLockedConfigIdentity =
            LockedAppQuizService.configuredPoolIdentity(storedLockedConfig);
        final packageProgress =
            allLockedProgress[widget.packageName] ??
            LockedAppQuizProgress.empty;
        final persistedLockedConfig =
            LockedAppQuizService.resolveEffectiveConfig(
              baseConfig: storedLockedConfig,
              progress: packageProgress,
            );
        final persistedActivatedLockedQuizTypes =
            LockedAppQuizService.resolveActivatedQuizTypes(
              baseConfig: storedLockedConfig,
              progress: packageProgress,
            );
        final sharedScopePackages =
            LockedAppQuizService.resolveSharedScopePackages(
              packageName: widget.packageName,
              configs: allLockedConfigs,
              sourceFileNames: effectiveSourceFiles,
            );
        nextLockedSharedScopeIncludesOtherApps = sharedScopePackages.any(
          (name) => name != widget.packageName,
        );
        final attemptedQuestionKeys =
            LockedAppQuizService.aggregateAttemptedQuestionKeysForPackages(
              allLockedProgress,
              sharedScopePackages,
            );
        final exhaustedQuestionKeys =
            LockedAppQuizService.aggregateExhaustedQuestionKeysForPackages(
              allLockedProgress,
              sharedScopePackages,
            );
        nextLockedExhaustedQuestionKeys = exhaustedQuestionKeys;
        final packageExhaustedQuestionKeys = <String>{
          ...packageProgress.attemptedQuestionKeys,
          ...packageProgress.masteredQuestionKeys,
        };

        final lockedTypes = persistedLockedConfig.questionCountByType.isNotEmpty
            ? persistedLockedConfig.questionCountByType.keys.toSet()
            : persistedLockedConfig.quizTypes;
        nextLockedActivatedQuizTypes = _normalizedStudyQuizTypes(<QuizType>{
          ...persistedActivatedLockedQuizTypes,
          ..._lockedActivatedQuizTypes,
          ...lockedTypes,
        });
        final requestedCounts = <QuizType, int>{
          for (final entry in persistedLockedConfig.questionCountByType.entries)
            if (lockedTypes.contains(entry.key) && entry.value > 0)
              entry.key: entry.value,
        };
        final effectiveConfig = LockedAppQuizService.clampConfigToAvailability(
          config: persistedLockedConfig.copyWith(
            quizTypeIds: requestedCounts.keys.map((type) => type.id).toList(),
            questionCountByType: requestedCounts,
          ),
          availableCounts: LockedAppQuizService.availableCountsByType(
            scopedQuestions,
            quizTypes: requestedCounts.keys,
          ),
        );
        nextLockedQuizConfig = effectiveConfig;
        nextAssignedQuestionCountByType = effectiveConfig.questionCountByType;
        nextRequiredCorrectAnswersForSession =
            effectiveConfig.requiredCorrectAnswers;
        nextSelectedQuizTypesOverride = effectiveConfig.quizTypes;

        nextRemainingCountsByType = LockedAppQuizService.remainingCountsByType(
          questions: scopedQuestions,
          attemptedQuestionKeys: attemptedQuestionKeys,
          masteredQuestionKeys: exhaustedQuestionKeys,
          quizTypes: studyQuizTypes(),
        );
        final canReusePersistedLockedPools =
            packageProgress.activeQuestionCountSeedIdentity.isEmpty ||
            packageProgress.activeQuestionCountSeedIdentity ==
                storedLockedConfigIdentity;
        final configuredPoolIdentity =
            LockedAppQuizService.configuredPoolIdentity(effectiveConfig);
        final persistedCurrentPoolQuestionKeys =
            packageProgress.currentPoolIdentity == configuredPoolIdentity
            ? packageProgress.currentPoolQuestionKeys
            : const <String>{};
        final persistedCurrentPoolQuestionKeysByType =
            canReusePersistedLockedPools
            ? packageProgress.poolQuestionKeysByType
            : const <QuizType, Set<String>>{};
        lockedSelection = LockedAppQuizService.selectQuestions(
          questions: scopedQuestions,
          config: effectiveConfig,
          masteredQuestionKeys: exhaustedQuestionKeys,
          attemptedQuestionKeys: attemptedQuestionKeys,
          currentPoolQuestionKeys: persistedCurrentPoolQuestionKeys,
          currentPoolQuestionKeysByType: persistedCurrentPoolQuestionKeysByType,
          shuffleQuestions: widget.shuffleQuestions,
        );
        final configuredPoolQuestionKeys = lockedSelection.poolQuestionKeys;
        final sharedScopeQuestionKeys = scopedQuestions
            .map(LockedAppQuizService.questionKey)
            .toSet();
        nextLockedAllPoolQuestionKeys = sharedScopeQuestionKeys;
        final progressMetrics = _calculateLockedPoolProgress(
          configuredPoolQuestionKeys: configuredPoolQuestionKeys,
          sharedScopeQuestionKeys: sharedScopeQuestionKeys,
          exhaustedQuestionKeys: exhaustedQuestionKeys,
          packageExhaustedQuestionKeys: packageExhaustedQuestionKeys,
        );
        nextLockedAnsweredAcrossPoolCount =
            progressMetrics.answeredAcrossDisplayPoolCount;
        nextLockedTotalAcrossPoolCount =
            progressMetrics.totalAcrossDisplayPoolCount;
        nextLockedAnsweredByOtherAppsCount =
            progressMetrics.answeredByOtherAppsCount;
        questions = scopedQuestions
            .where(
              (question) =>
                  effectiveConfig.quizTypes.contains(_quizTypeFor(question)),
            )
            .toList(growable: false);

        final remainingAcrossPoolCount = math.max(
          0,
          lockedSelection.totalPoolCount -
              progressMetrics.answeredInConfiguredPoolCount,
        );
        final mergedPoolQuestionKeysByType = <QuizType, Set<String>>{
          if (canReusePersistedLockedPools)
            for (final entry in packageProgress.poolQuestionKeysByType.entries)
              if (!effectiveConfig.quizTypes.contains(entry.key))
                entry.key: entry.value,
          for (final entry in lockedSelection.poolQuestionKeysByType.entries)
            entry.key: entry.value,
        };
        final snapshot = packageProgress
            .withActiveQuizSelection(
              questionCountByType: effectiveConfig.questionCountByType,
              baseConfigIdentity: storedLockedConfigIdentity,
              activatedQuizTypes: nextLockedActivatedQuizTypes,
            )
            .withCurrentPool(
              questionKeys: configuredPoolQuestionKeys,
              questionKeysByType: mergedPoolQuestionKeysByType,
              poolIdentity: configuredPoolIdentity,
            )
            .withPoolSnapshot(
              answeredCount: progressMetrics.answeredInConfiguredPoolCount,
              totalPoolCount: lockedSelection.totalPoolCount,
              remainingPoolCount: remainingAcrossPoolCount,
              poolExhausted: remainingAcrossPoolCount <= 0,
            );
        nextLockedProgress = snapshot;

        final snapshotChanged =
            !mapEquals(
              snapshot.activeQuestionCountByType,
              packageProgress.activeQuestionCountByType,
            ) ||
            !setEquals(
              snapshot.activatedQuizTypes,
              packageProgress.activatedQuizTypes,
            ) ||
            snapshot.activeQuestionCountSeedIdentity !=
                packageProgress.activeQuestionCountSeedIdentity ||
            snapshot.currentPoolIdentity !=
                packageProgress.currentPoolIdentity ||
            snapshot.currentPoolQuestionKeys.length !=
                packageProgress.currentPoolQuestionKeys.length ||
            !snapshot.currentPoolQuestionKeys.containsAll(
              packageProgress.currentPoolQuestionKeys,
            ) ||
            !_lockedQuestionKeyMapEquals(
              snapshot.poolQuestionKeysByType,
              packageProgress.poolQuestionKeysByType,
            ) ||
            snapshot.answeredCountSnapshot !=
                packageProgress.answeredCountSnapshot ||
            snapshot.totalPoolCountSnapshot !=
                packageProgress.totalPoolCountSnapshot ||
            snapshot.remainingPoolCountSnapshot !=
                packageProgress.remainingPoolCountSnapshot ||
            snapshot.currentPoolExhausted !=
                packageProgress.currentPoolExhausted;
        if (snapshotChanged) {
          await LockedAppQuizService.saveProgress(widget.packageName, snapshot);
        }
      } else if (_hasFrozenPracticeQuestionIds) {
        final frozenPracticeQuestions = _resolveFrozenPracticeQuestions(
          scopedQuestions,
        );
        preselectedPracticeQuestions = frozenPracticeQuestions;
        questions = frozenPracticeQuestions;
        final frozenTypes = frozenPracticeQuestions.map(_quizTypeFor).toSet();
        if (frozenTypes.isNotEmpty) {
          nextSelectedQuizTypesOverride = frozenTypes;
        }
      } else {
        final selection = ScopedQuizSelectionService.selectQuestions(
          candidates: scopedQuestions,
          selectedQuizTypes: selectedTypes,
          preferredDifficulty: effectiveDifficulty,
          enforceQuizTypes: false,
        );
        questions = selection.questions;
        if (_isPracticeMode &&
            _requestedPracticeQuestionCountByType.isNotEmpty) {
          final effectivePracticeCounts = <QuizType, int>{
            for (final entry in _requestedPracticeQuestionCountByType.entries)
              if ((selection.appliedQuizTypes.isEmpty ||
                      selection.appliedQuizTypes.contains(entry.key)) &&
                  questions.any(
                    (question) => matchesQuizType(question, entry.key),
                  ))
                entry.key: entry.value,
          };
          preselectedPracticeQuestions =
              QuizSessionService.preparePracticeQuestionsForTypeCounts(
                questions: questions,
                questionCountByType: effectivePracticeCounts,
                shuffleQuestions: widget.shuffleQuestions,
              );
          questions = preselectedPracticeQuestions;
          if (effectivePracticeCounts.isNotEmpty) {
            nextSelectedQuizTypesOverride = effectivePracticeCounts.keys
                .toSet();
          }
        }
        if (selection.usedQuizTypeFallback &&
            selection.appliedQuizTypes.isNotEmpty) {
          nextSelectedQuizTypesOverride = selection.appliedQuizTypes;
        }
        if (selection.usedDifficultyFallback &&
            selection.appliedDifficulty.isNotEmpty) {
          nextSelectedDifficultyOverride = selection.appliedDifficulty;
        }
      }
    } else {
      final rawQuestions = await _db.getQuestions(
        difficulty: effectiveDifficulty,
        sourceFile: _isPracticeMode ? _selectedSourceFile : null,
      );
      questions = rawQuestions
          .where((q) => selectedTypes.any((type) => matchesQuizType(q, type)))
          .toList();
      rawExtractedItemCount = questions.length;
      canonicalUniqueItemCount = QuizSessionService.deduplicateSessionQuestions(
        questions,
      ).length;
    }

    if (_isPracticeMode && _weakTopicFocus) {
      questions = QuizPersonalizationService.filterWeakTopicQuestions(
        questions,
        _weakTopics,
      );
    }
    if (!_isPracticeMode && !_hasStrictAssignedQuiz) {
      final openAvailability = _computeOpenQuizTypeAvailability(
        poolQuestions: questions,
        consumedQuestionKeys: _openConsumedQuestionKeys,
        selectedTypes: nextSelectedQuizTypesOverride ?? selectedTypes,
      );
      nextOpenTotalCountsByType = openAvailability.totalByType;
      nextOpenRemainingCountsByType = openAvailability.remainingByType;
      nextOpenRemainingQuestions = openAvailability.remainingQuestions;
      questions = QuizSessionService.deduplicateSessionQuestions(questions);
    }
    generatedCountByTypeForLog = _countByQuizTypeId(questions);

    if (!mounted) {
      return;
    }

    final picked =
        lockedSelection?.questions ??
        preselectedPracticeQuestions ??
        _prepareChallengeQuestions(
          (!_isPracticeMode && !_hasStrictAssignedQuiz)
              ? (nextOpenRemainingQuestions ?? questions)
              : questions,
        );
    final deduplicatedPicked = QuizSessionService.deduplicateSessionQuestions(
      picked,
    );

    List<QuestionModel> nextChallengeQuestions = deduplicatedPicked;
    List<QuestionModel> nextPracticeSessionQuestions = _isPracticeMode
        ? List<QuestionModel>.from(deduplicatedPicked)
        : const <QuestionModel>[];
    var nextQuestionIndex = 0;
    var nextCorrectCount = 0;
    int? nextSelectedOption;
    final nextSelectedMultipleOptions = <int>{};
    final nextMatchingSelections = <int, int>{};
    var nextFlashcardRevealed = false;
    bool? nextFlashcardRemembered;
    var nextTypedAnswer = '';
    var nextAnswerStates = <int, Map<String, Object?>>{};
    var nextPracticeRetryWrongOnlyRound = false;
    var nextPracticeProgress = <String, PracticeQuizQuestionProgress>{};
    var nextLockedReviewWrongOnlyRound = false;
    List<String> nextLockedRetryWrongQuestionKeys = const <String>[];

    if (!_attemptedSessionRestore) {
      _attemptedSessionRestore = true;
      var persisted = _bootstrappedSessionState;
      _bootstrappedSessionState = null;
      persisted ??= await _readSessionState();
      final persistedLockedActivatedQuizTypes = _quizTypesFromRawIds(
        persisted?['locked_activated_quiz_type_ids'] as List<dynamic>? ??
            const <dynamic>[],
      );
      if (_hasStrictAssignedQuiz &&
          !_isPracticeMode &&
          persistedLockedActivatedQuizTypes.isNotEmpty) {
        nextLockedActivatedQuizTypes = _normalizedStudyQuizTypes(<QuizType>{
          ...(nextLockedActivatedQuizTypes ?? const <QuizType>{}),
          ...persistedLockedActivatedQuizTypes,
        });
      }
      final savedPracticePoolIds =
          (persisted?['practice_pool_question_ids'] as List<dynamic>? ??
                  const <dynamic>[])
              .map((e) => (e as num?)?.toInt())
              .whereType<int>()
              .toList(growable: false);
      final savedChallengeIds =
          (persisted?['challenge_question_ids'] as List<dynamic>? ?? const [])
              .map((e) => (e as num?)?.toInt())
              .whereType<int>()
              .toList(growable: false);

      if (_isPracticeMode) {
        nextPracticeRetryWrongOnlyRound =
            persisted?['practice_retry_wrong_only_round'] == true;
        final rawPracticeProgress = persisted?['practice_progress'];
        if (rawPracticeProgress is Map) {
          nextPracticeProgress = {
            for (final entry in rawPracticeProgress.entries)
              if ('${entry.key}'.trim().isNotEmpty && entry.value is Map)
                '${entry.key}'.trim(): PracticeQuizQuestionProgress.fromJson(
                  Map<String, Object?>.from(entry.value as Map),
                ),
          };
        }
      } else if (_hasStrictAssignedQuiz) {
        nextLockedReviewWrongOnlyRound =
            persisted?['locked_review_wrong_only_round'] == true;
        nextLockedRetryWrongQuestionKeys = _normalizeQuestionKeyList(
          persisted?['locked_retry_wrong_question_keys'] as List<dynamic>? ??
              const <dynamic>[],
        );
      }

      if (savedChallengeIds.isNotEmpty) {
        final byId = {
          for (final q in questions)
            if (q.id != null) q.id!: q,
        };
        if (_isPracticeMode && savedPracticePoolIds.isNotEmpty) {
          final restoredPool = <QuestionModel>[];
          for (final id in savedPracticePoolIds) {
            final q = byId[id];
            if (q != null) {
              restoredPool.add(q);
            }
          }
          if (restoredPool.isNotEmpty) {
            nextPracticeSessionQuestions =
                QuizSessionService.deduplicateSessionQuestions(restoredPool);
          }
        }
        final restored = <QuestionModel>[];
        for (final id in savedChallengeIds) {
          final q = byId[id];
          if (q != null) {
            restored.add(q);
          }
        }
        if (restored.isNotEmpty) {
          nextChallengeQuestions =
              QuizSessionService.deduplicateSessionQuestions(restored);
          if (nextLockedReviewWrongOnlyRound &&
              nextLockedRetryWrongQuestionKeys.isEmpty) {
            nextLockedRetryWrongQuestionKeys = nextChallengeQuestions
                .map(_overallQuestionKey)
                .toList(growable: false);
          }
          final savedIndex =
              (persisted?['question_index'] as num?)?.toInt() ?? 0;
          final savedCorrect =
              (persisted?['correct_count'] as num?)?.toInt() ?? 0;
          final savedSelected = (persisted?['selected_option'] as num?)
              ?.toInt();
          final savedMultiple =
              (persisted?['selected_multiple_options'] as List<dynamic>? ??
                      const <dynamic>[])
                  .map((value) => (value as num?)?.toInt())
                  .whereType<int>()
                  .where((value) => value >= 0 && value <= 3)
                  .toSet();
          final savedFlashcardRevealed =
              persisted?['flashcard_revealed'] as bool? ?? false;
          final savedFlashcardRemembered =
              persisted?['flashcard_remembered'] as bool?;
          final savedTypedAnswer =
              (persisted?['typed_answer_text'] as String?) ?? '';
          final rawMatchingSelections = persisted?['matching_selections'];

          final restoredCount = nextChallengeQuestions.length;
          nextQuestionIndex = savedIndex.clamp(0, restoredCount - 1);
          nextCorrectCount = savedCorrect.clamp(0, restoredCount);
          nextSelectedOption =
              (savedSelected != null &&
                  savedSelected >= 0 &&
                  savedSelected <= 3)
              ? savedSelected
              : null;
          nextSelectedMultipleOptions.addAll(savedMultiple);
          nextFlashcardRevealed = savedFlashcardRevealed;
          nextFlashcardRemembered = savedFlashcardRemembered;
          nextTypedAnswer = savedTypedAnswer;
          if (rawMatchingSelections is Map) {
            for (final entry in rawMatchingSelections.entries) {
              final left = int.tryParse('${entry.key}');
              final right = (entry.value as num?)?.toInt();
              if (left != null && right != null && left >= 0 && right >= 0) {
                nextMatchingSelections[left] = right;
              }
            }
          }

          final rawStates = persisted?['answer_states'];
          if (rawStates is Map) {
            nextAnswerStates = {
              for (final entry in rawStates.entries)
                if (int.tryParse('${entry.key}') != null && entry.value is Map)
                  int.parse('${entry.key}'): Map<String, Object?>.from(
                    entry.value as Map,
                  ),
            };
          } else {
            final rawAnswers = persisted?['answer_selections'];
            if (rawAnswers is Map) {
              nextAnswerStates = {
                for (final entry in rawAnswers.entries)
                  if (int.tryParse('${entry.key}') != null &&
                      (entry.value as num?)?.toInt() != null)
                    int.parse('${entry.key}'): <String, Object?>{
                      'selected_index': (entry.value as num).toInt(),
                      'is_correct': false,
                    },
              };
            }
          }
        }
      }
    }

    final selectedQuizTypesForLog =
        (nextSelectedQuizTypesOverride ?? selectedTypes)
            .map((type) => type.id)
            .toList(growable: false)
          ..sort();
    _debugPracticeCountTrace(
      rawExtractedItemCount: rawExtractedItemCount,
      canonicalUniqueItemCount: canonicalUniqueItemCount,
      generatedCountByType: generatedCountByTypeForLog,
      selectedQuizTypeIds: selectedQuizTypesForLog,
      activeSessionItemCount: nextChallengeQuestions.length,
      displayedCountSourceField: 'challenge_questions_length',
    );
    _debugPracticeQuestionIds(
      label: 'final_active_question_ids',
      questionIds: nextChallengeQuestions
          .map((question) => question.id)
          .whereType<int>()
          .toList(growable: false),
    );

    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      final activeStrictTypes = _normalizedStudyQuizTypes(<QuizType>{
        ...(nextAssignedQuestionCountByType?.keys ?? const <QuizType>{}),
        ...(nextLockedQuizConfig?.quizTypes ?? const <QuizType>{}),
        ..._lockedQuizConfig.quizTypes,
        ...(nextSelectedQuizTypesOverride ?? const <QuizType>{}),
      });
      nextLockedActivatedQuizTypes = _normalizedStudyQuizTypes(<QuizType>{
        ...(nextLockedActivatedQuizTypes ?? const <QuizType>{}),
        ...activeStrictTypes,
      });
    }

    setState(() {
      _resetAnswerReactionState();
      _questions = questions;
      _challengeQuestions = nextChallengeQuestions;
      _correctCount = nextCorrectCount;
      _questionIndex = nextQuestionIndex;
      _selectedOption = nextSelectedOption;
      _selectedMultipleOptions
        ..clear()
        ..addAll(nextSelectedMultipleOptions);
      _matchingSelections
        ..clear()
        ..addAll(nextMatchingSelections);
      _flashcardRevealed = nextFlashcardRevealed;
      _flashcardRemembered = nextFlashcardRemembered;
      _typedAnswerHasContent = nextTypedAnswer.trim().isNotEmpty;
      _isSubmitting = false;
      _answerStatesByQuestionKey
        ..clear()
        ..addAll(nextAnswerStates);
      _practiceProgressByQuestionKey
        ..clear()
        ..addAll(nextPracticeProgress);
      _practiceSessionQuestions = nextPracticeSessionQuestions;
      _practiceRetryWrongOnlyRound = nextPracticeRetryWrongOnlyRound;
      _lockedQuizSelection = lockedSelection;
      if (nextLockedProgress != null) {
        _lockedQuizProgress = nextLockedProgress;
      }
      if (_hasStrictAssignedQuiz && !_isPracticeMode) {
        _lockedReviewWrongOnlyRound = nextLockedReviewWrongOnlyRound;
        _lockedRetryWrongQuestionKeys = nextLockedRetryWrongQuestionKeys;
        _lockedScopedQuestionKeys =
            lockedSelection?.poolQuestionKeys ?? const <String>{};
        _lockedAllPoolQuestionKeys =
            nextLockedAllPoolQuestionKeys ?? _lockedAllPoolQuestionKeys;
        _lockedExhaustedQuestionKeys =
            nextLockedExhaustedQuestionKeys ?? _lockedExhaustedQuestionKeys;
        _lockedAnsweredAcrossPoolCount =
            nextLockedAnsweredAcrossPoolCount ?? _lockedAnsweredAcrossPoolCount;
        _lockedAnsweredAcrossPoolCountAtRoundStart =
            nextLockedAnsweredAcrossPoolCount ??
            _lockedAnsweredAcrossPoolCountAtRoundStart;
        _lockedTotalAcrossPoolCount =
            nextLockedTotalAcrossPoolCount ?? _lockedTotalAcrossPoolCount;
        _lockedSharedScopeIncludesOtherApps =
            nextLockedSharedScopeIncludesOtherApps ??
            _lockedSharedScopeIncludesOtherApps;
        _lockedAnsweredByOtherAppsCount =
            nextLockedAnsweredByOtherAppsCount ??
            _lockedAnsweredByOtherAppsCount;
        _lockedActivatedQuizTypes = _normalizedStudyQuizTypes(
          nextLockedActivatedQuizTypes ??
              <QuizType>{
                ..._lockedActivatedQuizTypes,
                ..._lockedQuizConfig.quizTypes,
              },
        );
      } else {
        _lockedReviewWrongOnlyRound = false;
        _lockedRetryWrongQuestionKeys = const <String>[];
        _lockedScopedQuestionKeys = const <String>{};
        _lockedAllPoolQuestionKeys = const <String>{};
        _lockedExhaustedQuestionKeys = const <String>{};
        _lockedAnsweredAcrossPoolCount = 0;
        _lockedAnsweredAcrossPoolCountAtRoundStart = 0;
        _lockedTotalAcrossPoolCount = 0;
        _lockedSharedScopeIncludesOtherApps = false;
        _lockedAnsweredByOtherAppsCount = 0;
        _lockedActivatedQuizTypes = const <QuizType>{};
      }
      if (!_isPracticeMode && !_hasStrictAssignedQuiz) {
        _openTotalAvailableCountsByType =
            nextOpenTotalCountsByType ?? const <QuizType, int>{};
        _openRemainingAvailableCountsByType =
            nextOpenRemainingCountsByType ?? const <QuizType, int>{};
      } else {
        _openConsumedQuestionKeys = const <String>{};
        _openTotalAvailableCountsByType = const <QuizType, int>{};
        _openRemainingAvailableCountsByType = const <QuizType, int>{};
      }
      if (nextSelectedQuizTypesOverride != null) {
        _selectedQuizTypes = nextSelectedQuizTypesOverride;
      }
      if (nextSelectedDifficultyOverride != null) {
        _selectedDifficulty = nextSelectedDifficultyOverride;
      }
      if (nextLockedQuizConfig != null) {
        _lockedQuizConfig = nextLockedQuizConfig;
      }
      if (nextAssignedQuestionCountByType != null) {
        _assignedQuestionCountByType = nextAssignedQuestionCountByType;
      }
      if (nextRequiredCorrectAnswersForSession != null) {
        _requiredCorrectAnswersForSession =
            nextRequiredCorrectAnswersForSession;
      }
      if (nextRemainingCountsByType != null) {
        _lockedRemainingAvailableCountsByType = nextRemainingCountsByType;
      } else if (!_hasStrictAssignedQuiz || _isPracticeMode) {
        _lockedRemainingAvailableCountsByType = const <QuizType, int>{};
      }
    });
    _typedAnswerController.text = nextTypedAnswer;
    _lockedSessionScore = _buildLockedSessionScoreSummary(
      nextChallengeQuestions,
      nextAnswerStates,
    );

    await _persistSessionState();

    _animationController.forward(from: 0);
  }

  void _startNewRound() {
    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      _attemptedSessionRestore = false;
      unawaited(_clearSessionState().then((_) => _loadQuestions()));
      return;
    }
    final next = _prepareChallengeQuestions(
      (!_isPracticeMode && !_hasStrictAssignedQuiz)
          ? _remainingOpenQuestionsFromCurrentPool()
          : _questions,
    );
    setState(() {
      _resetAnswerReactionState();
      if (_isPracticeMode) {
        _practiceSessionQuestions = next;
        _practiceProgressByQuestionKey.clear();
        _practiceRetryWrongOnlyRound = false;
      }
      _challengeQuestions = next;
      _correctCount = 0;
      _questionIndex = 0;
      _selectedOption = null;
      _selectedMultipleOptions.clear();
      _matchingSelections.clear();
      _flashcardRevealed = false;
      _flashcardRemembered = null;
      _typedAnswerHasContent = false;
      _isSubmitting = false;
      _isCompletingUnlock = false;
      _lockedReviewWrongOnlyRound = false;
      _lockedRetryWrongQuestionKeys = const <String>[];
      _answerStatesByQuestionKey.clear();
      _lockedSessionScore = LockedAppQuizScoreSummary.empty;
    });
    _typedAnswerController.clear();
    _scheduleSessionPersist();
    _animationController.forward(from: 0);
  }

  int _questionKey(QuestionModel question, int index) {
    return question.id ?? (question.noteId * 100000 + index);
  }

  String _overallQuestionKey(QuestionModel question) {
    return QuizSessionService.sessionQuestionKey(question);
  }

  PracticeQuizProgressSummary _practiceOverallSummary() {
    return QuizSessionService.summarizePracticeProgress(
      sessionQuestions: _practiceSessionQuestions,
      progressByQuestionKey: _practiceProgressByQuestionKey,
      questionKeyFor: _overallQuestionKey,
      quizTypeFor: _quizTypeFor,
    );
  }

  Future<void> _startPracticeContinuationRound({
    required bool retryWrongOnly,
  }) async {
    final sessionQuestions = _practiceSessionQuestions;
    final nextRound = QuizSessionService.preparePracticeContinuationQuestions(
      sessionQuestions: sessionQuestions,
      progressByQuestionKey: _practiceProgressByQuestionKey,
      questionKeyFor: _overallQuestionKey,
      retryWrongOnly: retryWrongOnly,
      shuffleQuestions: widget.shuffleQuestions,
      maxQuestionCount: widget.practiceQuestionLimit,
    );
    if (nextRound.isEmpty) {
      await _persistSessionState();
      return;
    }

    setState(() {
      _resetAnswerReactionState();
      _challengeQuestions = nextRound;
      _practiceRetryWrongOnlyRound = retryWrongOnly;
      _correctCount = 0;
      _questionIndex = 0;
      _selectedOption = null;
      _selectedMultipleOptions.clear();
      _matchingSelections.clear();
      _flashcardRevealed = false;
      _flashcardRemembered = null;
      _typedAnswerHasContent = false;
      _isSubmitting = false;
      _isCompletingUnlock = false;
      _answerStatesByQuestionKey.clear();
      _lockedSessionScore = LockedAppQuizScoreSummary.empty;
    });
    _typedAnswerController.clear();
    await _persistSessionState();
    _animationController.forward(from: 0);
  }

  List<QuestionModel> _wrongQuestionsForCurrentRound() {
    final wrongQuestions = <QuestionModel>[];
    for (var index = 0; index < _challengeQuestions.length; index++) {
      final question = _challengeQuestions[index];
      final state = _answerStateForQuestion(question, index);
      if (state == null || _answerStateIsCorrect(state)) {
        continue;
      }
      wrongQuestions.add(question);
    }
    return QuizSessionService.deduplicateSessionQuestions(wrongQuestions);
  }

  List<String> _normalizeQuestionKeyList(Iterable<dynamic> rawKeys) {
    final normalizedKeys = <String>[];
    final seen = <String>{};
    for (final rawKey in rawKeys) {
      final key = '$rawKey'.trim();
      if (key.isEmpty || !seen.add(key)) {
        continue;
      }
      normalizedKeys.add(key);
    }
    return normalizedKeys;
  }

  List<QuestionModel> _questionsForOverallKeys(Iterable<String> questionKeys) {
    final orderedKeys = _normalizeQuestionKeyList(questionKeys);
    if (orderedKeys.isEmpty) {
      return const <QuestionModel>[];
    }

    final questionByKey = <String, QuestionModel>{
      for (final question in QuizSessionService.deduplicateSessionQuestions(
        _questions,
      ))
        _overallQuestionKey(question): question,
    };
    final resolvedQuestions = <QuestionModel>[];
    for (final questionKey in orderedKeys) {
      final question = questionByKey[questionKey];
      if (question != null) {
        resolvedQuestions.add(question);
      }
    }
    return QuizSessionService.deduplicateSessionQuestions(resolvedQuestions);
  }

  List<String> _buildLockedRetryWrongQuestionKeys() {
    if (!_hasStrictAssignedQuiz || _isPracticeMode) {
      return const <String>[];
    }

    final configuredPoolQuestionKeys =
        _lockedQuizProgress.currentPoolQuestionKeys.isNotEmpty
        ? _lockedQuizProgress.currentPoolQuestionKeys
        : (_lockedScopedQuestionKeys.isNotEmpty
              ? _lockedScopedQuestionKeys
              : _challengeQuestions.map(_overallQuestionKey).toSet());
    if (configuredPoolQuestionKeys.isEmpty) {
      return const <String>[];
    }

    final attemptedQuestionKeys = _lockedQuizProgress.attemptedQuestionKeys;
    final masteredQuestionKeys = _lockedQuizProgress.masteredQuestionKeys;
    final pendingWrongQuestionKeys = <String>[];
    for (final question in QuizSessionService.deduplicateSessionQuestions(
      _questions,
    )) {
      final questionKey = _overallQuestionKey(question);
      if (!configuredPoolQuestionKeys.contains(questionKey) ||
          !attemptedQuestionKeys.contains(questionKey) ||
          masteredQuestionKeys.contains(questionKey)) {
        continue;
      }
      pendingWrongQuestionKeys.add(questionKey);
    }
    return pendingWrongQuestionKeys;
  }

  Future<List<String>> _captureLockedRetryWrongQuestionKeys() async {
    final pendingWrongQuestionKeys = _buildLockedRetryWrongQuestionKeys();
    if (listEquals(pendingWrongQuestionKeys, _lockedRetryWrongQuestionKeys)) {
      return pendingWrongQuestionKeys;
    }

    setState(() {
      _lockedRetryWrongQuestionKeys = pendingWrongQuestionKeys;
    });
    await _persistSessionState();
    return pendingWrongQuestionKeys;
  }

  Future<bool> _startLockedWrongAnswerRetryRound() async {
    if (!_hasStrictAssignedQuiz || _isPracticeMode) {
      return false;
    }

    final retryWrongQuestionKeys = _lockedRetryWrongQuestionKeys.isNotEmpty
        ? _lockedRetryWrongQuestionKeys
        : _buildLockedRetryWrongQuestionKeys();
    final persistedWrongQuestions = _questionsForOverallKeys(
      retryWrongQuestionKeys,
    );
    final fallbackWrongQuestions = persistedWrongQuestions.isEmpty
        ? _wrongQuestionsForCurrentRound()
        : const <QuestionModel>[];
    final wrongQuestions = persistedWrongQuestions.isNotEmpty
        ? persistedWrongQuestions
        : fallbackWrongQuestions;
    if (wrongQuestions.isEmpty) {
      return false;
    }
    final nextRetryWrongQuestionKeys = wrongQuestions
        .map(_overallQuestionKey)
        .toList(growable: false);

    setState(() {
      _resetAnswerReactionState();
      _lockedReviewWrongOnlyRound = true;
      _lockedRetryWrongQuestionKeys = nextRetryWrongQuestionKeys;
      _challengeQuestions = wrongQuestions;
      _correctCount = 0;
      _questionIndex = 0;
      _selectedOption = null;
      _selectedMultipleOptions.clear();
      _matchingSelections.clear();
      _flashcardRevealed = false;
      _flashcardRemembered = null;
      _typedAnswerHasContent = false;
      _isSubmitting = false;
      _isCompletingUnlock = false;
      _answerStatesByQuestionKey.clear();
      _lockedSessionScore = LockedAppQuizScoreSummary.empty;
    });
    _typedAnswerController.clear();
    await _persistSessionState();
    _animationController.forward(from: 0);
    return true;
  }

  LockedAppQuizScoreSummary _buildLockedSessionScoreSummary(
    List<QuestionModel> questions,
    Map<int, Map<String, Object?>> answerStates,
  ) {
    var summary = LockedAppQuizScoreSummary.empty;
    for (var index = 0; index < questions.length; index++) {
      final question = questions[index];
      final state = answerStates[_questionKey(question, index)];
      final isCorrect = state?['is_correct'] == true;
      if (state == null) {
        continue;
      }
      summary = summary.recordAttempt(
        type: _quizTypeFor(question),
        isCorrect: isCorrect,
      );
    }
    return summary;
  }

  List<StudyFileModel> _linkedReviewSourceFiles(QuestionModel currentQuestion) {
    return QuizSourceReviewService.resolveLinkedFiles(
      availableFiles: _availableFiles,
      challengeQuestions: _challengeQuestions,
      selectedSourceFile: _selectedSourceFile,
      requestedSourceFiles: _requestedSourceFiles,
      currentQuestionSourceFile: currentQuestion.sourceFile,
    );
  }

  List<StudyFileModel> get _effectiveAvailableFiles {
    final scoped = _hasScopedSourceSet;
    final requestedSourceFiles = _requestedSourceFiles;
    if (_effectiveAvailableFilesCache != null &&
        _effectiveAvailableFilesCacheScopedFlag == scoped &&
        identical(_effectiveAvailableFilesCacheSourceRef, _availableFiles) &&
        identical(
          _effectiveAvailableFilesCacheRequestedRef,
          requestedSourceFiles,
        )) {
      return _effectiveAvailableFilesCache!;
    }

    final resolvedFiles = scoped
        ? StudyFileIntegrityService.filterFiles(
            _availableFiles,
            requestedSourceFiles,
          )
        : StudyFileIntegrityService.deduplicateFiles(_availableFiles);
    _effectiveAvailableFilesCache = resolvedFiles;
    _effectiveAvailableFilesCacheSourceRef = _availableFiles;
    _effectiveAvailableFilesCacheRequestedRef = requestedSourceFiles;
    _effectiveAvailableFilesCacheScopedFlag = scoped;
    return resolvedFiles;
  }

  String get _sourceScopeLabel {
    final practiceLabel = widget.practiceQuizSetTitle?.trim();
    if (_isPracticeMode && practiceLabel != null && practiceLabel.isNotEmpty) {
      return practiceLabel;
    }
    if (_selectedSourceFile != null && _selectedSourceFile!.trim().isNotEmpty) {
      return _selectedSourceFile!;
    }
    if (!_hasScopedSourceSet) {
      return 'All sources';
    }
    if (_requestedSourceFiles.length == 1) {
      return _requestedSourceFiles.first;
    }
    return '${_requestedSourceFiles.length} assigned source sets';
  }

  Set<QuizType> get _effectiveOpenSelectedQuizTypes =>
      _selectedQuizTypes.isEmpty
      ? Set<QuizType>.from(allQuizTypes())
      : _selectedQuizTypes;

  ({
    Map<QuizType, int> totalByType,
    Map<QuizType, int> remainingByType,
    List<QuestionModel> remainingQuestions,
  })
  _computeOpenQuizTypeAvailability({
    required List<QuestionModel> poolQuestions,
    required Set<String> consumedQuestionKeys,
    required Set<QuizType> selectedTypes,
  }) {
    final normalizedSelectedTypes = {
      for (final type in selectedTypes)
        if (studyQuizTypes().contains(type)) type,
    };
    if (normalizedSelectedTypes.isEmpty) {
      return (
        totalByType: const <QuizType, int>{},
        remainingByType: const <QuizType, int>{},
        remainingQuestions: const <QuestionModel>[],
      );
    }

    final deduplicatedPool = QuizSessionService.deduplicateSessionQuestions(
      poolQuestions,
    );
    final totalByType = <QuizType, int>{};
    final remainingByType = <QuizType, int>{};
    final remainingQuestions = <QuestionModel>[];

    for (final question in deduplicatedPool) {
      final type = _quizTypeFor(question);
      if (!normalizedSelectedTypes.contains(type)) {
        continue;
      }
      totalByType[type] = (totalByType[type] ?? 0) + 1;
      final key = _overallQuestionKey(question);
      if (consumedQuestionKeys.contains(key)) {
        continue;
      }
      remainingByType[type] = (remainingByType[type] ?? 0) + 1;
      remainingQuestions.add(question);
    }

    return (
      totalByType: totalByType,
      remainingByType: remainingByType,
      remainingQuestions: remainingQuestions,
    );
  }

  List<QuestionModel> _remainingOpenQuestionsFromCurrentPool() {
    if (_isPracticeMode || _hasStrictAssignedQuiz) {
      return _questions;
    }
    return _computeOpenQuizTypeAvailability(
      poolQuestions: _questions,
      consumedQuestionKeys: _openConsumedQuestionKeys,
      selectedTypes: _effectiveOpenSelectedQuizTypes,
    ).remainingQuestions;
  }

  Set<QuizType> get _openExhaustedSelectedQuizTypes {
    if (_isPracticeMode || _hasStrictAssignedQuiz) {
      return const <QuizType>{};
    }
    final exhausted = <QuizType>{};
    for (final type in _effectiveOpenSelectedQuizTypes) {
      if (!studyQuizTypes().contains(type)) {
        continue;
      }
      final total = _openTotalAvailableCountsByType[type] ?? 0;
      final remaining = _openRemainingAvailableCountsByType[type] ?? 0;
      if (total > 0 && remaining <= 0) {
        exhausted.add(type);
      }
    }
    return exhausted;
  }

  bool get _showGetNewOpenQuizItemsAction =>
      !_isPracticeMode &&
      !_hasStrictAssignedQuiz &&
      _openExhaustedSelectedQuizTypes.isNotEmpty;

  Future<List<QuestionModel>> _loadOpenModeCandidateQuestions() async {
    final cacheKey = _hasScopedSourceSet
        ? 'scoped:${_effectiveScopedSourceFiles().join('\u0001')}'
        : 'global:${_selectedDifficulty == 'exact' ? 'exact' : (_adaptiveDifficultyHint.isEmpty ? _selectedDifficulty : _adaptiveDifficultyHint)}';
    if (_openModeCandidateQuestionsCacheReady &&
        _openModeCandidateQuestionsCacheKey == cacheKey) {
      return _openModeCandidateQuestionsCache;
    }

    final loadedQuestions = _hasScopedSourceSet
        ? await _loadScopedSourceQuestions(_effectiveScopedSourceFiles())
        : await _db.getQuestions(
            difficulty: _selectedDifficulty == 'exact'
                ? 'exact'
                : (_adaptiveDifficultyHint.isEmpty
                      ? _selectedDifficulty
                      : _adaptiveDifficultyHint),
            sourceFile: null,
          );
    final deduplicatedQuestions =
        QuizSessionService.deduplicateSessionQuestions(loadedQuestions);
    _openModeCandidateQuestionsCacheKey = cacheKey;
    _openModeCandidateQuestionsCacheReady = true;
    _openModeCandidateQuestionsCache = deduplicatedQuestions;
    return deduplicatedQuestions;
  }

  Future<Map<QuizType, int>> _loadOpenModeNewCountsByType() async {
    final candidateQuestions = await _loadOpenModeCandidateQuestions();
    final knownQuestionKeys = _questions.map(_overallQuestionKey).toSet();

    final counts = <QuizType, int>{};
    for (final question in candidateQuestions) {
      final type = _quizTypeFor(question);
      if (!studyQuizTypes().contains(type)) {
        continue;
      }
      final key = _overallQuestionKey(question);
      if (_openConsumedQuestionKeys.contains(key) ||
          knownQuestionKeys.contains(key)) {
        continue;
      }
      counts[type] = (counts[type] ?? 0) + 1;
    }
    return counts;
  }

  Future<List<QuestionModel>> _loadOpenModeNewQuestionsForType(
    QuizType type,
  ) async {
    final candidateQuestions = await _loadOpenModeCandidateQuestions();
    final knownQuestionKeys = _questions.map(_overallQuestionKey).toSet();

    final freshQuestions = <QuestionModel>[];
    for (final question in candidateQuestions) {
      if (!matchesQuizType(question, type)) {
        continue;
      }
      final key = _overallQuestionKey(question);
      if (_openConsumedQuestionKeys.contains(key) ||
          knownQuestionKeys.contains(key)) {
        continue;
      }
      freshQuestions.add(question);
    }
    return freshQuestions;
  }

  Map<QuizType, int> get _availableLockedContinuationCounts {
    final available = <QuizType, int>{};
    for (final type in studyQuizTypes()) {
      final remaining = _lockedRemainingAvailableCountsByType[type] ?? 0;
      if (remaining <= 0) {
        continue;
      }
      available[type] = remaining;
    }
    return available;
  }

  Set<QuizType> get _trackedLockedActivatedQuizTypes {
    return _normalizedStudyQuizTypes(<QuizType>{
      ..._lockedActivatedQuizTypes,
      ..._lockedQuizConfig.quizTypes,
      ..._lockedQuizProgress.poolQuestionKeysByType.keys,
    });
  }

  Map<QuizType, int> get _lockedActivatedTypeContinuationCounts {
    final counts = <QuizType, int>{};
    for (final type in _trackedLockedActivatedQuizTypes) {
      counts[type] = _lockedRemainingAvailableCountsByType[type] ?? 0;
    }
    return counts;
  }

  Map<QuizType, int> get _lockedCurrentTypeContinuationCounts {
    final available = _availableLockedContinuationCounts;
    final counts = <QuizType, int>{};
    for (final type in _lockedQuizConfig.quizTypes) {
      final remaining = available[type] ?? 0;
      if (remaining <= 0) {
        continue;
      }
      counts[type] = remaining;
    }
    return counts;
  }

  Map<QuizType, int> get _lockedOtherTypeContinuationCounts {
    final activatedTypes = _trackedLockedActivatedQuizTypes;
    final counts = <QuizType, int>{};
    for (final entry in _availableLockedContinuationCounts.entries) {
      if (activatedTypes.contains(entry.key)) {
        continue;
      }
      counts[entry.key] = entry.value;
    }
    return counts;
  }

  bool get _hasLockedOtherQuizTypeOptions =>
      _lockedOtherTypeContinuationCounts.isNotEmpty;

  bool get _hasExplicitLockedAssignment =>
      _hasAssignedLockedQuizSet &&
      _assignedQuestionCountByType.values.any((value) => value > 0);

  bool get _lockedCurrentPoolExhausted =>
      _hasStrictAssignedQuiz &&
      !_isPracticeMode &&
      (_lockedQuizSelection?.allConfiguredQuestionsExhausted ?? false);

  bool get _lockedHasConfiguredTypesWithoutQuestions =>
      _hasStrictAssignedQuiz &&
      !_isPracticeMode &&
      (_lockedQuizSelection?.configuredTypesUnavailable ?? false);

  bool get _showLockedEmptyGuidanceCard =>
      _hasStrictAssignedQuiz && !_isPracticeMode;

  _LockedQuizEmptyStateKind get _lockedEmptyStateKind {
    if (!_showLockedEmptyGuidanceCard) {
      return _LockedQuizEmptyStateKind.generic;
    }
    if (!_hasExplicitLockedAssignment) {
      return _LockedQuizEmptyStateKind.noAssignedQuizSet;
    }
    if (_lockedHasConfiguredTypesWithoutQuestions) {
      return _LockedQuizEmptyStateKind.assignedTypesUnavailable;
    }
    if (_lockedCurrentPoolExhausted) {
      final hasCurrentTypeContinuation =
          _lockedCurrentTypeContinuationCounts.isNotEmpty;
      if (!hasCurrentTypeContinuation && _hasLockedOtherQuizTypeOptions) {
        return _LockedQuizEmptyStateKind.currentTypesExhaustedWithOtherTypes;
      }
      return _LockedQuizEmptyStateKind.currentTypesExhausted;
    }
    return _LockedQuizEmptyStateKind.generic;
  }

  bool get _isLockedExhaustedState =>
      _lockedEmptyStateKind ==
          _LockedQuizEmptyStateKind.currentTypesExhaustedWithOtherTypes ||
      _lockedEmptyStateKind == _LockedQuizEmptyStateKind.currentTypesExhausted;

  bool get _canResetLockedQuizProgress =>
      _showLockedEmptyGuidanceCard &&
      (_lockedQuizProgress.attemptedQuestionKeys.isNotEmpty ||
          _lockedQuizProgress.masteredQuestionKeys.isNotEmpty ||
          _lockedQuizProgress.overallScore.attempted > 0 ||
          _lockedQuizAnsweredAcrossPool > 0);

  bool get _showRequestNewLockedItemsAction =>
      _isLockedExhaustedState && _trackedLockedActivatedQuizTypes.isNotEmpty;

  bool get _showAddOtherLockedTypesAction =>
      _isLockedExhaustedState && _hasLockedOtherQuizTypeOptions;

  bool get _showResetLockedProgressAction =>
      _canResetLockedQuizProgress &&
      (_isLockedExhaustedState ||
          _lockedEmptyStateKind ==
              _LockedQuizEmptyStateKind.assignedTypesUnavailable);

  IconData get _lockedEmptyStateIcon {
    switch (_lockedEmptyStateKind) {
      case _LockedQuizEmptyStateKind.noAssignedQuizSet:
        return Icons.assignment_late_rounded;
      case _LockedQuizEmptyStateKind.assignedTypesUnavailable:
        return Icons.rule_folder_rounded;
      case _LockedQuizEmptyStateKind.currentTypesExhaustedWithOtherTypes:
        return Icons.alt_route_rounded;
      case _LockedQuizEmptyStateKind.currentTypesExhausted:
        return Icons.emoji_events_rounded;
      case _LockedQuizEmptyStateKind.generic:
        return Icons.info_rounded;
    }
  }

  String get _lockedEmptyStateTitle {
    switch (_lockedEmptyStateKind) {
      case _LockedQuizEmptyStateKind.noAssignedQuizSet:
        return 'No Assigned Quiz Set';
      case _LockedQuizEmptyStateKind.assignedTypesUnavailable:
        return 'Assigned Quiz Set Has No Questions';
      case _LockedQuizEmptyStateKind.currentTypesExhaustedWithOtherTypes:
        return 'Current Quiz Types Exhausted';
      case _LockedQuizEmptyStateKind.currentTypesExhausted:
        return 'Quiz Completed';
      case _LockedQuizEmptyStateKind.generic:
        return 'No Questions Available';
    }
  }

  String get _lockedEmptyStateDescription {
    switch (_lockedEmptyStateKind) {
      case _LockedQuizEmptyStateKind.noAssignedQuizSet:
        return 'This locked app does not have an assigned quiz set yet. Assign a quiz set first, then return here to unlock.';
      case _LockedQuizEmptyStateKind.assignedTypesUnavailable:
        return 'The assigned quiz types do not have questions in this source scope yet. Add source questions or update the assigned types.';
      case _LockedQuizEmptyStateKind.currentTypesExhaustedWithOtherTypes:
        return 'Your current quiz types are exhausted. Add other quiz types with remaining items, or reset progress to start this assigned quiz set again.';
      case _LockedQuizEmptyStateKind.currentTypesExhausted:
        if (_showRequestNewLockedItemsAction &&
            _showAddOtherLockedTypesAction) {
          return 'Your current locked-app quiz pool is exhausted. You can load new items from current quiz types, add other quiz types with remaining items, or reset progress.';
        }
        if (_showRequestNewLockedItemsAction) {
          return 'Your current locked-app quiz pool is exhausted. You can load new items from the current quiz types, or reset progress.';
        }
        if (_showAddOtherLockedTypesAction) {
          return 'Your current locked-app quiz pool is exhausted. Add other quiz types with remaining items, or reset progress.';
        }
        return 'Your current locked-app quiz pool is exhausted, and there are no unused items left in this assigned scope right now. Reset progress to start again.';
      case _LockedQuizEmptyStateKind.generic:
        return 'No questions are available in the assigned quiz yet.';
    }
  }

  String get _emptyStateMessage {
    if (_isPracticeMode) {
      return 'This quiz set does not have any questions ready yet.';
    }
    if (_hasStrictAssignedQuiz) {
      return _lockedEmptyStateDescription;
    }
    if (_showGetNewOpenQuizItemsAction) {
      return 'Some selected quiz types are exhausted. Tap Get New Quiz Items to continue without resetting your progress.';
    }
    if (_hasScopedSourceSet) {
      return 'No questions matched this quiz set. The app stayed inside the selected source set.';
    }
    return 'No questions found for the selected difficulty and quiz type.';
  }

  String get _orderModeLabel =>
      widget.shuffleQuestions ? 'Random / Shuffled' : 'In Order';

  QuizType _quizTypeFor(QuestionModel question) => inferQuizType(question);

  int _suggestedContinuationCount(QuizType type) {
    final available = _availableLockedContinuationCounts[type] ?? 0;
    if (available <= 0) {
      return 0;
    }
    final baseline = math.max(
      1,
      _lockedQuizSelection?.totalRequested ??
          (_challengeQuestions.isEmpty
              ? _requiredCorrectAnswers
              : _challengeQuestions.length),
    );
    return math.min(available, baseline);
  }

  int _defaultLockedContinuationCountForType(
    QuizType type,
    int availableCount,
  ) {
    if (availableCount <= 0) {
      return 0;
    }
    final configuredCount = _lockedQuizConfig.itemCountFor(type);
    final persistedPoolCount =
        _lockedQuizProgress.poolQuestionKeysByType[type]?.length ?? 0;
    final suggested = configuredCount > 0
        ? configuredCount
        : persistedPoolCount > 0
        ? persistedPoolCount
        : _suggestedContinuationCount(type);
    final fallback = suggested > 0 ? suggested : 1;
    return fallback.clamp(1, availableCount).toInt();
  }

  Map<QuizType, int> _buildLockedContinuationCountsForCurrentTypes() {
    final counts = <QuizType, int>{};
    for (final type in _lockedQuizConfig.quizTypes) {
      final available = _availableLockedContinuationCounts[type] ?? 0;
      if (available <= 0) {
        continue;
      }
      counts[type] = _defaultLockedContinuationCountForType(type, available);
    }
    return counts;
  }

  Future<QuizType?> _pickLockedContinuationType({
    required String title,
    required String description,
    required Map<QuizType, int> availableCounts,
    required String confirmLabel,
    bool showExhaustedTag = false,
  }) async {
    final orderedTypes = availableCounts.keys.toList(growable: false)
      ..sort((left, right) => left.label.compareTo(right.label));
    if (orderedTypes.isEmpty) {
      return null;
    }
    QuizType? selectedType;
    return showModalBottomSheet<QuizType>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        final theme = Theme.of(context);
        final mediaQuery = MediaQuery.of(context);
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: mediaQuery.size.height * 0.82,
                ),
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    8,
                    20,
                    20 + mediaQuery.viewInsets.bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: orderedTypes
                            .map((type) {
                              final remaining = availableCounts[type] ?? 0;
                              final exhaustedLabel =
                                  showExhaustedTag && remaining <= 0
                                  ? ', exhausted'
                                  : '';
                              final label = showExhaustedTag
                                  ? '${type.label} (remaining: $remaining$exhaustedLabel)'
                                  : '${type.label} ($remaining)';
                              return ChoiceChip(
                                label: Text(label),
                                selected: selectedType == type,
                                onSelected: (_) {
                                  setModalState(() => selectedType = type);
                                },
                              );
                            })
                            .toList(growable: false),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: selectedType == null
                            ? null
                            : () => Navigator.of(context).pop(selectedType),
                        icon: const Icon(Icons.auto_awesome_rounded),
                        label: Text(confirmLabel),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(
                            AppLayoutTokens.buttonHeight,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<int?> _pickLockedContinuationItemCount({
    required QuizType type,
    required int availableCount,
    required int initialCount,
    required String title,
    required String confirmLabel,
  }) async {
    if (availableCount <= 0) {
      return null;
    }
    var selectedCount = initialCount.clamp(1, availableCount).toInt();
    return showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        final theme = Theme.of(context);
        final mediaQuery = MediaQuery.of(context);
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: mediaQuery.size.height * 0.82,
                ),
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    8,
                    20,
                    20 + mediaQuery.viewInsets.bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Select how many ${type.label} items to add.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Available: $availableCount',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            onPressed: selectedCount > 1
                                ? () {
                                    setModalState(() => selectedCount -= 1);
                                  }
                                : null,
                            icon: const Icon(
                              Icons.remove_circle_outline_rounded,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '$selectedCount',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 12),
                          IconButton(
                            onPressed: selectedCount < availableCount
                                ? () {
                                    setModalState(() => selectedCount += 1);
                                  }
                                : null,
                            icon: const Icon(Icons.add_circle_outline_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () =>
                            Navigator.of(context).pop(selectedCount),
                        icon: const Icon(Icons.playlist_add_check_rounded),
                        label: Text(confirmLabel),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(
                            AppLayoutTokens.buttonHeight,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  List<int> _normalizedIndices(Iterable<int> values, int optionCount) {
    final normalized =
        values
            .where((value) => value >= 0 && value < optionCount)
            .toSet()
            .toList(growable: false)
          ..sort();
    return normalized;
  }

  bool _sameIndices(Set<int> left, Set<int> right) {
    if (left.length != right.length) {
      return false;
    }
    for (final value in left) {
      if (!right.contains(value)) {
        return false;
      }
    }
    return true;
  }

  List<int> _visibleOptionIndices(QuestionModel question) {
    final indices = <int>[];
    for (var i = 0; i < question.options.length; i++) {
      if (question.options[i].trim().isNotEmpty) {
        indices.add(i);
      }
    }
    return indices;
  }

  String _optionLabel(QuestionModel question, int index) {
    return '${String.fromCharCode(65 + index)}. ${question.options[index]}';
  }

  String _optionText(QuestionModel question, int index) {
    if (index < 0 || index >= question.options.length) {
      return '';
    }
    return question.options[index].trim();
  }

  bool _matchesTypedAnswer(String input, List<String> acceptableAnswers) {
    return EvaluationAnswerService.matchesTypedAnswer(input, acceptableAnswers);
  }

  ({bool isCorrect, List<String> matchedKeywords}) _scoreEvaluationAnswer(
    QuestionModel question,
    String response,
  ) {
    final score = EvaluationAnswerService.scoreEvaluationAnswer(
      response: response,
      referenceAnswer: question.evaluationReferenceAnswer ?? '',
      expectedKeywords: question.evaluationKeywords,
    );
    return (isCorrect: score.isCorrect, matchedKeywords: score.matchedKeywords);
  }

  String _formatMatchingPairsFromMap(
    QuestionModel question,
    Map<int, int> mapping,
  ) {
    final leftItems = question.matchingLeftItems;
    final rightItems = question.matchingRightItems;
    final parts = <String>[];
    for (var i = 0; i < leftItems.length; i++) {
      final selected = mapping[i];
      if (selected == null || selected < 0 || selected >= rightItems.length) {
        continue;
      }
      parts.add('${leftItems[i]} -> ${rightItems[selected]}');
    }
    return parts.isEmpty ? 'Not answered yet' : parts.join(', ');
  }

  String _formatMatchingPairs(QuestionModel question) {
    final pairs = question.matchingPairs;
    if (pairs.isEmpty) {
      return 'Not answered yet';
    }
    return pairs
        .map((pair) => '${pair['left']} -> ${pair['right']}')
        .join(', ');
  }

  int? _matchingCorrectRightIndex(QuestionModel question, int leftIndex) {
    if (leftIndex < 0 || leftIndex >= question.matchingPairs.length) {
      return null;
    }
    final expectedRight = (question.matchingPairs[leftIndex]['right'] ?? '')
        .trim();
    if (expectedRight.isEmpty) {
      return null;
    }
    final rightIndex = question.matchingRightItems.indexOf(expectedRight);
    return rightIndex < 0 ? null : rightIndex;
  }

  int? _matchingAssignedLeftForRight(Map<int, int> selections, int rightIndex) {
    for (final entry in selections.entries) {
      if (entry.value == rightIndex) {
        return entry.key;
      }
    }
    return null;
  }

  String _formatOptionSelections(
    QuestionModel question,
    Iterable<int> indices,
  ) {
    final normalized = _normalizedIndices(indices, question.options.length);
    if (normalized.isEmpty) {
      return 'Not answered yet';
    }
    return normalized.map((index) => _optionLabel(question, index)).join(', ');
  }

  String _flashcardFrontFor(QuestionModel question) {
    final explicit = question.flashcardFront?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    return question.question
        .replaceFirst(RegExp(r'^Flashcard:\s*', caseSensitive: false), '')
        .trim();
  }

  String _flashcardBackFor(QuestionModel question) {
    final explicit = question.flashcardBack?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    return question.options[question.correctIndex].trim();
  }

  String _correctAnswerText(QuestionModel question) {
    switch (_quizTypeFor(question)) {
      case QuizType.flashcard:
        return _flashcardBackFor(question);
      case QuizType.multipleResponse:
        return _formatOptionSelections(question, question.correctIndices);
      case QuizType.identification:
        final acceptableAnswers = question.acceptableAnswers;
        if (acceptableAnswers.isNotEmpty) {
          return acceptableAnswers.join(', ');
        }
        return _optionText(question, question.correctIndex);
      case QuizType.fillInTheBlanks:
        return question.acceptableAnswers.join(', ');
      case QuizType.evaluation:
        return question.evaluationReferenceAnswer?.trim().isNotEmpty == true
            ? question.evaluationReferenceAnswer!.trim()
            : 'Review the source explanation.';
      case QuizType.matching:
        return _formatMatchingPairs(question);
      default:
        return _optionText(question, question.correctIndex);
    }
  }

  Map<String, Object?>? _answerStateForQuestion(
    QuestionModel question,
    int index,
  ) {
    return _answerStatesByQuestionKey[_questionKey(question, index)];
  }

  bool _answerStateIsCorrect(Map<String, Object?>? state) {
    return state?['is_correct'] == true;
  }

  bool _answerStateAwaitingNext(Map<String, Object?>? state) {
    return state?['awaiting_next'] == true;
  }

  bool _shouldRequireManualNextReview(QuestionModel question, bool isCorrect) {
    return QuizSessionService.shouldRequireManualNextReview(
      quizType: _quizTypeFor(question),
      isCorrect: isCorrect,
    );
  }

  bool get _currentQuestionAwaitingNext {
    if (_questionIndex < 0 || _questionIndex >= _challengeQuestions.length) {
      return false;
    }
    final current = _challengeQuestions[_questionIndex];
    return _answerStateAwaitingNext(
      _answerStateForQuestion(current, _questionIndex),
    );
  }

  Future<bool> _confirmExitQuiz() async {
    if (_showingExitQuizDialog || !mounted) {
      return false;
    }
    _showingExitQuizDialog = true;
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Exit quiz?'),
          content: const Text('Are you sure you want to exit this quiz?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Exit'),
            ),
          ],
        );
      },
    );
    _showingExitQuizDialog = false;
    return shouldExit == true;
  }

  Future<void> _handleQuizBackPressed() async {
    if (_isCompletingUnlock) {
      return;
    }
    if (_isPracticeMode) {
      Navigator.of(context).maybePop();
      return;
    }
    final shouldExit = await _confirmExitQuiz();
    if (!shouldExit || !mounted) {
      return;
    }
    await _persistSessionState();
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(false);
  }

  String _displayCorrectAnswerLabel(QuestionModel question) {
    final answer = _correctAnswerText(question);
    switch (_quizTypeFor(question)) {
      case QuizType.multipleChoice:
        return '${String.fromCharCode(65 + question.correctIndex)}. $answer';
      default:
        return answer;
    }
  }

  String _explanationTextFor(QuestionModel question) {
    final payload = question.answerPayload ?? const <String, Object?>{};
    final directCandidates = <String>[
      (payload['explanation'] as String?)?.trim() ?? '',
      (payload['definition'] as String?)?.trim() ?? '',
      (payload['reference_answer'] as String?)?.trim() ?? '',
      (payload['expected_answer'] as String?)?.trim() ?? '',
      (payload['sample_answer'] as String?)?.trim() ?? '',
      question.flashcardBack?.trim() ?? '',
      question.traceability?.sourceRaw.trim() ?? '',
    ].where((value) => value.isNotEmpty).toList(growable: false);

    if (directCandidates.isNotEmpty) {
      return directCandidates.first;
    }

    switch (_quizTypeFor(question)) {
      case QuizType.multipleResponse:
        return 'The source supports these correct answers: ${_formatOptionSelections(question, question.correctIndices)}.';
      case QuizType.matching:
        return 'The correct pairs are ${_formatMatchingPairs(question)}.';
      case QuizType.evaluation:
        final reference = question.evaluationReferenceAnswer?.trim() ?? '';
        return reference.isNotEmpty
            ? reference
            : 'Review the key source points for this prompt.';
      case QuizType.fillInTheBlanks:
        return 'The missing answer comes directly from the source text: ${_correctAnswerText(question)}.';
      case QuizType.trueFalse:
        return 'The source-based statement is ${_correctAnswerText(question)}.';
      default:
        return 'This answer is supported by the source material used to build the quiz.';
    }
  }

  Map<QuizType, int> _normalizedLockedContinuationCounts(
    Map<QuizType, int> rawCounts,
  ) {
    final normalized = <QuizType, int>{};
    for (final entry in rawCounts.entries) {
      if (entry.value <= 0) {
        continue;
      }
      final available = _availableLockedContinuationCounts[entry.key] ?? 0;
      if (available <= 0) {
        continue;
      }
      normalized[entry.key] = math.min(entry.value, available);
    }
    return normalized;
  }

  Future<void> _applyLockedContinuationConfig({
    required Map<QuizType, int> questionCountByType,
    required bool persistConfig,
    required String successMessage,
  }) async {
    final normalizedCounts = _normalizedLockedContinuationCounts(
      questionCountByType,
    );
    if (normalizedCounts.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No new quiz items are available yet in the existing quiz sets.',
          ),
        ),
      );
      return;
    }

    await _clearSessionState(suspendPersistence: true);

    final totalCount = normalizedCounts.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    final nextConfig = _lockedQuizConfig.copyWith(
      quizTypeIds: normalizedCounts.keys.map((entry) => entry.id).toList(),
      questionCountByType: normalizedCounts,
      requiredCorrectAnswers: _lockedQuizConfig.requiredCorrectAnswers.clamp(
        1,
        totalCount > 0 ? totalCount : 1,
      ),
    );
    final nextActivatedQuizTypes = _normalizedStudyQuizTypes(<QuizType>{
      ..._trackedLockedActivatedQuizTypes,
      ...normalizedCounts.keys,
    });

    if (persistConfig) {
      await LockedAppQuizService.saveConfig(widget.packageName, nextConfig);
    }
    final storedLockedConfig = await LockedAppQuizService.loadConfig(
      widget.packageName,
    );
    final preservedPoolQuestionKeysByType = <QuizType, Set<String>>{
      for (final entry in _lockedQuizProgress.poolQuestionKeysByType.entries)
        if (!normalizedCounts.containsKey(entry.key)) entry.key: entry.value,
    };

    final nextLockedProgress = _lockedQuizProgress
        .withActiveQuizSelection(
          questionCountByType: normalizedCounts,
          baseConfigIdentity: LockedAppQuizService.configuredPoolIdentity(
            storedLockedConfig,
          ),
          activatedQuizTypes: nextActivatedQuizTypes,
        )
        .copyWith(
          currentPoolQuestionKeys: const <String>{},
          poolQuestionKeysByType: preservedPoolQuestionKeysByType,
          currentPoolIdentity: '',
          answeredCountSnapshot: 0,
          totalPoolCountSnapshot: 0,
          remainingPoolCountSnapshot: 0,
          currentPoolExhausted: false,
        );
    await LockedAppQuizService.saveProgress(
      widget.packageName,
      nextLockedProgress,
    );

    if (!mounted) {
      return;
    }

    _suspendSessionPersistence = false;

    setState(() {
      _resetAnswerReactionState();
      _selectedQuizTypes = normalizedCounts.keys.toSet();
      _assignedQuestionCountByType = normalizedCounts;
      _lockedQuizConfig = nextConfig;
      _lockedQuizProgress = nextLockedProgress;
      _lockedActivatedQuizTypes = nextActivatedQuizTypes;
      _requiredCorrectAnswersForSession = nextConfig.requiredCorrectAnswers;
      _answerStatesByQuestionKey.clear();
      _challengeQuestions = const <QuestionModel>[];
      _questionIndex = 0;
      _correctCount = 0;
      _lockedSessionScore = LockedAppQuizScoreSummary.empty;
    });

    _attemptedSessionRestore = false;
    await _loadQuestions();

    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(successMessage)));
  }

  Future<void> _continueWithNewLockedQuizItems() async {
    if (!_hasStrictAssignedQuiz || _isPracticeMode) {
      return;
    }

    final updatedProgress =
        await LockedAppQuizService.markNewQuizItemsRequested(
          widget.packageName,
        );
    if (mounted) {
      setState(() => _lockedQuizProgress = updatedProgress);
    } else {
      _lockedQuizProgress = updatedProgress;
    }

    var activatedTypeCounts = _lockedActivatedTypeContinuationCounts;
    if (activatedTypeCounts.isEmpty) {
      await _loadQuestions();
      activatedTypeCounts = _lockedActivatedTypeContinuationCounts;
    }
    if (activatedTypeCounts.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No activated quiz types are available in this unlock session.',
          ),
        ),
      );
      return;
    }

    final pickedType = await _pickLockedContinuationType(
      title: 'Get New Quiz Items',
      description:
          'Choose one activated quiz type, then choose how many new items to add.',
      availableCounts: activatedTypeCounts,
      confirmLabel: 'Continue',
      showExhaustedTag: true,
    );
    if (pickedType == null) {
      return;
    }

    var availableForType =
        _lockedRemainingAvailableCountsByType[pickedType] ?? 0;
    if (availableForType <= 0) {
      await _loadQuestions();
      availableForType = _lockedRemainingAvailableCountsByType[pickedType] ?? 0;
    }
    if (availableForType <= 0) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No more new quiz items are available for ${pickedType.label} right now.',
          ),
        ),
      );
      return;
    }

    final selectedCount = await _pickLockedContinuationItemCount(
      type: pickedType,
      availableCount: availableForType,
      initialCount: _defaultLockedContinuationCountForType(
        pickedType,
        availableForType,
      ),
      title: 'How Many ${pickedType.label} Items?',
      confirmLabel: 'Add Quiz Items',
    );
    if (selectedCount == null) {
      return;
    }

    await _applyLockedContinuationConfig(
      questionCountByType: <QuizType, int>{pickedType: selectedCount},
      persistConfig: false,
      successMessage:
          'Added $selectedCount new ${pickedType.label} quiz item${selectedCount == 1 ? '' : 's'}. Previous answers were kept and skipped.',
    );
  }

  Future<void> _addOtherLockedQuizTypes() async {
    if (!_hasStrictAssignedQuiz || _isPracticeMode) {
      return;
    }

    var availableOtherTypes = _lockedOtherTypeContinuationCounts;
    if (availableOtherTypes.isEmpty) {
      await _loadQuestions();
      availableOtherTypes = _lockedOtherTypeContinuationCounts;
    }

    if (availableOtherTypes.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No other quiz types with remaining items are available right now.',
          ),
        ),
      );
      return;
    }

    final pickedType = await _pickLockedContinuationType(
      title: 'Add Other Quiz Type',
      description:
          'Choose another quiz type to activate, then select how many items to add.',
      availableCounts: availableOtherTypes,
      confirmLabel: 'Continue',
    );
    if (pickedType == null) {
      return;
    }

    final availableForType = availableOtherTypes[pickedType] ?? 0;
    if (availableForType <= 0) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No remaining ${pickedType.label} items are available right now.',
          ),
        ),
      );
      return;
    }

    final selectedCount = await _pickLockedContinuationItemCount(
      type: pickedType,
      availableCount: availableForType,
      initialCount: _defaultLockedContinuationCountForType(
        pickedType,
        availableForType,
      ),
      title: 'How Many ${pickedType.label} Items?',
      confirmLabel: 'Add Quiz Items',
    );
    if (selectedCount == null) {
      return;
    }

    final continuationCounts = <QuizType, int>{
      ..._buildLockedContinuationCountsForCurrentTypes(),
      pickedType: selectedCount,
    };
    if (continuationCounts.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Selected quiz types no longer have remaining items. Try reloading the quiz state.',
          ),
        ),
      );
      return;
    }

    await _applyLockedContinuationConfig(
      questionCountByType: continuationCounts,
      persistConfig: false,
      successMessage:
          'Added $selectedCount ${pickedType.label} quiz item${selectedCount == 1 ? '' : 's'}. Previous answers were kept and skipped.',
    );
  }

  Future<void> _getNewOpenQuizItems() async {
    if (_isPracticeMode ||
        _hasStrictAssignedQuiz ||
        _getNewOpenQuizItemsInFlight) {
      return;
    }
    _getNewOpenQuizItemsInFlight = true;
    try {
      final newCountsByType = await _loadOpenModeNewCountsByType();
      if (!mounted) {
        return;
      }

      final candidateTypes = <QuizType>{
        ..._openExhaustedSelectedQuizTypes,
        ...newCountsByType.keys,
      }..removeWhere((type) => !studyQuizTypes().contains(type));

      if (candidateTypes.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No new quiz items are available right now.'),
          ),
        );
        return;
      }

      final orderedTypes = candidateTypes.toList(growable: false)
        ..sort((left, right) => left.label.compareTo(right.label));
      var selectedType = orderedTypes.first;
      final exhaustedTypes = _openExhaustedSelectedQuizTypes;

      final pickedType = await showModalBottomSheet<QuizType>(
        context: context,
        showDragHandle: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (context) {
          final theme = Theme.of(context);
          return StatefulBuilder(
            builder: (context, setModalState) {
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Get New Quiz Items',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Choose one quiz type to refresh or add. Existing progress and selected quiz types stay unchanged.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: orderedTypes
                            .map((type) {
                              final newCount = newCountsByType[type] ?? 0;
                              final exhausted = exhaustedTypes.contains(type);
                              final label = exhausted && newCount <= 0
                                  ? '${type.label} (new: 0, exhausted)'
                                  : '${type.label} (new: $newCount)';
                              return ChoiceChip(
                                label: Text(label),
                                selected: selectedType == type,
                                onSelected: (_) {
                                  setModalState(() {
                                    selectedType = type;
                                  });
                                },
                              );
                            })
                            .toList(growable: false),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () =>
                            Navigator.of(context).pop(selectedType),
                        icon: const Icon(Icons.auto_awesome_rounded),
                        label: const Text('Add Selected Type'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(
                            AppLayoutTokens.buttonHeight,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );

      if (pickedType == null) {
        return;
      }

      final freshQuestions = await _loadOpenModeNewQuestionsForType(pickedType);
      if (!mounted) {
        return;
      }

      if (freshQuestions.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'No more new quiz items are available for ${pickedType.label} right now.',
            ),
          ),
        );
        return;
      }

      final mergedQuestions = QuizSessionService.deduplicateSessionQuestions(
        <QuestionModel>[..._questions, ...freshQuestions],
      );
      final nextSelectedTypes = _selectedQuizTypes.isEmpty
          ? Set<QuizType>.from(allQuizTypes())
          : <QuizType>{..._selectedQuizTypes, pickedType};
      final availability = _computeOpenQuizTypeAvailability(
        poolQuestions: mergedQuestions,
        consumedQuestionKeys: _openConsumedQuestionKeys,
        selectedTypes: nextSelectedTypes,
      );

      setState(() {
        _questions = mergedQuestions;
        if (_selectedQuizTypes.isNotEmpty) {
          _selectedQuizTypes = nextSelectedTypes;
        }
        _openTotalAvailableCountsByType = availability.totalByType;
        _openRemainingAvailableCountsByType = availability.remainingByType;
      });

      await _persistSessionState();

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Added ${freshQuestions.length} new ${pickedType.label} quiz item${freshQuestions.length == 1 ? '' : 's'}.',
          ),
        ),
      );

      if (_challengeQuestions.isEmpty) {
        _startNewRound();
      }
    } finally {
      _getNewOpenQuizItemsInFlight = false;
    }
  }

  Widget _buildGetNewOpenQuizItemsButton() {
    return FilledButton.icon(
      onPressed: _getNewOpenQuizItems,
      icon: const Icon(Icons.auto_awesome_rounded),
      label: const Text('Get New Quiz Items'),
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(AppLayoutTokens.buttonHeight),
      ),
    );
  }

  Future<void> _resetLockedQuizProgress() async {
    if (!_hasStrictAssignedQuiz || _isPracticeMode) {
      return;
    }

    final allConfigs = await LockedAppQuizService.loadConfigs();
    final sharedScopePackages = LockedAppQuizService.resolveSharedScopePackages(
      packageName: widget.packageName,
      configs: allConfigs,
      sourceFileNames: _effectiveScopedSourceFiles(),
    );
    if (sharedScopePackages.isEmpty) {
      return;
    }

    final touchesOtherLockedApps = sharedScopePackages.any(
      (packageName) => packageName != widget.packageName,
    );

    if (!mounted) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Reset progress?'),
          content: Text(
            touchesOtherLockedApps
                ? 'This will reset quiz progress for this shared assigned scope, including related locked apps that use the same sources or quiz set identity.'
                : 'This will reset quiz progress for this assigned locked-app quiz set.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Reset Progress'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    await LockedAppQuizService.resetProgressForPackages(sharedScopePackages);
    await _clearSessionState();
    _attemptedSessionRestore = false;
    await _loadQuestions();

    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          touchesOtherLockedApps
              ? 'Progress reset for this shared locked-app quiz scope.'
              : 'Progress reset for this locked-app quiz set.',
        ),
      ),
    );
  }

  Future<void> _advanceAfterAnswerReview() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    final nextQuestionIndex = _hasStrictAssignedQuiz && !_isPracticeMode
        ? _nextUnmasteredQuestionIndex(_questionIndex + 1)
        : null;
    final reachedEnd = _hasStrictAssignedQuiz && !_isPracticeMode
        ? nextQuestionIndex == null
        : _questionIndex + 1 >= _challengeQuestions.length;

    setState(() {
      if (!reachedEnd) {
        _questionIndex = nextQuestionIndex ?? (_questionIndex + 1);
      }
      _clearCurrentInteractionState();
      _isSubmitting = false;
    });
    await _persistSessionState();

    if (reachedEnd) {
      await _handleRoundCompleted(
        forceFullSetSummary: _isFullLockedQuizCompleted,
      );
      return;
    }

    _animationController.forward(from: 0);
  }

  String _reviewSelectedAnswerLabel(QuestionModel question, int index) {
    final state = _answerStatesByQuestionKey[_questionKey(question, index)];
    if (state == null) {
      return 'Not answered yet';
    }

    switch (_quizTypeFor(question)) {
      case QuizType.flashcard:
        final remembered = state['flashcard_remembered'] as bool? ?? false;
        return remembered ? 'I remembered it' : 'Marked for review';
      case QuizType.multipleResponse:
        final raw = state['selected_indices'];
        final indices = raw is List
            ? raw
                  .map((value) => value is num ? value.toInt() : null)
                  .whereType<int>()
                  .toList(growable: false)
            : const <int>[];
        return _formatOptionSelections(question, indices);
      case QuizType.fillInTheBlanks:
      case QuizType.evaluation:
        final typed = (state['typed_answer'] as String?)?.trim() ?? '';
        return typed.isEmpty ? 'Not answered yet' : typed;
      case QuizType.identification:
        final typed = (state['typed_answer'] as String?)?.trim() ?? '';
        if (typed.isNotEmpty) {
          return typed;
        }
        final selected = (state['selected_index'] as num?)?.toInt();
        if (selected == null) {
          return 'Not answered yet';
        }
        final selectedText = _optionText(question, selected);
        return selectedText.isEmpty ? 'Not answered yet' : selectedText;
      case QuizType.matching:
        final rawSelections = state['matching_selections'];
        if (rawSelections is! Map) {
          return 'Not answered yet';
        }
        final selections = <int, int>{};
        for (final entry in rawSelections.entries) {
          final left = int.tryParse('${entry.key}');
          final right = (entry.value as num?)?.toInt();
          if (left != null && right != null) {
            selections[left] = right;
          }
        }
        return _formatMatchingPairsFromMap(question, selections);
      case QuizType.trueFalse:
        final selected = (state['selected_index'] as num?)?.toInt();
        if (selected == null) {
          return 'Not answered yet';
        }
        return _optionText(question, selected);
      default:
        final selected = (state['selected_index'] as num?)?.toInt();
        if (selected == null ||
            selected < 0 ||
            selected >= question.options.length) {
          return 'Not answered yet';
        }
        return _optionLabel(question, selected);
    }
  }

  Future<void> _openExtractedTextReview(QuestionModel currentQuestion) async {
    final linkedFiles = _linkedReviewSourceFiles(currentQuestion);
    if (linkedFiles.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No extracted text is linked to this quiz yet.'),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        return _ExtractedTextReviewSheet(
          sourceFiles: linkedFiles,
          initialSourceFileName:
              currentQuestion.sourceFile ?? _selectedSourceFile,
          questionText: currentQuestion.question,
          correctAnswerText: _correctAnswerText(currentQuestion),
          sourceTraceRaw: currentQuestion.traceability?.sourceRaw,
          expectedKeywords: currentQuestion.evaluationKeywords,
        );
      },
    );
  }

  Future<bool> _askTryAgain() async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Text('All questions answered'),
          content: Text(
            'You got $_correctCount of ${_challengeQuestions.length} correct. Try again?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('No'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Try again'),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  Future<PracticeQuizRoundAction> _showPracticeResults() async {
    final roundAnswered = _challengeQuestions.length;
    final roundWrongAnswers = math.max(0, roundAnswered - _correctCount);
    final overallSummary = _practiceOverallSummary();

    final action = await showModalBottomSheet<PracticeQuizRoundAction>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        return _PracticeQuizResultSheet(
          quizSetTitle: _sourceScopeLabel,
          orderLabel: _orderModeLabel,
          roundCorrectAnswers: _correctCount,
          roundWrongAnswers: roundWrongAnswers,
          roundAnswered: roundAnswered,
          overallSummary: overallSummary,
          canRetryWrong: overallSummary.hasRemainingWrongItems,
          canContinueRemaining: overallSummary.hasRemainingUnansweredItems,
        );
      },
    );
    return action ?? PracticeQuizRoundAction.finish;
  }

  Future<void> _finishPracticeSession() async {
    await _clearSessionState(suspendPersistence: true);
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(true);
  }

  Future<void> _completeSuccessfulUnlock({
    bool showFullSetResultSheet = false,
  }) async {
    final showTransientUnlockMessages =
        !_hasStrictAssignedQuiz || _isPracticeMode;

    if (showFullSetResultSheet && _hasStrictAssignedQuiz && !_isPracticeMode) {
      final retryWrongQuestionKeys =
          await _captureLockedRetryWrongQuestionKeys();
      final resultAction = await _showLockedRoundResults(
        passed: true,
        exhausted: true,
        roundSummaryOverride: _lockedQuizProgress.overallScore,
        overallSummaryOverride: _lockedQuizProgress.overallScore,
        totalQuestionsOverride: _lockedQuizConfiguredTotal > 0
            ? _lockedQuizConfiguredTotal
            : _challengeQuestions.length,
        requiredCorrectAnswersOverride: _lockedQuizConfiguredTotal > 0
            ? _lockedQuizConfiguredTotal
            : _requiredCorrectAnswers,
        titleOverride: 'Quiz set completed',
        messageOverride:
            'You completed all configured questions. Review your final score before opening the app.',
        scoreLabelOverride: 'Final score',
        showRetryWrongAnswersAction: retryWrongQuestionKeys.isNotEmpty,
      );
      if (!mounted) {
        return;
      }
      if (resultAction == _LockedQuizResultAction.retryWrongAnswers) {
        final startedRetryRound = await _startLockedWrongAnswerRetryRound();
        if (!mounted || startedRetryRound) {
          return;
        }
      }
    }

    final strictConfiguredPoolCompleted =
        _hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        _lockedQuizConfiguredTotal > 0 &&
        _lockedQuizCompletedCount >= _lockedQuizConfiguredTotal;
    final canUseExhaustedUnlock =
        _hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        ((_lockedQuizSelection?.allConfiguredQuestionsExhausted ?? false) ||
            strictConfiguredPoolCompleted);
    final providedCorrectAnswers =
        canUseExhaustedUnlock && _correctCount < _requiredCorrectAnswers
        ? _requiredCorrectAnswers
        : _correctCount;
    setState(() => _isCompletingUnlock = true);
    final unlocked = await LockFlowService.completeUnlock(
      packageName: widget.packageName,
      requiredCorrectAnswers: _requiredCorrectAnswers,
      providedCorrectAnswers: providedCorrectAnswers,
      temporaryUnlockMinutes: _unlockIntervalMinutes,
    );
    if (!mounted) {
      return;
    }
    if (!unlocked) {
      setState(() {
        _isCompletingUnlock = false;
        _isSubmitting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unlock is already being processed. Please wait.'),
        ),
      );
      return;
    }
    widget.onUnlocked?.call();
    if (showTransientUnlockMessages) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unlocked for $_unlockIntervalMinutes minutes.'),
        ),
      );
    }
    await _recordQuizSessionIfNeeded();
    await _clearSessionState(suspendPersistence: true);
    final resumedTargetApp = await _launchUnlockedTargetAppIfNeeded();
    if (showTransientUnlockMessages &&
        !resumedTargetApp &&
        _shouldAttemptTargetLaunch &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unlocked, but ${widget.packageName} could not be opened automatically.',
          ),
        ),
      );
    }
    Navigator.of(context).pop(true);
  }

  Future<_LockedQuizResultAction> _showLockedRoundResults({
    required bool passed,
    required bool exhausted,
    LockedAppQuizScoreSummary? roundSummaryOverride,
    LockedAppQuizScoreSummary? overallSummaryOverride,
    int? totalQuestionsOverride,
    int? requiredCorrectAnswersOverride,
    String? titleOverride,
    String? messageOverride,
    String? scoreLabelOverride,
    bool showRetryWrongAnswersAction = false,
  }) async {
    final roundSummary = roundSummaryOverride ?? _lockedSessionScore;
    final overallSummary =
        overallSummaryOverride ?? _lockedQuizProgress.overallScore;
    final action = await showModalBottomSheet<_LockedQuizResultAction>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        return _LockedQuizResultSheet(
          packageName: widget.packageName,
          totalQuestions: totalQuestionsOverride ?? _challengeQuestions.length,
          requiredCorrectAnswers:
              requiredCorrectAnswersOverride ?? _requiredCorrectAnswers,
          roundSummary: roundSummary,
          overallSummary: overallSummary,
          passed: passed,
          exhausted: exhausted,
          titleOverride: titleOverride,
          messageOverride: messageOverride,
          scoreLabelOverride: scoreLabelOverride,
          showRetryWrongAnswersAction: showRetryWrongAnswersAction,
        );
      },
    );
    return action ?? _LockedQuizResultAction.close;
  }

  Future<void> _handleRoundCompleted({bool forceFullSetSummary = false}) async {
    final required = _requiredCorrectAnswers <= 0 ? 1 : _requiredCorrectAnswers;
    final passed = _correctCount >= required;
    final exhausted =
        _hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        ((_lockedQuizSelection?.allConfiguredQuestionsExhausted ?? false) ||
            forceFullSetSummary);

    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      if (_lockedReviewWrongOnlyRound) {
        setState(() => _lockedReviewWrongOnlyRound = false);
        await _completeSuccessfulUnlock(showFullSetResultSheet: false);
        return;
      }
      if (passed) {
        await _completeSuccessfulUnlock(
          showFullSetResultSheet: forceFullSetSummary,
        );
        return;
      }
      final resultAction = await _showLockedRoundResults(
        passed: false,
        exhausted: exhausted,
      );
      if (!mounted) {
        return;
      }
      if (exhausted) {
        await _loadQuestions();
        return;
      }
      if (resultAction == _LockedQuizResultAction.primary) {
        _startNewRound();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not enough correct answers yet. Start another round.'),
        ),
      );
      _startNewRound();
      return;
    }

    switch (QuizSessionService.completionAction(
      practiceMode: _isPracticeMode,
      passed: passed,
    )) {
      case QuizRoundCompletionAction.showPracticeResults:
        final action = await _showPracticeResults();
        if (!mounted) {
          return;
        }
        switch (action) {
          case PracticeQuizRoundAction.retryWrongOnly:
            await _startPracticeContinuationRound(retryWrongOnly: true);
            return;
          case PracticeQuizRoundAction.continueWithRemaining:
            await _startPracticeContinuationRound(retryWrongOnly: false);
            return;
          case PracticeQuizRoundAction.finish:
            await _finishPracticeSession();
            return;
        }
      case QuizRoundCompletionAction.unlock:
        await _completeSuccessfulUnlock();
        return;
      case QuizRoundCompletionAction.offerRetry:
        final retry = await _askTryAgain();
        if (!mounted) {
          return;
        }
        if (retry) {
          _startNewRound();
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Not enough correct answers yet. Start another round.',
            ),
          ),
        );
        _startNewRound();
        return;
    }
  }

  void _clearCurrentInteractionState() {
    _selectedOption = null;
    _selectedMultipleOptions.clear();
    _matchingSelections.clear();
    _typedAnswerController.clear();
    _typedAnswerHasContent = false;
    _flashcardRevealed = false;
    _flashcardRemembered = null;
  }

  bool _willStrictQuizBeCompleteAfterAnswer(QuestionModel current) {
    if (!_hasStrictAssignedQuiz ||
        _isPracticeMode ||
        _lockedQuizConfiguredTotal <= 0) {
      return false;
    }
    if (_lockedQuizCompletedCount >= _lockedQuizConfiguredTotal) {
      return true;
    }

    final completedKeys = <String>{
      ...(_lockedExhaustedQuestionKeys.isNotEmpty
          ? _lockedExhaustedQuestionKeys
          : _lockedQuizProgress.attemptedQuestionKeys),
      _overallQuestionKey(current),
    };
    final scopedKeys = _lockedScopedQuestionKeys;
    final completedCount = scopedKeys.isEmpty
        ? completedKeys.length
        : completedKeys.where(scopedKeys.contains).length;
    return completedCount >= _lockedQuizConfiguredTotal;
  }

  Future<void> _enqueueAnswerPostProcessing(Future<void> Function() task) {
    final next = _answerPostProcessingQueue.then<void>((_) => task());
    _answerPostProcessingQueue = next.catchError((Object _, StackTrace __) {});
    return next;
  }

  Future<void> _runAnswerPostProcessing({
    required QuestionModel current,
    required Map<String, Object?> normalizedAnswerState,
    required bool isCorrect,
  }) async {
    await _db.recordStudyStat(correct: isCorrect);
    await _db.recordStudyAttempt(
      correct: isCorrect,
      difficulty: current.difficulty,
      sourceFile: current.sourceFile,
    );
    await QuizPersonalizationService.recordAttempt(
      question: current,
      quizType: _quizTypeFor(current),
      correct: isCorrect,
      answerState: normalizedAnswerState,
    );
    await AchievementService.instance.recordAnswerAttempt(correct: isCorrect);
    if (mounted && (!_hasStrictAssignedQuiz || _isPracticeMode)) {
      unawaited(
        AchievementUnlockFeedbackService.checkAndNotify(
          context,
          trigger: 'quiz_answer',
        ),
      );
    }
    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      await LockedAppQuizService.recordAnswer(
        packageName: widget.packageName,
        question: current,
        isCorrect: isCorrect,
      );
      final allLockedConfigs = await LockedAppQuizService.loadConfigs();
      final allLockedProgress = await LockedAppQuizService.loadAllProgress();
      final sharedScopePackages =
          LockedAppQuizService.resolveSharedScopePackages(
            packageName: widget.packageName,
            configs: allLockedConfigs,
            sourceFileNames: _effectiveScopedSourceFiles(),
          );
      final nextLockedQuizProgress =
          allLockedProgress[widget.packageName] ?? LockedAppQuizProgress.empty;
      final nextLockedSharedScopeIncludesOtherApps = sharedScopePackages.any(
        (name) => name != widget.packageName,
      );
      final nextLockedExhaustedQuestionKeys =
          LockedAppQuizService.aggregateExhaustedQuestionKeysForPackages(
            allLockedProgress,
            sharedScopePackages,
          );
      final packageExhaustedQuestionKeys = <String>{
        ...nextLockedQuizProgress.attemptedQuestionKeys,
        ...nextLockedQuizProgress.masteredQuestionKeys,
      };
      final progressMetrics = _calculateLockedPoolProgress(
        configuredPoolQuestionKeys: _lockedScopedQuestionKeys,
        sharedScopeQuestionKeys: _lockedAllPoolQuestionKeys,
        exhaustedQuestionKeys: nextLockedExhaustedQuestionKeys,
        packageExhaustedQuestionKeys: packageExhaustedQuestionKeys,
      );

      if (mounted) {
        setState(() {
          _lockedQuizProgress = nextLockedQuizProgress;
          _lockedSharedScopeIncludesOtherApps =
              nextLockedSharedScopeIncludesOtherApps;
          _lockedExhaustedQuestionKeys = nextLockedExhaustedQuestionKeys;
          _lockedTotalAcrossPoolCount =
              progressMetrics.totalAcrossDisplayPoolCount;
          _lockedAnsweredAcrossPoolCount =
              progressMetrics.answeredAcrossDisplayPoolCount;
          _lockedAnsweredByOtherAppsCount =
              progressMetrics.answeredByOtherAppsCount;
        });
      } else {
        _lockedQuizProgress = nextLockedQuizProgress;
        _lockedSharedScopeIncludesOtherApps =
            nextLockedSharedScopeIncludesOtherApps;
        _lockedExhaustedQuestionKeys = nextLockedExhaustedQuestionKeys;
        _lockedTotalAcrossPoolCount =
            progressMetrics.totalAcrossDisplayPoolCount;
        _lockedAnsweredAcrossPoolCount =
            progressMetrics.answeredAcrossDisplayPoolCount;
        _lockedAnsweredByOtherAppsCount =
            progressMetrics.answeredByOtherAppsCount;
      }
    }
    if (!_hasStrictAssignedQuiz || _isPracticeMode) {
      unawaited(
        _sync
            .enqueueChange(
              entityType: 'study_attempt',
              action: 'create',
              payload: {
                'id':
                    '${widget.packageName}_${DateTime.now().microsecondsSinceEpoch}',
                'package_name': widget.packageName,
                'correct': isCorrect,
                'difficulty': current.difficulty,
                'source_file': current.sourceFile,
                'created_at': DateTime.now().toIso8601String(),
              },
            )
            .catchError((_) => null),
      );
    }
    await _refreshAdaptiveSignals();
  }

  Future<void> _recordAnswerOutcome({
    required QuestionModel current,
    required Map<String, Object?> answerState,
    required bool isCorrect,
    required bool requireManualAdvance,
  }) async {
    final questionKey = _questionKey(current, _questionIndex);
    final normalizedAnswerState = <String, Object?>{
      ...answerState,
      'is_correct': isCorrect,
      'awaiting_next': requireManualAdvance,
    };
    final overallQuestionKey = _overallQuestionKey(current);
    final nextPracticeProgress = _isPracticeMode
        ? QuizSessionService.recordPracticeAttempt(
            previous: _practiceProgressByQuestionKey[overallQuestionKey],
            isCorrect: isCorrect,
          )
        : null;
    if (mounted) {
      setState(() {
        _answerStatesByQuestionKey[questionKey] = normalizedAnswerState;
        if (nextPracticeProgress != null) {
          _practiceProgressByQuestionKey[overallQuestionKey] =
              nextPracticeProgress;
        }
        if (!_isPracticeMode && !_hasStrictAssignedQuiz) {
          _openConsumedQuestionKeys = {
            ..._openConsumedQuestionKeys,
            overallQuestionKey,
          };
          final availability = _computeOpenQuizTypeAvailability(
            poolQuestions: _questions,
            consumedQuestionKeys: _openConsumedQuestionKeys,
            selectedTypes: _effectiveOpenSelectedQuizTypes,
          );
          _openTotalAvailableCountsByType = availability.totalByType;
          _openRemainingAvailableCountsByType = availability.remainingByType;
        }
        _lockedSessionScore = _buildLockedSessionScoreSummary(
          _challengeQuestions,
          _answerStatesByQuestionKey,
        );
      });
    } else {
      _answerStatesByQuestionKey[questionKey] = normalizedAnswerState;
      if (nextPracticeProgress != null) {
        _practiceProgressByQuestionKey[overallQuestionKey] =
            nextPracticeProgress;
      }
      if (!_isPracticeMode && !_hasStrictAssignedQuiz) {
        _openConsumedQuestionKeys = {
          ..._openConsumedQuestionKeys,
          overallQuestionKey,
        };
        final availability = _computeOpenQuizTypeAvailability(
          poolQuestions: _questions,
          consumedQuestionKeys: _openConsumedQuestionKeys,
          selectedTypes: _effectiveOpenSelectedQuizTypes,
        );
        _openTotalAvailableCountsByType = availability.totalByType;
        _openRemainingAvailableCountsByType = availability.remainingByType;
      }
      _lockedSessionScore = _buildLockedSessionScoreSummary(
        _challengeQuestions,
        _answerStatesByQuestionKey,
      );
    }

    final postProcessing = _enqueueAnswerPostProcessing(
      () => _runAnswerPostProcessing(
        current: current,
        normalizedAnswerState: normalizedAnswerState,
        isCorrect: isCorrect,
      ),
    );
    final reachedEnd = _questionIndex + 1 >= _challengeQuestions.length;
    final nextCorrectCount = _correctCount + (isCorrect ? 1 : 0);
    final milestoneReached = isCorrect
        ? _resolveQuizNativeMilestone(nextCorrectCount)
        : null;
    final strictCumulativeCompleted = _willStrictQuizBeCompleteAfterAnswer(
      current,
    );
    final nextQuestionIndex = _hasStrictAssignedQuiz && !_isPracticeMode
        ? _nextUnmasteredQuestionIndex(_questionIndex + 1)
        : null;
    final reachedStrictFullCompletion =
        _hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        !_lockedReviewWrongOnlyRound &&
        strictCumulativeCompleted;
    final shouldUnlockNow = _lockedReviewWrongOnlyRound
        ? false
        : reachedStrictFullCompletion ||
              QuizSessionService.shouldUnlockImmediately(
                practiceMode: _isPracticeMode,
                nextCorrectCount: nextCorrectCount,
                requiredCorrectAnswers: _requiredCorrectAnswers,
              );

    if (!mounted) {
      return;
    }

    final requiresRoundCompletion =
        (_hasStrictAssignedQuiz &&
            !_isPracticeMode &&
            nextQuestionIndex == null) ||
        reachedEnd;

    if (!shouldUnlockNow && !requiresRoundCompletion) {
      if (requireManualAdvance) {
        setState(() => _isSubmitting = false);
        await _persistSessionState();
        unawaited(postProcessing.catchError((Object _, StackTrace __) {}));
        return;
      }
      if (milestoneReached != null &&
          await _tryShowQuizNativeMilestoneCard(milestoneReached)) {
        setState(() {
          _correctCount = nextCorrectCount;
          _clearCurrentInteractionState();
          _isSubmitting = false;
          _quizNativeVisibleMilestone = milestoneReached;
          _quizNativeShownMilestones.add(milestoneReached);
        });
        await _persistSessionState();
        unawaited(postProcessing.catchError((Object _, StackTrace __) {}));
        return;
      }
      setState(() {
        _correctCount = nextCorrectCount;
        if (_hasStrictAssignedQuiz && !_isPracticeMode) {
          _questionIndex = nextQuestionIndex ?? (_questionIndex + 1);
        } else {
          _questionIndex += 1;
        }
        _clearCurrentInteractionState();
        _isSubmitting = false;
      });
      await _persistSessionState();
      unawaited(postProcessing.catchError((Object _, StackTrace __) {}));
      if (isCorrect) {
        _animationController.forward(from: 0);
      }
      return;
    }

    await postProcessing;
    if (!mounted) {
      return;
    }

    if (shouldUnlockNow) {
      setState(() {
        _correctCount = nextCorrectCount;
        _clearCurrentInteractionState();
        _isSubmitting = false;
      });
      await _persistSessionState();
      await _completeSuccessfulUnlock(
        showFullSetResultSheet: strictCumulativeCompleted,
      );
      return;
    }

    setState(() {
      _correctCount = nextCorrectCount;
      if (!reachedEnd && !shouldUnlockNow) {
        if (_hasStrictAssignedQuiz && !_isPracticeMode) {
          if (nextQuestionIndex != null) {
            _questionIndex = nextQuestionIndex;
          } else {
            _questionIndex += 1;
          }
        } else {
          _questionIndex += 1;
        }
      }
      _clearCurrentInteractionState();
      _isSubmitting = false;
    });
    await _persistSessionState();

    if (_hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        nextQuestionIndex == null) {
      await _handleRoundCompleted(
        forceFullSetSummary: strictCumulativeCompleted,
      );
      return;
    }

    if (reachedEnd) {
      await _handleRoundCompleted(
        forceFullSetSummary: strictCumulativeCompleted,
      );
      return;
    }

    if (isCorrect) {
      _animationController.forward(from: 0);
    }
  }

  int? _resolveQuizNativeMilestone(int nextCorrectCount) {
    if (!_quizNativeMilestoneFeatureEnabled) {
      return null;
    }
    if (_quizNativeShownMilestones.contains(nextCorrectCount)) {
      return null;
    }
    if (_quizNativeMilestones.contains(nextCorrectCount)) {
      return nextCorrectCount;
    }
    return null;
  }

  Future<bool> _tryShowQuizNativeMilestoneCard(int milestone) async {
    await _logQuizNativeEvent(
      'quiz_native_ad_requested',
      milestone: milestone,
    );

    if (_isQuizNativeMilestoneAdReady(milestone)) {
      await _logQuizNativeEvent('quiz_native_ad_loaded', milestone: milestone);
      await _logQuizNativeEvent('quiz_native_ad_shown', milestone: milestone);
      return true;
    }

    await _logQuizNativeEvent(
      'quiz_native_ad_failed',
      milestone: milestone,
      reason: _quizNativeMilestoneFeatureEnabled
          ? 'not_ready_or_no_fill'
          : 'disabled_or_unconfigured',
    );
    if (_quizNativeMilestoneFeatureEnabled && !_quizNativeAdLoading) {
      unawaited(_loadQuizNativeAd());
    }
    return false;
  }

  Future<void> _advanceAfterQuizNativeMilestoneCard() async {
    final milestone = _quizNativeVisibleMilestone;
    if (milestone == null ||
        _isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    await _logQuizNativeEvent(
      'quiz_native_ad_next_clicked',
      milestone: milestone,
    );

    final nextQuestionIndex = _hasStrictAssignedQuiz && !_isPracticeMode
        ? _nextUnmasteredQuestionIndex(_questionIndex + 1)
        : null;
    final reachedEnd = _hasStrictAssignedQuiz && !_isPracticeMode
        ? nextQuestionIndex == null
        : _questionIndex + 1 >= _challengeQuestions.length;

    setState(() {
      _quizNativeVisibleMilestone = null;
      if (!reachedEnd) {
        if (_hasStrictAssignedQuiz && !_isPracticeMode) {
          _questionIndex = nextQuestionIndex ?? (_questionIndex + 1);
        } else {
          _questionIndex += 1;
        }
      }
      _isSubmitting = false;
    });

    _disposeQuizNativeAd();
    if (_quizNativeMilestoneFeatureEnabled) {
      unawaited(_loadQuizNativeAd());
    }

    await _persistSessionState();

    if (reachedEnd) {
      await _handleRoundCompleted(forceFullSetSummary: _isFullLockedQuizCompleted);
      return;
    }

    _animationController.forward(from: 0);
  }

  Future<void> _answerSingleChoice(int selected) async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    setState(() {
      _selectedOption = selected;
      _isSubmitting = true;
    });

    final current = _challengeQuestions[_questionIndex];
    final isCorrect = selected == current.correctIndex;

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: <String, Object?>{
        'question_type': _quizTypeFor(current).id,
        'selected_index': selected,
        'is_correct': isCorrect,
      },
    );
  }

  Future<void> _submitTypedAnswer() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    final response = _typedAnswerController.text.trim();
    if (response.isEmpty) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final type = _quizTypeFor(current);
    bool isCorrect;
    late final Map<String, Object?> answerState;

    if (type == QuizType.fillInTheBlanks || type == QuizType.identification) {
      isCorrect = _matchesTypedAnswer(response, current.acceptableAnswers);
      answerState = <String, Object?>{
        'question_type': type.id,
        'typed_answer': response,
        'acceptable_answers': current.acceptableAnswers,
        'is_correct': isCorrect,
      };
    } else if (type == QuizType.evaluation) {
      final score = _scoreEvaluationAnswer(current, response);
      isCorrect = score.isCorrect;
      answerState = <String, Object?>{
        'question_type': type.id,
        'typed_answer': response,
        'matched_keywords': score.matchedKeywords,
        'is_correct': isCorrect,
      };
    } else {
      return;
    }

    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: answerState,
    );
  }

  void _toggleMultipleResponseOption(int index) {
    if (_isSubmitting || _isCompletingUnlock || _currentQuestionAwaitingNext) {
      return;
    }
    setState(() {
      if (_selectedMultipleOptions.contains(index)) {
        _selectedMultipleOptions.remove(index);
      } else {
        _selectedMultipleOptions.add(index);
      }
    });
    _scheduleSessionPersist();
  }

  Future<void> _submitMultipleResponse() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length ||
        _selectedMultipleOptions.isEmpty) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final correctIndices = current.correctIndices.toSet();
    final selectedIndices = _selectedMultipleOptions.toSet();
    final isCorrect = _sameIndices(selectedIndices, correctIndices);

    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: <String, Object?>{
        'question_type': QuizType.multipleResponse.id,
        'selected_indices': _normalizedIndices(
          selectedIndices,
          current.options.length,
        ),
        'is_correct': isCorrect,
      },
    );
  }

  void _setMatchingSelection(int leftIndex, int? rightIndex) {
    if (_isSubmitting || _isCompletingUnlock || _currentQuestionAwaitingNext) {
      return;
    }
    setState(() {
      if (rightIndex == null) {
        _matchingSelections.remove(leftIndex);
      } else {
        _matchingSelections.removeWhere(
          (candidateLeftIndex, candidateRightIndex) =>
              candidateLeftIndex != leftIndex &&
              candidateRightIndex == rightIndex,
        );
        _matchingSelections[leftIndex] = rightIndex;
      }
    });
    _scheduleSessionPersist();
  }

  bool get _isCurrentQuestionMatching {
    if (_questionIndex < 0 || _questionIndex >= _challengeQuestions.length) {
      return false;
    }
    return _quizTypeFor(_challengeQuestions[_questionIndex]) ==
        QuizType.matching;
  }

  void _onMatchingDragStarted() {
    if (!_isCurrentQuestionMatching) {
      return;
    }
    _matchingDragActive = true;
    _refreshMatchingAutoScrollVelocity();
  }

  void _onMatchingDragUpdated(Offset globalPosition) {
    if (!_isCurrentQuestionMatching) {
      _onMatchingDragEnded();
      return;
    }
    _matchingDragActive = true;
    _matchingDragGlobalPosition = globalPosition;
    _refreshMatchingAutoScrollVelocity();
  }

  void _onMatchingDragEnded() {
    _matchingDragActive = false;
    _matchingDragGlobalPosition = null;
    _setMatchingAutoScrollVelocity(0);
  }

  @visibleForTesting
  double get debugMatchingScrollOffset =>
      _quizScrollController.hasClients ? _quizScrollController.offset : 0;

  @visibleForTesting
  bool get debugMatchingDragActive => _matchingDragActive;

  @visibleForTesting
  void debugActivateMatchingDragAt(Offset globalPosition) {
    _matchingDragActive = true;
    _matchingDragGlobalPosition = globalPosition;
    _refreshMatchingAutoScrollVelocity();
  }

  @visibleForTesting
  void debugDeactivateMatchingDrag() {
    _onMatchingDragEnded();
  }

  @visibleForTesting
  int get debugCurrentQuestionIndex => _questionIndex;

  @visibleForTesting
  int get debugChallengeQuestionCount => _challengeQuestions.length;

  @visibleForTesting
  int get debugCorrectCount => _correctCount;

  @visibleForTesting
  bool get debugCurrentQuestionAwaitingNext => _currentQuestionAwaitingNext;

  @visibleForTesting
  Map<int, Map<String, Object?>> get debugAnswerStates =>
      _answerStatesByQuestionKey;

  @visibleForTesting
  void debugSetQuizNativeMilestoneAvailability(Set<int> milestones) {
    _debugQuizNativeAvailableMilestones
      ..clear()
      ..addAll(milestones);
    if (mounted) {
      setState(() {});
    }
  }

  @visibleForTesting
  void debugSetQuizNativeForceEnabled(bool enabled) {
    _debugQuizNativeForceEnabled = enabled;
    if (mounted) {
      setState(() {});
    }
  }

  void _handleGlobalPointerEvent(PointerEvent event) {
    if (!_matchingDragActive) {
      return;
    }
    if (event is! PointerMoveEvent) {
      return;
    }
    _matchingDragGlobalPosition = event.position;
    _refreshMatchingAutoScrollVelocity();
  }

  void _refreshMatchingAutoScrollVelocity() {
    if (!_matchingDragActive || !_quizScrollController.hasClients) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    final dragGlobalPosition = _matchingDragGlobalPosition;
    if (dragGlobalPosition == null) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    final viewportContext = _quizScrollViewKey.currentContext;
    final renderObject =
        viewportContext?.findRenderObject() ?? context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    final viewportTop = renderObject.localToGlobal(Offset.zero).dy;
    final viewportHeight = renderObject.size.height;
    if (viewportHeight <= 0) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    final localY = dragGlobalPosition.dy - viewportTop;
    final edgeSize = math.min(
      _matchingAutoScrollActivationEdge,
      viewportHeight / 2,
    );
    if (edgeSize <= 0) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    var normalizedDirection = 0.0;
    if (localY < edgeSize) {
      normalizedDirection = -((edgeSize - localY) / edgeSize).clamp(0.0, 1.0);
    } else if (localY > viewportHeight - edgeSize) {
      normalizedDirection = ((localY - (viewportHeight - edgeSize)) / edgeSize)
          .clamp(0.0, 1.0);
    }

    final magnitude = normalizedDirection.abs();
    if (magnitude < 0.05) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    final speed =
        _matchingAutoScrollMinVelocity +
        ((_matchingAutoScrollMaxVelocity - _matchingAutoScrollMinVelocity) *
            magnitude);
    _setMatchingAutoScrollVelocity(speed * normalizedDirection.sign);
  }

  void _setMatchingAutoScrollVelocity(double velocity) {
    final normalizedVelocity = velocity.abs() < 1 ? 0.0 : velocity;
    _matchingAutoScrollVelocity = normalizedVelocity;
    if (_matchingAutoScrollVelocity == 0) {
      _matchingAutoScrollTimer?.cancel();
      _matchingAutoScrollTimer = null;
      return;
    }
    _matchingAutoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _tickMatchingAutoScroll(),
    );
  }

  void _tickMatchingAutoScroll() {
    if (!_matchingDragActive ||
        _matchingAutoScrollVelocity == 0 ||
        !_quizScrollController.hasClients) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    final position = _quizScrollController.position;
    final nextPixels = (position.pixels + (_matchingAutoScrollVelocity / 60))
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((nextPixels - position.pixels).abs() < 0.1) {
      _setMatchingAutoScrollVelocity(0);
      return;
    }

    _quizScrollController.jumpTo(nextPixels.toDouble());
    _refreshMatchingAutoScrollVelocity();
  }

  Future<void> _submitMatching() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final leftItems = current.matchingLeftItems;
    final rightItems = current.matchingRightItems;
    if (leftItems.isEmpty ||
        rightItems.isEmpty ||
        _matchingSelections.length < leftItems.length) {
      return;
    }

    var isCorrect = true;
    for (var i = 0; i < current.matchingPairs.length; i++) {
      final expectedRight = current.matchingPairs[i]['right'] ?? '';
      final selectedRightIndex = _matchingSelections[i];
      if (selectedRightIndex == null ||
          selectedRightIndex < 0 ||
          selectedRightIndex >= rightItems.length ||
          rightItems[selectedRightIndex] != expectedRight) {
        isCorrect = false;
        break;
      }
    }

    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: <String, Object?>{
        'question_type': QuizType.matching.id,
        'matching_selections': {
          for (final entry in _matchingSelections.entries)
            entry.key.toString(): entry.value,
        },
        'is_correct': isCorrect,
      },
    );
  }

  void _toggleFlashcardFace() {
    if (_isSubmitting || _isCompletingUnlock) {
      return;
    }
    setState(() => _flashcardRevealed = !_flashcardRevealed);
    _scheduleSessionPersist();
  }

  void _markFlashcardRecall(bool remembered) {
    if (_isSubmitting || _isCompletingUnlock || !_flashcardRevealed) {
      return;
    }
    setState(() => _flashcardRemembered = remembered);
    _scheduleSessionPersist();
  }

  Future<void> _submitFlashcardNext() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length ||
        !_flashcardRevealed ||
        _flashcardRemembered == null) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final remembered = _flashcardRemembered ?? false;
    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: remembered,
      requireManualAdvance: false,
      answerState: <String, Object?>{
        'question_type': QuizType.flashcard.id,
        'flashcard_revealed': true,
        'flashcard_remembered': remembered,
        'is_correct': remembered,
      },
    );
  }

  Widget _buildSingleChoiceOptions(QuestionModel question) {
    final visibleIndices = _visibleOptionIndices(question);
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final selectedFromState = (answerState?['selected_index'] as num?)?.toInt();
    final selectedIndex = selectedFromState ?? _selectedOption;
    final isAnswered = answerState != null;
    final answeredCorrectly = _answerStateIsCorrect(answerState);
    final awaitingNext = _answerStateAwaitingNext(answerState);
    return Column(
      children: [
        ...List.generate(visibleIndices.length, (displayIndex) {
          final optionIndex = visibleIndices[displayIndex];
          final isSelected = selectedIndex == optionIndex;
          final isCorrect = optionIndex == question.correctIndex;
          final showCorrectAnswer =
              isAnswered &&
              ((answeredCorrectly && isSelected && isCorrect) ||
                  (awaitingNext && isCorrect));
          final showWrongSelection =
              isAnswered && awaitingNext && isSelected && !isCorrect;

          Color borderColor = Colors.white24;
          Color bgColor = Colors.white.withValues(alpha: 0.08);

          if (showCorrectAnswer) {
            borderColor = AppTheme.successColor;
            bgColor = AppTheme.successColor.withValues(alpha: 0.2);
          } else if (showWrongSelection) {
            borderColor = AppTheme.errorColor;
            bgColor = AppTheme.errorColor.withValues(alpha: 0.18);
          }

          IconData? trailingIcon;
          Color? trailingColor;
          if (showCorrectAnswer) {
            trailingIcon = Icons.check_circle_rounded;
            trailingColor = AppTheme.successColor;
          } else if (showWrongSelection) {
            trailingIcon = Icons.cancel_rounded;
            trailingColor = AppTheme.errorColor;
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Semantics(
              button: true,
              enabled: !_isSubmitting && !_currentQuestionAwaitingNext,
              label:
                  'Answer ${String.fromCharCode(65 + displayIndex)}: ${question.options[optionIndex]}',
              child: InkWell(
                onTap: _isSubmitting || _currentQuestionAwaitingNext
                    ? null
                    : () => _answerSingleChoice(optionIndex),
                borderRadius: BorderRadius.circular(16),
                child: Ink(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: borderColor),
                    color: bgColor,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 13,
                          backgroundColor: Colors.white24,
                          child: Text(
                            String.fromCharCode(65 + displayIndex),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            question.options[optionIndex],
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        if (trailingIcon != null)
                          Icon(trailingIcon, color: trailingColor),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildTrueFalseOptions(QuestionModel question) {
    final visibleIndices = _visibleOptionIndices(question);
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final selectedFromState = (answerState?['selected_index'] as num?)?.toInt();
    final selectedIndex = selectedFromState ?? _selectedOption;
    final isAnswered = answerState != null;
    final answeredCorrectly = _answerStateIsCorrect(answerState);
    final awaitingNext = _answerStateAwaitingNext(answerState);
    return Column(
      children: [
        ...visibleIndices.map((optionIndex) {
          final optionText = _optionText(question, optionIndex);
          final isSelected = selectedIndex == optionIndex;
          final isCorrect = optionIndex == question.correctIndex;
          final showCorrectAnswer =
              isAnswered &&
              ((answeredCorrectly && isSelected && isCorrect) ||
                  (awaitingNext && isCorrect));
          final showWrongSelection =
              isAnswered && awaitingNext && isSelected && !isCorrect;

          Color borderColor = Colors.white24;
          Color background = Colors.white.withValues(alpha: 0.08);
          if (showCorrectAnswer) {
            borderColor = AppTheme.successColor;
            background = AppTheme.successColor.withValues(alpha: 0.2);
          } else if (showWrongSelection) {
            borderColor = AppTheme.errorColor;
            background = AppTheme.errorColor.withValues(alpha: 0.18);
          } else if (isSelected) {
            borderColor = Colors.white70;
            background = Colors.white.withValues(alpha: 0.16);
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: _isSubmitting || _currentQuestionAwaitingNext
                    ? null
                    : () => _answerSingleChoice(optionIndex),
                icon: Icon(
                  optionText.toLowerCase() == 'true'
                      ? Icons.check_circle_outline_rounded
                      : Icons.highlight_off_rounded,
                ),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                  side: BorderSide(color: borderColor),
                  backgroundColor: background,
                  foregroundColor: Colors.white,
                  alignment: Alignment.centerLeft,
                ),
                label: Text(optionText),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMultipleResponseOptions(QuestionModel question) {
    final correctIndices = question.correctIndices.toSet();
    final visibleIndices = _visibleOptionIndices(question);
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final selectedFromState =
        (answerState?['selected_indices'] as List?)
            ?.map((value) => value is num ? value.toInt() : null)
            .whereType<int>()
            .toSet() ??
        _selectedMultipleOptions.toSet();
    final reviewLocked = _answerStateAwaitingNext(answerState);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              const Icon(Icons.done_all_rounded, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Select all that apply.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ...List.generate(visibleIndices.length, (displayIndex) {
          final optionIndex = visibleIndices[displayIndex];
          final isSelected = selectedFromState.contains(optionIndex);
          final isCorrect = correctIndices.contains(optionIndex);
          final showSubmittedState = answerState != null;

          Color borderColor = Colors.white24;
          Color bgColor = Colors.white.withValues(alpha: 0.08);
          IconData trailingIcon = Icons.add_task_rounded;
          Color trailingColor = Colors.white70;

          if (showSubmittedState && isCorrect) {
            borderColor = AppTheme.successColor;
            bgColor = AppTheme.successColor.withValues(alpha: 0.2);
            trailingIcon = Icons.check_circle_rounded;
            trailingColor = AppTheme.successColor;
          } else if (showSubmittedState && isSelected && !isCorrect) {
            borderColor = AppTheme.errorColor;
            bgColor = AppTheme.errorColor.withValues(alpha: 0.18);
            trailingIcon = Icons.cancel_rounded;
            trailingColor = AppTheme.errorColor;
          } else if (isSelected) {
            borderColor = Colors.white;
            bgColor = Colors.white.withValues(alpha: 0.16);
            trailingIcon = Icons.check_circle_outline_rounded;
            trailingColor = Colors.white;
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: InkWell(
              onTap: _isSubmitting || reviewLocked
                  ? null
                  : () => _toggleMultipleResponseOption(optionIndex),
              borderRadius: BorderRadius.circular(16),
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: borderColor),
                  color: bgColor,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: Colors.white24,
                        child: Text(
                          String.fromCharCode(65 + displayIndex),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          question.options[optionIndex],
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      Icon(trailingIcon, color: trailingColor),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
        const SizedBox(height: 6),
        if (!reviewLocked)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isSubmitting || _selectedMultipleOptions.isEmpty
                  ? null
                  : _submitMultipleResponse,
              icon: const Icon(Icons.done_all_rounded),
              label: Text(
                _selectedMultipleOptions.isEmpty
                    ? 'Choose at least one answer'
                    : 'Submit answers',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTypedAnswerPanel(QuestionModel question) {
    final quizType = _quizTypeFor(question);
    final isEvaluation = quizType == QuizType.evaluation;
    final isIdentification = quizType == QuizType.identification;
    final reference = question.evaluationReferenceAnswer ?? '';
    final reviewLocked = _currentQuestionAwaitingNext;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              Icon(
                isEvaluation
                    ? Icons.edit_note_rounded
                    : isIdentification
                    ? Icons.search_rounded
                    : Icons.keyboard_rounded,
                color: Colors.white,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isEvaluation
                      ? 'Write a clear explanation in your own words.'
                      : isIdentification
                      ? 'Type the exact term or headword that matches the clue.'
                      : 'Type the missing word or phrase.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _typedAnswerController,
          enabled: !_isSubmitting && !reviewLocked,
          minLines: isEvaluation ? 5 : 1,
          maxLines: isEvaluation ? 8 : 2,
          textInputAction: TextInputAction.done,
          onChanged: _handleTypedAnswerChanged,
          decoration: InputDecoration(
            hintText: isEvaluation
                ? 'Write your answer here'
                : isIdentification
                ? 'Type the exact term'
                : 'Type your answer',
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.08),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: Colors.white70),
            ),
          ),
          style: const TextStyle(color: Colors.white),
        ),
        if (isEvaluation && reference.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Your answer is checked against the lesson reference.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
        ] else ...[
          const SizedBox(height: 10),
          Text(
            isIdentification
                ? 'Use the exact source term or headword.'
                : 'Use the exact word or a close source-based phrase.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
        ],
        const SizedBox(height: 12),
        if (!reviewLocked)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isSubmitting || !_typedAnswerHasContent
                  ? null
                  : _submitTypedAnswer,
              icon: Icon(
                isEvaluation ? Icons.rate_review_rounded : Icons.check_rounded,
              ),
              label: Text(isEvaluation ? 'Check response' : 'Check answer'),
            ),
          ),
      ],
    );
  }

  Widget _buildMatchingPanel(QuestionModel question) {
    final leftItems = question.matchingLeftItems;
    final rightItems = question.matchingRightItems;
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final reviewLocked = _answerStateAwaitingNext(answerState);
    final restoredSelections = <int, int>{};
    final rawSelections = answerState?['matching_selections'];
    if (rawSelections is Map) {
      for (final entry in rawSelections.entries) {
        final left = int.tryParse('${entry.key}');
        final right = (entry.value as num?)?.toInt();
        if (left != null && right != null) {
          restoredSelections[left] = right;
        }
      }
    }
    final activeSelections = answerState == null
        ? _matchingSelections
        : restoredSelections;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              const Icon(Icons.hub_rounded, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Match each item with its correct pair.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Drag each answer card into the correct match slot. Each answer can be used once.',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: Colors.white70),
        ),
        const SizedBox(height: 10),
        Text(
          'Answer bank',
          style: theme.textTheme.labelLarge?.copyWith(color: Colors.white),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: List.generate(rightItems.length, (rightIndex) {
            final assignedLeft = _matchingAssignedLeftForRight(
              activeSelections,
              rightIndex,
            );
            final assignedLabel = assignedLeft == null
                ? null
                : leftItems[assignedLeft];
            return _MatchingDraggableOption(
              key: ValueKey<String>('matching-bank-option-$rightIndex'),
              data: rightIndex,
              label: rightItems[rightIndex],
              assignedLabel: assignedLabel,
              enabled: !_isSubmitting && !reviewLocked && assignedLeft == null,
              onDragStarted: _onMatchingDragStarted,
              onDragPositionChanged: _onMatchingDragUpdated,
              onDragEnded: _onMatchingDragEnded,
            );
          }),
        ),
        const SizedBox(height: 18),
        ...List.generate(leftItems.length, (leftIndex) {
          final selectedRight = activeSelections[leftIndex];
          final correctRight = _matchingCorrectRightIndex(question, leftIndex);
          final selectedLabel =
              selectedRight == null ||
                  selectedRight < 0 ||
                  selectedRight >= rightItems.length
              ? null
              : rightItems[selectedRight];
          final correctLabel =
              correctRight == null ||
                  correctRight < 0 ||
                  correctRight >= rightItems.length
              ? null
              : rightItems[correctRight];
          final isAnswered = answerState != null;
          final isCorrectPair =
              isAnswered &&
              selectedRight != null &&
              correctRight != null &&
              selectedRight == correctRight;
          final isWrongPair =
              isAnswered &&
              selectedRight != null &&
              correctRight != null &&
              selectedRight != correctRight;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DragTarget<int>(
              key: ValueKey<String>('matching-target-$leftIndex'),
              onWillAcceptWithDetails: (details) {
                _onMatchingDragUpdated(details.offset);
                return !_isSubmitting && !reviewLocked;
              },
              onMove: (details) {
                _onMatchingDragUpdated(details.offset);
              },
              onAcceptWithDetails: (details) {
                _onMatchingDragEnded();
                _setMatchingSelection(leftIndex, details.data);
              },
              builder: (context, candidateData, rejectedData) {
                final isActiveTarget = candidateData.isNotEmpty;
                Color borderColor = Colors.white24;
                Color backgroundColor = Colors.white.withValues(alpha: 0.08);
                if (isCorrectPair) {
                  borderColor = AppTheme.successColor;
                  backgroundColor = AppTheme.successColor.withValues(
                    alpha: 0.18,
                  );
                } else if (isWrongPair) {
                  borderColor = AppTheme.errorColor;
                  backgroundColor = AppTheme.errorColor.withValues(alpha: 0.16);
                } else if (isActiveTarget) {
                  borderColor = AppTheme.highlightColor;
                  backgroundColor = AppTheme.highlightColor.withValues(
                    alpha: 0.16,
                  );
                } else if (selectedLabel != null) {
                  borderColor = Colors.white70;
                  backgroundColor = Colors.white.withValues(alpha: 0.13);
                }

                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: backgroundColor,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              leftItems[leftIndex],
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (selectedLabel != null && !reviewLocked)
                            IconButton(
                              onPressed: () =>
                                  _setMatchingSelection(leftIndex, null),
                              icon: const Icon(
                                Icons.close_rounded,
                                color: Colors.white70,
                              ),
                              tooltip: 'Clear match',
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isActiveTarget
                                ? AppTheme.highlightColor
                                : Colors.white24,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isCorrectPair
                                  ? Icons.check_circle_rounded
                                  : isWrongPair
                                  ? Icons.cancel_rounded
                                  : Icons.compare_arrows_rounded,
                              color: isCorrectPair
                                  ? AppTheme.successColor
                                  : isWrongPair
                                  ? AppTheme.errorColor
                                  : Colors.white70,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                selectedLabel ??
                                    (isActiveTarget
                                        ? 'Drop here to connect this pair'
                                        : 'Drop an answer card here'),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: Colors.white,
                                  fontWeight: selectedLabel != null
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isCorrectPair) ...[
                        const SizedBox(height: 10),
                        const _MatchingStatusPill(
                          icon: Icons.check_circle_rounded,
                          label: 'Correct match',
                          color: AppTheme.successColor,
                        ),
                      ] else if (isWrongPair && correctLabel != null) ...[
                        const SizedBox(height: 10),
                        _MatchingStatusPill(
                          icon: Icons.info_rounded,
                          label: 'Correct pair: $correctLabel',
                          color: AppTheme.highlightColor,
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          );
        }),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                _isSubmitting ||
                    reviewLocked ||
                    activeSelections.length < leftItems.length
                ? null
                : _submitMatching,
            icon: const Icon(Icons.done_all_rounded),
            label: const Text('Submit matches'),
          ),
        ),
      ],
    );
  }

  Widget _buildIncorrectAnswerReviewPanel(QuestionModel question) {
    final answerState = _answerStateForQuestion(question, _questionIndex);
    if (answerState == null ||
        _answerStateIsCorrect(answerState) ||
        !_answerStateAwaitingNext(answerState)) {
      return const SizedBox.shrink();
    }

    final selectedLabel = _reviewSelectedAnswerLabel(question, _questionIndex);
    final correctLabel = _displayCorrectAnswerLabel(question);
    final explanation = _explanationTextFor(question);
    final reachedEnd = _questionIndex + 1 >= _challengeQuestions.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.errorColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppTheme.errorColor.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.lightbulb_rounded,
                    color: AppTheme.highlightColor,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Review the correct answer',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Your answer: $selectedLabel',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: Colors.white70),
              ),
              const SizedBox(height: 6),
              Text(
                'Correct answer: $correctLabel',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white24),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Explanation',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      explanation,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.92),
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _isSubmitting ? null : _advanceAfterAnswerReview,
            icon: Icon(
              reachedEnd ? Icons.flag_rounded : Icons.arrow_forward_rounded,
            ),
            label: Text(
              reachedEnd
                  ? (_isPracticeMode ? 'View results' : 'Finish round')
                  : 'Next',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFlashcardPanel(QuestionModel question) {
    final front = _flashcardFrontFor(question);
    final back = _flashcardBackFor(question);
    final showingBack = _flashcardRevealed;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              Icon(
                showingBack ? Icons.auto_awesome_rounded : Icons.style_rounded,
                color: Colors.white,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  showingBack
                      ? 'Tap again to review the front, then rate your recall.'
                      : 'Tap the card to flip and see the answer.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        InkWell(
          onTap: _isSubmitting ? null : _toggleFlashcardFace,
          borderRadius: BorderRadius.circular(24),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white24),
              color: showingBack
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              transitionBuilder: (child, animation) {
                final rotation = Tween<double>(
                  begin: math.pi,
                  end: 0,
                ).animate(animation);
                return AnimatedBuilder(
                  animation: rotation,
                  child: child,
                  builder: (context, animatedChild) {
                    final value = rotation.value;
                    return Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.001)
                        ..rotateY(value),
                      child: animatedChild,
                    );
                  },
                );
              },
              child: Column(
                key: ValueKey<bool>(showingBack),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    showingBack ? 'Back' : 'Front',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Colors.white70,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    showingBack ? back : front,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (showingBack) ...[
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _isSubmitting
                      ? null
                      : () => _markFlashcardRecall(false),
                  style: FilledButton.styleFrom(
                    backgroundColor: _flashcardRemembered == false
                        ? Colors.white.withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.1),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Need review'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _isSubmitting
                      ? null
                      : () => _markFlashcardRecall(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: _flashcardRemembered == true
                        ? AppTheme.successColor.withValues(alpha: 0.34)
                        : null,
                  ),
                  icon: const Icon(Icons.check_circle_rounded),
                  label: const Text('I remembered'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                !showingBack || _flashcardRemembered == null || _isSubmitting
                ? null
                : _submitFlashcardNext,
            icon: const Icon(Icons.arrow_forward_rounded),
            label: const Text('Next'),
          ),
        ),
      ],
    );
  }

  Widget _buildQuestionInteraction(QuestionModel question) {
    switch (_quizTypeFor(question)) {
      case QuizType.multipleChoice:
        return _buildSingleChoiceOptions(question);
      case QuizType.identification:
      case QuizType.fillInTheBlanks:
      case QuizType.evaluation:
        return _buildTypedAnswerPanel(question);
      case QuizType.trueFalse:
        return _buildTrueFalseOptions(question);
      case QuizType.multipleResponse:
        return _buildMultipleResponseOptions(question);
      case QuizType.matching:
        return _buildMatchingPanel(question);
      case QuizType.flashcard:
        return _buildFlashcardPanel(question);
    }
  }

  Widget _buildQuizNativeMilestoneCard(int milestone) {
    final theme = Theme.of(context);
    final ad = _quizNativeAd;
    final showAdWidget = _isQuizNativeMilestoneAdReady(milestone);

    return AppSectionCard(
      accentColor: theme.colorScheme.primary,
      backgroundColor: theme.colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.workspace_premium_rounded,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Milestone reached: $milestone correct answers',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Quick sponsor break. Tap Next immediately to continue your quiz.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 240),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.9),
              ),
            ),
            child: showAdWidget
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _debugQuizNativeAvailableMilestones.contains(milestone)
                        ? Center(
                            child: Text(
                              'Native ad preview (debug milestone $milestone)',
                              style: theme.textTheme.bodyMedium,
                              textAlign: TextAlign.center,
                            ),
                          )
                        : AdWidget(ad: ad!),
                  )
                : Center(
                    child: Text(
                      'No ad available right now.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _advanceAfterQuizNativeMilestoneCard,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Next'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionMoodBanner(QuestionModel question) {
    final total = _challengeQuestions.length;
    final currentNumber = _questionIndex + 1;
    final quizType = _quizTypeFor(question);

    String title;
    String subtitle;
    IconData icon;

    if (currentNumber == total) {
      title = 'Final stretch';
      subtitle = _isPracticeMode
          ? 'Finish strong and check your score.'
          : 'One more careful answer before the unlock check ends.';
      icon = Icons.flag_rounded;
    } else if (_correctCount == _questionIndex && _questionIndex > 0) {
      title = 'Great rhythm';
      subtitle =
          'You are on pace. Keep the same focus for this ${quizType.label.toLowerCase()} question.';
      icon = Icons.local_fire_department_rounded;
    } else if (_questionIndex == 0) {
      title = 'Warm-up round';
      subtitle = 'Start with one clean answer and build momentum.';
      icon = Icons.bolt_rounded;
    } else {
      title = 'Stay steady';
      subtitle = 'Use the source clues and keep moving one answer at a time.';
      icon = Icons.psychology_alt_rounded;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.white70,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuizStatusPanel({
    required String questionStatusLabel,
    required String correctStatusLabel,
    required String progressStatusLabel,
    String? currentPoolStatusLabel,
  }) {
    final statusItems =
        <({Key key, IconData icon, String text, bool emphasized})>[
          (
            key: const ValueKey<String>('quiz-unlock-status-question'),
            icon: Icons.help_outline_rounded,
            text: questionStatusLabel,
            emphasized: true,
          ),
          (
            key: const ValueKey<String>('quiz-unlock-status-correct'),
            icon: Icons.check_circle_rounded,
            text: correctStatusLabel,
            emphasized: false,
          ),
          (
            key: const ValueKey<String>('quiz-unlock-status-progress'),
            icon: Icons.timeline_rounded,
            text: progressStatusLabel,
            emphasized: false,
          ),
          if (currentPoolStatusLabel != null)
            (
              key: const ValueKey<String>('quiz-unlock-status-pool'),
              icon: Icons.layers_rounded,
              text: currentPoolStatusLabel,
              emphasized: false,
            ),
        ];

    return Container(
      key: const ValueKey<String>('quiz-unlock-status-panel'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactGrid = constraints.maxWidth < 560;
          final columns = compactGrid
              ? 2
              : (statusItems.length >= 4 ? 4 : statusItems.length);
          final spacing = 8.0;
          final tileWidth = math.max(
            128.0,
            (constraints.maxWidth - (spacing * (columns - 1))) / columns,
          );

          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final item in statusItems)
                SizedBox(
                  width: tileWidth,
                  child: _QuizStatusMetricTile(
                    metricKey: item.key,
                    icon: item.icon,
                    text: item.text,
                    emphasized: item.emphasized,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final emergencyStatus = _emergencyCooldown == null
        ? 'Emergency unlock is available (once per 24h).'
        : 'Emergency unlock cooldown active.';

    if (!_configReady || _initialUnlockFlowLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final pageHorizontalPadding = AppLayoutTokens.pageHorizontalPaddingForWidth(
      screenWidth,
    );
    final pageVerticalPadding = AppLayoutTokens.pageVerticalPaddingForWidth(
      screenWidth,
    );
    final showLockedEmptyGuidanceCard = _showLockedEmptyGuidanceCard;
    final isLockedExhaustedState = _isLockedExhaustedState;
    final availableLockedContinuationCounts = isLockedExhaustedState
        ? _availableLockedContinuationCounts
        : const <QuizType, int>{};
    final lockedOtherTypeContinuationCounts = isLockedExhaustedState
        ? _lockedOtherTypeContinuationCounts
        : const <QuizType, int>{};
    final showRequestNewLockedItemsAction = _showRequestNewLockedItemsAction;
    final showAddOtherLockedTypesAction = _showAddOtherLockedTypesAction;
    final showResetLockedProgressAction = _showResetLockedProgressAction;
    final showGetNewOpenQuizItemsAction = _showGetNewOpenQuizItemsAction;
    final emptyStateMessage = _emptyStateMessage;
    final lockedEmptyStateTitle = _lockedEmptyStateTitle;
    final lockedEmptyStateDescription = _lockedEmptyStateDescription;
    final lockedEmptyStateIcon = _lockedEmptyStateIcon;

    if (_questions.isEmpty || _challengeQuestions.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(_screenTitle)),
        body: SafeArea(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              AppPageFrame(
                padding: EdgeInsets.fromLTRB(
                  pageHorizontalPadding,
                  pageVerticalPadding,
                  pageHorizontalPadding,
                  pageVerticalPadding + 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isPracticeMode)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              Chip(
                                label: _AdaptiveChipLabel(
                                  text: 'Set: $_sourceScopeLabel',
                                ),
                              ),
                              Chip(
                                label: _AdaptiveChipLabel(
                                  text: 'Order: $_orderModeLabel',
                                ),
                              ),
                              Chip(
                                label: _AdaptiveChipLabel(
                                  text:
                                      'Difficulty: ${_selectedDifficulty.toUpperCase()}',
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (!_hasStrictAssignedQuiz)
                      _QuizConfigCard(
                        selectedSourceFile: _selectedSourceFile,
                        selectedQuizTypes: _selectedQuizTypes,
                        availableFiles: _effectiveAvailableFiles,
                        selectedUnlockMinutes: _unlockIntervalMinutes,
                        weakTopicFocus: _weakTopicFocus,
                        weakTopics: _weakTopics,
                        showWeakTopicFocusControls: _isPracticeMode,
                        showSourceFileSelector: _isPracticeMode,
                        unlockMinutesController: _unlockMinutesController,
                        sourceSelectionEnabled:
                            !_hasStrictAssignedQuiz &&
                            _requestedSourceFiles.length != 1,
                        quizTypeSelectionEnabled: !_hasStrictAssignedQuiz,
                        onSourceFileChanged: (value) async {
                          setState(() => _selectedSourceFile = value);
                          await _loadQuestions();
                        },
                        onQuizTypeToggle: (type) async {
                          setState(() {
                            if (_selectedQuizTypes.contains(type)) {
                              _selectedQuizTypes = {..._selectedQuizTypes}
                                ..remove(type);
                            } else {
                              _selectedQuizTypes = {
                                ..._selectedQuizTypes,
                                type,
                              };
                            }
                          });
                          await _loadQuestions();
                        },
                        onWeakTopicFocusChanged: (enabled) async {
                          setState(() => _weakTopicFocus = enabled);
                          await _loadQuestions();
                        },
                        onUnlockMinutesPresetTap: (value) async {
                          _applyUnlockInterval(value);
                          await LockFlowService.setUnlockIntervalMinutes(value);
                        },
                        onUnlockMinutesSubmitted: _onUnlockMinutesSubmitted,
                      )
                    else
                      const SizedBox(height: 4),
                    const SizedBox(height: 16),
                    if (showLockedEmptyGuidanceCard)
                      _LockedQuizExhaustedCard(
                        summary: _lockedQuizProgress.overallScore,
                        icon: lockedEmptyStateIcon,
                        title: lockedEmptyStateTitle,
                        description: lockedEmptyStateDescription,
                        availableTypes: availableLockedContinuationCounts,
                        otherAvailableTypes: lockedOtherTypeContinuationCounts,
                        answeredCount: _lockedQuizAnsweredAcrossPool,
                        totalCount: _lockedQuizTotalAcrossPool,
                        requestedNewItems:
                            _lockedQuizProgress.requestedNewQuizItems,
                        showRequestNewItems: showRequestNewLockedItemsAction,
                        showAddOtherQuizTypes: showAddOtherLockedTypesAction,
                        showResetProgress: showResetLockedProgressAction,
                        onRequestNewItems: _continueWithNewLockedQuizItems,
                        onAddOtherQuizTypes: _addOtherLockedQuizTypes,
                        onResetProgress: _resetLockedQuizProgress,
                        onFinish: _completeSuccessfulUnlock,
                      )
                    else ...[
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: SizedBox.shrink(),
                      ),
                      Center(
                        child: Text(
                          emptyStateMessage,
                          textAlign: TextAlign.center,
                        ),
                      ),
                      if (showGetNewOpenQuizItemsAction) ...[
                        const SizedBox(height: 12),
                        _buildGetNewOpenQuizItemsButton(),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final q = _challengeQuestions[_questionIndex];
    final showSharedPoolQuestionPosition =
        _hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        _lockedSharedScopeIncludesOtherApps &&
        _lockedAnsweredByOtherAppsCount > 0 &&
        _lockedQuizTotalAcrossPool > 0;
    final displayedQuestionNumber = showSharedPoolQuestionPosition
        ? (_lockedAnsweredAcrossPoolCountAtRoundStart + _questionIndex + 1)
              .clamp(1, _lockedQuizTotalAcrossPool)
              .toInt()
        : _questionIndex + 1;
    final displayedQuestionTotal = showSharedPoolQuestionPosition
        ? _lockedQuizTotalAcrossPool
        : _challengeQuestions.length;
    final questionStatusLabel =
        'Question $displayedQuestionNumber/$displayedQuestionTotal';
    final progressStatusLabel =
        _hasStrictAssignedQuiz &&
            !_isPracticeMode &&
            _lockedQuizTotalAcrossPool > 0
        ? 'Progress: $_lockedQuizAnsweredAcrossPool/$_lockedQuizTotalAcrossPool'
        : 'Progress: ${_answerStatesByQuestionKey.length.clamp(0, _challengeQuestions.length)}/${_challengeQuestions.length}';
    final currentPoolStatusLabel =
        _hasStrictAssignedQuiz &&
            !_isPracticeMode &&
            _lockedQuizConfiguredTotal > 0
        ? 'Current pool: $_lockedQuizCompletedCount/$_lockedQuizConfiguredTotal'
        : null;
    final progress = ((_questionIndex + 1) / _challengeQuestions.length).clamp(
      0.0,
      1.0,
    );

    return PopScope<bool>(
      canPop: _isPracticeMode || _isCompletingUnlock,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _isPracticeMode) {
          return;
        }
        unawaited(_handleQuizBackPressed());
      },
      child: Scaffold(
        body: Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                color: AppTheme.primaryPanelColorFor(context),
              ),
              child: SafeArea(
                child: ListView(
                  key: _quizScrollViewKey,
                  controller: _quizScrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: EdgeInsets.zero,
                  children: [
                    AppPageFrame(
                      padding: EdgeInsets.fromLTRB(
                        pageHorizontalPadding,
                        pageVerticalPadding,
                        pageHorizontalPadding,
                        pageVerticalPadding + 8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final compactHeader = constraints.maxWidth < 430;
                              final leadingButton = FilledButton.tonalIcon(
                                onPressed: _handleQuizBackPressed,
                                icon: const Icon(Icons.arrow_back_rounded),
                                label: const Text('Back'),
                                style: FilledButton.styleFrom(
                                  minimumSize: Size(
                                    compactHeader ? 88 : 94,
                                    compactHeader ? 40 : 44,
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: compactHeader ? 12 : 14,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                ),
                              );
                              final hasLinkedSourceText =
                                  _linkedReviewSourceFiles(q).isNotEmpty;
                              final reviewButton = compactHeader
                                  ? IconButton.filledTonal(
                                      onPressed: hasLinkedSourceText
                                          ? () => _openExtractedTextReview(q)
                                          : null,
                                      icon: const Icon(Icons.menu_book_rounded),
                                      tooltip: hasLinkedSourceText
                                          ? 'Review extracted text'
                                          : 'Extracted text unavailable',
                                    )
                                  : FilledButton.tonalIcon(
                                      onPressed: hasLinkedSourceText
                                          ? () => _openExtractedTextReview(q)
                                          : null,
                                      icon: const Icon(Icons.menu_book_rounded),
                                      label: const Text('Review Text'),
                                    );

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      leadingButton,
                                      Expanded(
                                        child: Text(
                                          _screenTitle,
                                          textAlign: compactHeader
                                              ? TextAlign.left
                                              : TextAlign.center,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 20,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      if (!compactHeader) reviewButton,
                                    ],
                                  ),
                                  if (compactHeader) ...[
                                    const SizedBox(height: 8),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: reviewButton,
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: TweenAnimationBuilder<double>(
                              tween: Tween<double>(begin: 0, end: progress),
                              duration: const Duration(milliseconds: 360),
                              curve: Curves.easeOutCubic,
                              builder: (context, animatedProgress, _) {
                                return LinearProgressIndicator(
                                  value: animatedProgress,
                                  minHeight: 8,
                                  backgroundColor: Colors.white24,
                                  valueColor: const AlwaysStoppedAnimation(
                                    Colors.white,
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 8),
                          _QuestionStepRail(
                            total: _challengeQuestions.length,
                            currentIndex: _questionIndex,
                            answeredCount: _answerStatesByQuestionKey.length,
                          ),
                          const SizedBox(height: 6),
                          _buildQuizStatusPanel(
                            questionStatusLabel: questionStatusLabel,
                            correctStatusLabel: 'Correct: $_correctCount',
                            progressStatusLabel: progressStatusLabel,
                            currentPoolStatusLabel: currentPoolStatusLabel,
                          ),
                          const SizedBox(height: 12),
                          _buildSessionMoodBanner(q),
                          const SizedBox(height: 16),
                          if (_strictQuestionOnlyMode)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        if (_isPracticeMode)
                                          Chip(
                                            label: _AdaptiveChipLabel(
                                              text: 'Order: $_orderModeLabel',
                                            ),
                                          ),
                                        Chip(
                                          label: _AdaptiveChipLabel(
                                            text: 'Source: $_sourceScopeLabel',
                                          ),
                                        ),
                                        if (!_isPracticeMode)
                                          Chip(
                                            label: _AdaptiveChipLabel(
                                              text:
                                                  'Unlock: ${_unlockIntervalMinutes}m',
                                            ),
                                          ),
                                        if (_lockedReviewWrongOnlyRound)
                                          Chip(
                                            label: _AdaptiveChipLabel(
                                              text:
                                                  'Review mode: Wrong answers only',
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (showGetNewOpenQuizItemsAction) ...[
                                  const SizedBox(height: 10),
                                  _buildGetNewOpenQuizItemsButton(),
                                ],
                              ],
                            )
                          else
                            _QuizConfigCard(
                              selectedSourceFile: _selectedSourceFile,
                              selectedQuizTypes: _selectedQuizTypes,
                              availableFiles: _effectiveAvailableFiles,
                              selectedUnlockMinutes: _unlockIntervalMinutes,
                              weakTopicFocus: _weakTopicFocus,
                              weakTopics: _weakTopics,
                              showWeakTopicFocusControls: _isPracticeMode,
                              showSourceFileSelector: _isPracticeMode,
                              unlockMinutesController: _unlockMinutesController,
                              sourceSelectionEnabled:
                                  !_hasStrictAssignedQuiz &&
                                  _requestedSourceFiles.length != 1,
                              quizTypeSelectionEnabled: !_hasStrictAssignedQuiz,
                              onSourceFileChanged: (value) async {
                                setState(() => _selectedSourceFile = value);
                                await _loadQuestions();
                              },
                              onQuizTypeToggle: (type) async {
                                setState(() {
                                  if (_selectedQuizTypes.contains(type)) {
                                    _selectedQuizTypes = {..._selectedQuizTypes}
                                      ..remove(type);
                                  } else {
                                    _selectedQuizTypes = {
                                      ..._selectedQuizTypes,
                                      type,
                                    };
                                  }
                                });
                                await _loadQuestions();
                              },
                              onWeakTopicFocusChanged: (enabled) async {
                                setState(() => _weakTopicFocus = enabled);
                                await _loadQuestions();
                              },
                              onUnlockMinutesPresetTap: (value) async {
                                _applyUnlockInterval(value);
                                await LockFlowService.setUnlockIntervalMinutes(
                                  value,
                                );
                              },
                              onUnlockMinutesSubmitted:
                                  _onUnlockMinutesSubmitted,
                            ),
                          const SizedBox(height: 12),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 320),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            child: FadeTransition(
                              key: ValueKey<String>(
                                _isQuizNativeCardVisible
                                    ? 'quiz-native-card-${_quizNativeVisibleMilestone ?? 0}-$_questionIndex'
                                    : 'quiz-question-card-$_questionIndex',
                              ),
                              opacity: _fadeIn,
                              child: _isQuizNativeCardVisible
                                  ? _buildQuizNativeMilestoneCard(
                                      _quizNativeVisibleMilestone!,
                                    )
                                  : _QuestionCard(
                                      questionText: q.question,
                                      difficulty: q.difficulty,
                                      sourceFile: q.sourceFile,
                                      quizType: inferQuizType(q),
                                      showDifficultyChip: _isPracticeMode,
                                    ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (!_isQuizNativeCardVisible) ...[
                            _buildQuestionInteraction(q),
                            _buildIncorrectAnswerReviewPanel(q),
                            if (_isSubmitting)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Center(
                                  child: SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                          const SizedBox(height: 8),
                          Text(
                            _isQuizNativeCardVisible
                                ? 'Milestone ad shown. Tap Next to continue immediately.'
                                : _currentQuestionAwaitingNext
                                ? 'Review the correct answer, then tap Next to continue.'
                                : _isPracticeMode
                                ? 'Finish all questions to view your score summary.'
                                : (_strictQuestionOnlyMode
                                      ? 'Strict lock active: answer the current question to continue.'
                                      : emergencyStatus),
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _shouldAttemptTargetLaunch {
    final normalized = widget.packageName.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    return !normalized.startsWith('manual.');
  }

  Future<bool> _launchUnlockedTargetAppIfNeeded() async {
    if (!_shouldAttemptTargetLaunch) {
      return false;
    }
    var launched = false;
    try {
      launched = await NativeChannelService.launchAppByPackage(
        widget.packageName,
      );
    } catch (_) {
      launched = false;
    }

    try {
      final movedToBack = await NativeChannelService.moveTaskToBack();
      return launched || movedToBack;
    } catch (_) {
      return launched;
    }
  }

  Future<void> _recordQuizSessionIfNeeded() async {
    if (_quizSessionRecorded) {
      return;
    }
    _quizSessionRecorded = true;
    final endedAt = DateTime.now();
    try {
      await _db.recordQuizSessionDuration(
        startedAt: _sessionStartedAt,
        endedAt: endedAt,
      );
      await AchievementService.instance.recordQuizSession(
        startedAt: _sessionStartedAt,
        endedAt: endedAt,
      );
      if (mounted && (!_hasStrictAssignedQuiz || _isPracticeMode)) {
        unawaited(
          AchievementUnlockFeedbackService.checkAndNotify(
            context,
            trigger: 'quiz_session_completed',
          ),
        );
      }
    } catch (_) {
      // Keep unlock flow stable if stats persistence is temporarily unavailable.
    }
  }
}

enum _LockedQuizEmptyStateKind {
  noAssignedQuizSet,
  assignedTypesUnavailable,
  currentTypesExhaustedWithOtherTypes,
  currentTypesExhausted,
  generic,
}

enum _LockedQuizResultAction { primary, close, retryWrongAnswers }

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.questionText,
    required this.difficulty,
    required this.sourceFile,
    required this.quizType,
    this.showDifficultyChip = true,
  });

  final String questionText;
  final String difficulty;
  final String? sourceFile;
  final QuizType quizType;
  final bool showDifficultyChip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sourceLabel = sourceFile ?? 'Manual note';
    return AppSectionCard(
      accentColor: theme.colorScheme.primary,
      backgroundColor: theme.colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: AppLayoutTokens.iconTileSize,
                height: AppLayoutTokens.iconTileSize,
                decoration: BoxDecoration(
                  color: Color.alphaBlend(
                    theme.colorScheme.primary.withValues(alpha: 0.08),
                    theme.colorScheme.surfaceContainerLow,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  _quizTypeIconForCard(quizType),
                  color: theme.colorScheme.primary,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Study Check',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    _QuizTypeAnimatedHeader(quizType: quizType),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                theme.colorScheme.primary.withValues(alpha: 0.03),
                theme.colorScheme.surface,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.78),
              ),
            ),
            child: Text(
              questionText,
              style: theme.textTheme.titleMedium?.copyWith(height: 1.35),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (showDifficultyChip)
                _QuestionMetaChip(
                  icon: Icons.bolt_rounded,
                  label: 'Difficulty: ${difficulty.toUpperCase()}',
                ),
              _QuestionMetaChip(
                icon: Icons.description_outlined,
                label: 'Source: $sourceLabel',
              ),
            ],
          ),
        ],
      ),
    );
  }

  IconData _quizTypeIconForCard(QuizType type) {
    switch (type) {
      case QuizType.trueFalse:
        return Icons.rule_rounded;
      case QuizType.identification:
        return Icons.badge_rounded;
      case QuizType.multipleChoice:
        return Icons.list_alt_rounded;
      case QuizType.fillInTheBlanks:
        return Icons.edit_note_rounded;
      case QuizType.matching:
        return Icons.hub_rounded;
      case QuizType.flashcard:
        return Icons.style_rounded;
      case QuizType.evaluation:
        return Icons.rate_review_rounded;
      case QuizType.multipleResponse:
        return Icons.checklist_rtl_rounded;
    }
  }
}

class _QuestionMetaChip extends StatelessWidget {
  const _QuestionMetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.8),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: theme.colorScheme.primary),
          const SizedBox(width: 7),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.62,
            ),
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuizStatusMetricTile extends StatelessWidget {
  const _QuizStatusMetricTile({
    required this.metricKey,
    required this.icon,
    required this.text,
    required this.emphasized,
  });

  final Key metricKey;
  final IconData icon;
  final String text;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final emphasisColor = emphasized
        ? AppTheme.highlightColor.withValues(alpha: 0.18)
        : Colors.white.withValues(alpha: 0.1);
    return Container(
      key: metricKey,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: emphasisColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: emphasized
              ? AppTheme.highlightColor.withValues(alpha: 0.45)
              : Colors.white24,
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: emphasized ? AppTheme.highlightColor : Colors.white,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Colors.white,
                fontWeight: emphasized ? FontWeight.w700 : FontWeight.w600,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdaptiveChipLabel extends StatelessWidget {
  const _AdaptiveChipLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.58,
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        softWrap: true,
      ),
    );
  }
}

class _MatchingDraggableOption extends StatelessWidget {
  const _MatchingDraggableOption({
    super.key,
    required this.data,
    required this.label,
    required this.enabled,
    this.assignedLabel,
    this.onDragStarted,
    this.onDragPositionChanged,
    this.onDragEnded,
  });

  final int data;
  final String label;
  final bool enabled;
  final String? assignedLabel;
  final VoidCallback? onDragStarted;
  final ValueChanged<Offset>? onDragPositionChanged;
  final VoidCallback? onDragEnded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chip = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: enabled
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: enabled ? Colors.white24 : Colors.white12),
        boxShadow: enabled
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 6),
                ),
              ]
            : const [],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                enabled ? Icons.drag_indicator_rounded : Icons.link_rounded,
                size: 18,
                color: enabled ? Colors.white : Colors.white70,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (assignedLabel != null) ...[
            const SizedBox(height: 8),
            Text(
              'Matched to $assignedLabel',
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
          ],
        ],
      ),
    );

    if (!enabled) {
      return chip;
    }

    return LongPressDraggable<int>(
      data: data,
      dragAnchorStrategy: (draggable, context, position) {
        onDragPositionChanged?.call(position);
        return childDragAnchorStrategy(draggable, context, position);
      },
      onDragStarted: onDragStarted,
      onDragUpdate: (details) =>
          onDragPositionChanged?.call(details.globalPosition),
      onDragEnd: (_) => onDragEnded?.call(),
      onDragCompleted: onDragEnded,
      onDraggableCanceled: (_, __) => onDragEnded?.call(),
      feedback: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: chip,
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.28, child: chip),
      child: chip,
    );
  }
}

class _MatchingStatusPill extends StatelessWidget {
  const _MatchingStatusPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtractedTextReviewSheet extends StatefulWidget {
  const _ExtractedTextReviewSheet({
    required this.sourceFiles,
    required this.questionText,
    required this.correctAnswerText,
    this.sourceTraceRaw,
    this.expectedKeywords = const <String>[],
    this.initialSourceFileName,
  });

  final List<StudyFileModel> sourceFiles;
  final String? initialSourceFileName;
  final String questionText;
  final String correctAnswerText;
  final String? sourceTraceRaw;
  final List<String> expectedKeywords;

  @override
  State<_ExtractedTextReviewSheet> createState() =>
      _ExtractedTextReviewSheetState();
}

class _ExtractedTextReviewSheetState extends State<_ExtractedTextReviewSheet> {
  late String _selectedSourceFileName;

  @override
  void initState() {
    super.initState();
    final initial = StudyFileIntegrityService.sanitizeSelectedFileName(
      widget.initialSourceFileName,
      availableFiles: widget.sourceFiles,
    );
    _selectedSourceFileName = initial ?? widget.sourceFiles.first.fileName;
  }

  @override
  Widget build(BuildContext context) {
    final selectedFile = widget.sourceFiles.firstWhere(
      (file) =>
          StudyFileIntegrityService.normalizedFileName(file.fileName) ==
          StudyFileIntegrityService.normalizedFileName(_selectedSourceFileName),
      orElse: () => widget.sourceFiles.first,
    );
    final focusTokens = QuizSourceReviewService.buildFocusTokens(
      questionText: widget.questionText,
      correctAnswer: widget.correctAnswerText,
      sourceRaw: widget.sourceTraceRaw,
      expectedKeywords: widget.expectedKeywords,
    );
    final highlightedBlocks = QuizSourceReviewService.extractRelevantBlocks(
      text: selectedFile.extractedText,
      focusTokens: focusTokens,
      sourceRaw: widget.sourceTraceRaw,
      maxBlocks: 2,
    );

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Review Extracted Text',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'See the source tied to this question.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Close',
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                if (widget.sourceFiles.length > 1) ...[
                  Text(
                    'Linked source files',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.sourceFiles
                        .map((file) {
                          final selected =
                              StudyFileIntegrityService.normalizedFileName(
                                file.fileName,
                              ) ==
                              StudyFileIntegrityService.normalizedFileName(
                                _selectedSourceFileName,
                              );
                          return ChoiceChip(
                            selected: selected,
                            onSelected: (_) {
                              setState(
                                () => _selectedSourceFileName = file.fileName,
                              );
                            },
                            label: Text(file.fileName),
                          );
                        })
                        .toList(growable: false),
                  ),
                  const SizedBox(height: 16),
                ],
                _InfoHighlightCard(
                  icon: Icons.description_rounded,
                  title: 'Current source',
                  body: selectedFile.fileName,
                ),
                const SizedBox(height: 12),
                _InfoHighlightCard(
                  icon: Icons.lightbulb_rounded,
                  title: 'Current answer focus',
                  body: widget.correctAnswerText,
                  subtitle: widget.questionText,
                ),
                const SizedBox(height: 18),
                Text(
                  'Helpful source',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                if (highlightedBlocks.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No focused source excerpt was found for this question yet.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                else
                  ...highlightedBlocks.map(
                    (block) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _SourceTextBlockCard(
                        block: block,
                        focusTokens: focusTokens,
                        emphasizeHeading:
                            QuizSourceReviewService.isHeadingLikeBlock(block),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoHighlightCard extends StatelessWidget {
  const _InfoHighlightCard({
    required this.icon,
    required this.title,
    required this.body,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceTextBlockCard extends StatelessWidget {
  const _SourceTextBlockCard({
    required this.block,
    required this.focusTokens,
    this.emphasizeHeading = false,
  });

  final String block;
  final Set<String> focusTokens;
  final bool emphasizeHeading;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final baseStyle = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(height: 1.45);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: SelectableText.rich(
          _buildHighlightedSpan(
            block,
            baseStyle: emphasizeHeading
                ? Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  )
                : baseStyle,
            highlightStyle: (baseStyle ?? const TextStyle()).copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
              backgroundColor: colorScheme.primary.withValues(alpha: 0.12),
            ),
          ),
        ),
      ),
    );
  }

  TextSpan _buildHighlightedSpan(
    String text, {
    TextStyle? baseStyle,
    required TextStyle highlightStyle,
  }) {
    final parts = RegExp(r'[A-Za-z0-9]+|[^A-Za-z0-9]+')
        .allMatches(text)
        .map((match) => match.group(0) ?? '')
        .toList(growable: false);
    return TextSpan(
      children: [
        for (final part in parts)
          TextSpan(
            text: part,
            style: _shouldHighlight(part) ? highlightStyle : baseStyle,
          ),
      ],
    );
  }

  bool _shouldHighlight(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.length >= 3 && focusTokens.contains(normalized);
  }
}

class _QuizTypeAnimatedHeader extends StatelessWidget {
  const _QuizTypeAnimatedHeader({required this.quizType});

  final QuizType quizType;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700);

    return TweenAnimationBuilder<double>(
      key: ValueKey<String>(quizType.id),
      tween: Tween<double>(begin: 0.92, end: 1),
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutBack,
      builder: (context, value, child) {
        return Transform.scale(
          scale: value,
          child: Opacity(opacity: value.clamp(0.0, 1.0), child: child),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _QuizTypeGlyph(quizType: quizType),
            const SizedBox(width: 8),
            Text(quizType.label, style: labelStyle),
          ],
        ),
      ),
    );
  }
}

class _QuizTypeGlyph extends StatelessWidget {
  const _QuizTypeGlyph({required this.quizType});

  final QuizType quizType;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    switch (quizType) {
      case QuizType.identification:
        return Icon(Icons.search_rounded, color: cs.primary, size: 20);
      case QuizType.trueFalse:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppTheme.successColor.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            'TF',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppTheme.shade(AppTheme.successColor, 0.42),
              fontWeight: FontWeight.w800,
            ),
          ),
        );
      case QuizType.flashcard:
        return Icon(Icons.style_rounded, color: cs.primary, size: 20);
      case QuizType.multipleChoice:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            return Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: i == 0 ? cs.primary : cs.primary.withValues(alpha: 0.32),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      case QuizType.fillInTheBlanks:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (_) {
            return Container(
              width: 12,
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        );
      case QuizType.matching:
        return SizedBox(
          width: 28,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(width: 16, height: 2, color: cs.primary),
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: cs.secondary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        );
      case QuizType.multipleResponse:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.check_rounded, size: 16),
            SizedBox(width: 2),
            Icon(Icons.check_rounded, size: 16),
          ],
        );
      case QuizType.evaluation:
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(width: 4, height: 7, color: cs.primary),
            const SizedBox(width: 3),
            Container(width: 4, height: 11, color: cs.secondary),
            const SizedBox(width: 3),
            Container(width: 4, height: 9, color: cs.tertiary),
          ],
        );
    }
  }
}

class _QuestionStepRail extends StatelessWidget {
  const _QuestionStepRail({
    required this.total,
    required this.currentIndex,
    required this.answeredCount,
  });

  final int total;
  final int currentIndex;
  final int answeredCount;

  @override
  Widget build(BuildContext context) {
    final visible = total > 18 ? 18 : total;
    if (visible <= 0) {
      return const SizedBox.shrink();
    }

    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(visible, (i) {
              final logicalIndex = ((i / visible) * total).floor();
              final isCurrent = logicalIndex == currentIndex;
              final isDone = logicalIndex < answeredCount;

              return AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                width: isCurrent ? 20 : 12,
                height: 8,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: isCurrent
                      ? AppTheme.highlightColor
                      : (isDone ? Colors.white : Colors.white30),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }
}

class _QuizConfigCard extends StatelessWidget {
  const _QuizConfigCard({
    required this.selectedSourceFile,
    required this.selectedQuizTypes,
    required this.availableFiles,
    required this.selectedUnlockMinutes,
    required this.weakTopicFocus,
    required this.weakTopics,
    this.showWeakTopicFocusControls = true,
    this.showSourceFileSelector = true,
    required this.unlockMinutesController,
    this.sourceSelectionEnabled = true,
    this.quizTypeSelectionEnabled = true,
    required this.onSourceFileChanged,
    required this.onQuizTypeToggle,
    required this.onWeakTopicFocusChanged,
    required this.onUnlockMinutesPresetTap,
    required this.onUnlockMinutesSubmitted,
  });

  final String? selectedSourceFile;
  final Set<QuizType> selectedQuizTypes;
  final List<StudyFileModel> availableFiles;
  final int selectedUnlockMinutes;
  final bool weakTopicFocus;
  final List<WeakTopicPerformance> weakTopics;
  final bool showWeakTopicFocusControls;
  final bool showSourceFileSelector;
  final TextEditingController unlockMinutesController;
  final bool sourceSelectionEnabled;
  final bool quizTypeSelectionEnabled;
  final Future<void> Function(String? value) onSourceFileChanged;
  final Future<void> Function(QuizType type) onQuizTypeToggle;
  final Future<void> Function(bool value) onWeakTopicFocusChanged;
  final Future<void> Function(int value) onUnlockMinutesPresetTap;
  final Future<void> Function(String value) onUnlockMinutesSubmitted;

  @override
  Widget build(BuildContext context) {
    final sourceItems = StudyFileIntegrityService.deduplicateFiles(
      availableFiles,
    );
    final safeSelectedSourceFile =
        StudyFileIntegrityService.sanitizeSelectedFileName(
          selectedSourceFile,
          availableFiles: sourceItems,
        );
    final sourceDropdownKey = ValueKey<String>(
      'source-file-${safeSelectedSourceFile ?? 'all'}-${sourceItems.map((file) => StudyFileIntegrityService.normalizedFileName(file.fileName)).join('|')}',
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Quiz types (single or mixed)',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: studyQuizTypes().map((type) {
                return FilterChip(
                  label: Text(type.label),
                  selected: selectedQuizTypes.contains(type),
                  onSelected: quizTypeSelectionEnabled
                      ? (_) {
                          onQuizTypeToggle(type);
                        }
                      : null,
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (showWeakTopicFocusControls)
                  FilterChip(
                    label: const Text('Weak-topic focus'),
                    selected: weakTopicFocus,
                    onSelected: (value) => onWeakTopicFocusChanged(value),
                  ),
              ],
            ),
            if (showWeakTopicFocusControls && weakTopics.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Weak topics: ${weakTopics.map((e) => e.topic).join(', ')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (showSourceFileSelector) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String?>(
                key: sourceDropdownKey,
                initialValue: safeSelectedSourceFile,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Source file',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All sources'),
                  ),
                  ...sourceItems.map(
                    (f) => DropdownMenuItem<String?>(
                      value: f.fileName,
                      child: Text(
                        '${f.fileName} (${f.fileType})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: sourceSelectionEnabled
                    ? (value) {
                        onSourceFileChanged(value);
                      }
                    : null,
              ),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 12),
            Text(
              'Re-lock interval (minutes)',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [10, 15, 20, 30, 45, 60].map((value) {
                return ChoiceChip(
                  label: Text('${value}m'),
                  selected: selectedUnlockMinutes == value,
                  onSelected: (_) {
                    onUnlockMinutesPresetTap(value);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: unlockMinutesController,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Custom interval (1-240)',
                hintText: 'Example: 25',
                border: OutlineInputBorder(),
              ),
              onFieldSubmitted: onUnlockMinutesSubmitted,
              onEditingComplete: () {
                onUnlockMinutesSubmitted(unlockMinutesController.text);
                FocusScope.of(context).unfocus();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PracticeQuizResultSheet extends StatelessWidget {
  const _PracticeQuizResultSheet({
    required this.quizSetTitle,
    required this.orderLabel,
    required this.roundCorrectAnswers,
    required this.roundWrongAnswers,
    required this.roundAnswered,
    required this.overallSummary,
    required this.canRetryWrong,
    required this.canContinueRemaining,
  });

  final String quizSetTitle;
  final String orderLabel;
  final int roundCorrectAnswers;
  final int roundWrongAnswers;
  final int roundAnswered;
  final PracticeQuizProgressSummary overallSummary;
  final bool canRetryWrong;
  final bool canContinueRemaining;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scorePercent = overallSummary.overallScorePercent.round();
    final isFinal = !canContinueRemaining;
    final encouragement = isFinal
        ? (canRetryWrong
              ? 'You answered the full set. Retry the missed items or finish.'
              : 'You answered the full set. Your final score is ready.')
        : 'This round is done. Continue with the remaining questions or review the misses.';
    final accent = scorePercent >= 90
        ? AppTheme.successColor
        : (scorePercent >= 70
              ? AppTheme.highlightColor
              : theme.colorScheme.primary);

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactMetrics = constraints.maxWidth < 420;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.center,
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      scorePercent >= 90
                          ? Icons.emoji_events_rounded
                          : Icons.insights_rounded,
                      size: 30,
                      color: accent,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  isFinal ? 'Final score' : 'Round summary',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  quizSetTitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  encouragement,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withValues(
                      alpha: 0.72,
                    ),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Column(
                    children: [
                      Text(
                        '$scorePercent%',
                        style: theme.textTheme.displaySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text('Final score', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Chip(label: Text('Order: $orderLabel')),
                          Chip(
                            label: Text(
                              'Total items: ${overallSummary.totalItems}',
                            ),
                          ),
                          Chip(label: Text('Round answered: $roundAnswered')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: (scorePercent / 100).clamp(0.0, 1.0),
                          minHeight: 8,
                          backgroundColor:
                              theme.colorScheme.surfaceContainerHigh,
                          valueColor: AlwaysStoppedAnimation<Color>(accent),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (compactMetrics)
                  Column(
                    children: [
                      _ResultMetricCard(
                        label: 'Round correct',
                        value: roundCorrectAnswers.toString(),
                        icon: Icons.check_circle_rounded,
                        color: AppTheme.successColor,
                      ),
                      const SizedBox(height: 12),
                      _ResultMetricCard(
                        label: 'Round wrong',
                        value: roundWrongAnswers.toString(),
                        icon: Icons.cancel_rounded,
                        color: AppTheme.errorColor,
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _ResultMetricCard(
                          label: 'Round correct',
                          value: roundCorrectAnswers.toString(),
                          icon: Icons.check_circle_rounded,
                          color: AppTheme.successColor,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ResultMetricCard(
                          label: 'Round wrong',
                          value: roundWrongAnswers.toString(),
                          icon: Icons.cancel_rounded,
                          color: AppTheme.errorColor,
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 12),
                if (compactMetrics)
                  Column(
                    children: [
                      _ResultMetricCard(
                        label: 'Answered so far',
                        value: overallSummary.answeredItems.toString(),
                        icon: Icons.fact_check_rounded,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(height: 12),
                      _ResultMetricCard(
                        label: 'Wrong attempts',
                        value: overallSummary.wrongAttempts.toString(),
                        icon: Icons.history_toggle_off_rounded,
                        color: AppTheme.errorColor,
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _ResultMetricCard(
                          label: 'Answered so far',
                          value: overallSummary.answeredItems.toString(),
                          icon: Icons.fact_check_rounded,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ResultMetricCard(
                          label: 'Wrong attempts',
                          value: overallSummary.wrongAttempts.toString(),
                          icon: Icons.history_toggle_off_rounded,
                          color: AppTheme.errorColor,
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Overall progress',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Chip(
                            label: Text(
                              'Correct answers: ${overallSummary.completedItems}',
                            ),
                          ),
                          Chip(
                            label: Text(
                              'Wrong answers: ${overallSummary.wrongAttempts}',
                            ),
                          ),
                          Chip(
                            label: Text(
                              'First-try correct: ${overallSummary.firstTryCorrect}',
                            ),
                          ),
                          if (overallSummary.remainingUnansweredItems > 0)
                            Chip(
                              label: Text(
                                'Remaining: ${overallSummary.remainingUnansweredItems}',
                              ),
                            ),
                          if (overallSummary.pendingWrongItems > 0)
                            Chip(
                              label: Text(
                                'Wrong to retry: ${overallSummary.pendingWrongItems}',
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                if (canRetryWrong) ...[
                  FilledButton.icon(
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(PracticeQuizRoundAction.retryWrongOnly),
                    icon: const Icon(Icons.replay_rounded),
                    label: const Text('Answer Remaining Wrong Questions'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(
                        AppLayoutTokens.buttonHeight,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (canContinueRemaining) ...[
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(PracticeQuizRoundAction.continueWithRemaining),
                    icon: const Icon(Icons.arrow_forward_rounded),
                    label: const Text('Continue'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(
                        AppLayoutTokens.buttonHeight,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.of(context).pop(PracticeQuizRoundAction.finish),
                  icon: const Icon(Icons.done_rounded),
                  label: const Text('Finish'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      AppLayoutTokens.buttonHeight,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LockedQuizResultSheet extends StatelessWidget {
  const _LockedQuizResultSheet({
    required this.packageName,
    required this.totalQuestions,
    required this.requiredCorrectAnswers,
    required this.roundSummary,
    required this.overallSummary,
    required this.passed,
    required this.exhausted,
    this.titleOverride,
    this.messageOverride,
    this.scoreLabelOverride,
    this.showRetryWrongAnswersAction = false,
  });

  final String packageName;
  final int totalQuestions;
  final int requiredCorrectAnswers;
  final LockedAppQuizScoreSummary roundSummary;
  final LockedAppQuizScoreSummary overallSummary;
  final bool passed;
  final bool exhausted;
  final String? titleOverride;
  final String? messageOverride;
  final String? scoreLabelOverride;
  final bool showRetryWrongAnswersAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = passed ? AppTheme.successColor : theme.colorScheme.primary;
    final title = titleOverride ?? (passed ? 'Unlock ready' : 'Round complete');
    final message =
        messageOverride ??
        (passed
            ? 'You reached the unlock target. Open the app when you are ready.'
            : exhausted
            ? 'You finished the current question pool. Review your score, then choose what to do next.'
            : 'Check your score, then continue with the remaining questions.');
    final canRetryWrongAnswers =
        showRetryWrongAnswersAction && roundSummary.wrong > 0;
    final roundScorePercent = roundSummary.attempted <= 0
        ? 0
        : roundSummary.accuracyPercent.round();

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactMetrics = constraints.maxWidth < 420;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.center,
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      passed ? Icons.lock_open_rounded : Icons.flag_rounded,
                      size: 30,
                      color: accent,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withValues(
                      alpha: 0.72,
                    ),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Column(
                    children: [
                      Text(
                        '$roundScorePercent%',
                        style: theme.textTheme.displaySmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        scoreLabelOverride ?? 'Round score',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Chip(
                            label: Text('This round: $totalQuestions items'),
                          ),
                          Chip(
                            label: Text(
                              'Unlock target: $requiredCorrectAnswers correct',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: (roundScorePercent / 100).clamp(0.0, 1.0),
                          minHeight: 8,
                          backgroundColor:
                              theme.colorScheme.surfaceContainerHigh,
                          valueColor: AlwaysStoppedAnimation<Color>(accent),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (compactMetrics)
                  Column(
                    children: [
                      _ResultMetricCard(
                        label: 'Correct answers',
                        value: roundSummary.correct.toString(),
                        icon: Icons.check_circle_rounded,
                        color: AppTheme.successColor,
                      ),
                      const SizedBox(height: 12),
                      _ResultMetricCard(
                        label: 'Wrong answers',
                        value: roundSummary.wrong.toString(),
                        icon: Icons.cancel_rounded,
                        color: AppTheme.errorColor,
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _ResultMetricCard(
                          label: 'Correct answers',
                          value: roundSummary.correct.toString(),
                          icon: Icons.check_circle_rounded,
                          color: AppTheme.successColor,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ResultMetricCard(
                          label: 'Wrong answers',
                          value: roundSummary.wrong.toString(),
                          icon: Icons.cancel_rounded,
                          color: AppTheme.errorColor,
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                _LockedQuizScoreBreakdownCard(
                  title: 'Score by quiz type',
                  summary: roundSummary,
                ),
                const SizedBox(height: 12),
                _LockedQuizScoreBreakdownCard(
                  title: 'Overall progress',
                  summary: overallSummary,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(_LockedQuizResultAction.primary),
                  icon: Icon(
                    passed
                        ? Icons.open_in_new_rounded
                        : exhausted
                        ? Icons.more_horiz_rounded
                        : Icons.arrow_forward_rounded,
                  ),
                  label: Text(
                    passed
                        ? 'Open App'
                        : exhausted
                        ? 'View Next Steps'
                        : 'Next Round',
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      AppLayoutTokens.buttonHeight,
                    ),
                  ),
                ),
                if (canRetryWrongAnswers) ...[
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(_LockedQuizResultAction.retryWrongAnswers),
                    icon: const Icon(Icons.replay_rounded),
                    label: const Text('Retry Wrong Answers'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(
                        AppLayoutTokens.buttonHeight,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.of(context).pop(_LockedQuizResultAction.close),
                  icon: const Icon(Icons.done_rounded),
                  label: const Text('Close'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      AppLayoutTokens.buttonHeight,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LockedQuizExhaustedCard extends StatelessWidget {
  const _LockedQuizExhaustedCard({
    required this.summary,
    required this.icon,
    required this.title,
    required this.description,
    required this.availableTypes,
    required this.otherAvailableTypes,
    required this.answeredCount,
    required this.totalCount,
    required this.requestedNewItems,
    required this.showRequestNewItems,
    required this.showAddOtherQuizTypes,
    required this.showResetProgress,
    required this.onFinish,
    this.onRequestNewItems,
    this.onAddOtherQuizTypes,
    this.onResetProgress,
  });

  final LockedAppQuizScoreSummary summary;
  final IconData icon;
  final String title;
  final String description;
  final Map<QuizType, int> availableTypes;
  final Map<QuizType, int> otherAvailableTypes;
  final int answeredCount;
  final int totalCount;
  final bool requestedNewItems;
  final bool showRequestNewItems;
  final bool showAddOtherQuizTypes;
  final bool showResetProgress;
  final Future<void> Function()? onRequestNewItems;
  final Future<void> Function()? onAddOtherQuizTypes;
  final Future<void> Function()? onResetProgress;
  final Future<void> Function() onFinish;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accuracyPercent = summary.attempted <= 0
        ? 0
        : summary.accuracyPercent.round();
    final shouldShowActionDivider =
        showRequestNewItems || showAddOtherQuizTypes || showResetProgress;
    final finishLabel = shouldShowActionDivider ? 'No, Finish' : 'Finish';
    final orderedAvailableTypes = availableTypes.entries.toList(growable: false)
      ..sort((left, right) => left.key.label.compareTo(right.key.label));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, color: theme.colorScheme.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (totalCount > 0)
                  Chip(label: Text('Answered: $answeredCount/$totalCount')),
                Chip(label: Text('Total score: $accuracyPercent%')),
                Chip(label: Text('Correct: ${summary.correct}')),
                Chip(label: Text('Wrong: ${summary.wrong}')),
                if (requestedNewItems)
                  const Chip(label: Text('New items requested')),
              ],
            ),
            const SizedBox(height: 14),
            _LockedQuizScoreBreakdownCard(
              title: 'Score by quiz type',
              summary: summary,
            ),
            if (availableTypes.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Remaining quiz items by type',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: orderedAvailableTypes
                          .map(
                            (entry) => Chip(
                              label: Text(
                                '${entry.key.label} (${entry.value})${otherAvailableTypes.containsKey(entry.key) ? ' • Other type' : ''}',
                              ),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                ),
              ),
            ],
            if (shouldShowActionDivider) const SizedBox(height: 16),
            if (showRequestNewItems) ...[
              FilledButton.icon(
                onPressed: onRequestNewItems,
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('Get New Quiz Items'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(
                    AppLayoutTokens.buttonHeight,
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (showAddOtherQuizTypes) ...[
              FilledButton.tonalIcon(
                onPressed: onAddOtherQuizTypes,
                icon: const Icon(Icons.playlist_add_check_rounded),
                label: const Text('Add Other Quiz Types'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(
                    AppLayoutTokens.buttonHeight,
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (showResetProgress) ...[
              OutlinedButton.icon(
                onPressed: onResetProgress,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Reset Progress'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(
                    AppLayoutTokens.buttonHeight,
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            OutlinedButton.icon(
              onPressed: onFinish,
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(finishLabel),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(
                  AppLayoutTokens.buttonHeight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LockedQuizScoreBreakdownCard extends StatelessWidget {
  const _LockedQuizScoreBreakdownCard({
    required this.title,
    required this.summary,
  });

  final String title;
  final LockedAppQuizScoreSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scoredTypes = studyQuizTypes()
        .where((type) => summary.scoreForType(type).attempted > 0)
        .toList(growable: false);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (scoredTypes.isEmpty)
            Text(
              'No quiz answers recorded yet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else
            ...scoredTypes.map(
              (type) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _LockedQuizTypeScoreRow(
                  label: type.label,
                  summary: summary.scoreForType(type),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LockedQuizTypeScoreRow extends StatelessWidget {
  const _LockedQuizTypeScoreRow({required this.label, required this.summary});

  final String label;
  final LockedAppQuizTypeScoreSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Text(
          '${summary.correct}/${summary.attempted}',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 64,
          child: Text(
            '${summary.accuracyPercent.round()}%',
            textAlign: TextAlign.right,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _ResultMetricCard extends StatelessWidget {
  const _ResultMetricCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(height: 10),
          Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
