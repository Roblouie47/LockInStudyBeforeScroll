import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ad_consent_service.dart';
import 'admob_runtime_diagnostics_service.dart';
import 'billing_service.dart';
import 'ad_timing_policy.dart';
import 'issue_report_service.dart';
import 'monetization_runtime_config_service.dart';
import 'operational_event_service.dart';

enum QuizAdAction { createQuiz, generateQuiz }

extension QuizAdActionX on QuizAdAction {
  int get _displayWatchSeconds =>
      QuizActionAdService._displayWatchDurationForAction(this).inSeconds;

  String get label {
    switch (this) {
      case QuizAdAction.createQuiz:
        return 'Create Quiz';
      case QuizAdAction.generateQuiz:
        return 'Generate Quiz';
    }
  }

  String get statusMessage {
    switch (this) {
      case QuizAdAction.createQuiz:
        return 'Loading the ${_displayWatchSeconds}-second ad before the create-quiz flow starts...';
      case QuizAdAction.generateQuiz:
        return 'Loading the ${_displayWatchSeconds}-second ad before quiz generation starts...';
    }
  }

  String get helperMessage {
    switch (this) {
      case QuizAdAction.createQuiz:
        return 'Watch a ${_displayWatchSeconds}-second rewarded ad to start Create Quiz.';
      case QuizAdAction.generateQuiz:
        return 'Watch a ${_displayWatchSeconds}-second rewarded ad to start Generate Quiz.';
    }
  }
}

class QuizAdGateStatus {
  const QuizAdGateStatus({
    required this.isOnline,
    required this.adReady,
    required this.statusLabel,
    required this.statusMessage,
  });

  final bool isOnline;
  final bool adReady;
  final String statusLabel;
  final String statusMessage;
}

class QuizAdGateResult {
  const QuizAdGateResult({
    required this.granted,
    required this.usedFallback,
    required this.message,
    this.completedAds = 0,
    this.requiredAds = 1,
  });

  final bool granted;
  final bool usedFallback;
  final String message;
  final int completedAds;
  final int requiredAds;
}

class _RewardedAdWatchSession {
  _RewardedAdWatchSession({required this.timingRule})
    : sessionId =
          'rewarded-${DateTime.now().microsecondsSinceEpoch}-${_nextId++}',
      startedAt = DateTime.now();

  static int _nextId = 0;

  final RewardedAdTimingRule timingRule;
  final String sessionId;
  final DateTime startedAt;

  final Stopwatch _stopwatch = Stopwatch();
  Timer? _thresholdTimer;

  Duration watchedDuration = Duration.zero;
  bool thresholdReached = false;
  bool continuationGranted = false;
  bool rewardEarned = false;

  void start() {
    _stopwatch.start();
    _thresholdTimer = Timer(
      timingRule.minimumWatchDurationToContinue,
      syncProgress,
    );
  }

  Duration syncProgress() {
    watchedDuration = _stopwatch.elapsed;
    if (!thresholdReached &&
        watchedDuration >= timingRule.minimumWatchDurationToContinue) {
      thresholdReached = true;
    }
    return watchedDuration;
  }

  void markRewardEarned() {
    rewardEarned = true;
    syncProgress();
  }

  bool get canContinue {
    final currentWatchedDuration = syncProgress();
    return QuizActionAdService._canGrantContinuation(
      timingRule: timingRule,
      watchedDuration: currentWatchedDuration,
      rewardEarned: rewardEarned,
    );
  }

  Duration get remainingToThreshold {
    final remaining =
        timingRule.minimumWatchDurationToContinue - syncProgress();
    return remaining > Duration.zero ? remaining : Duration.zero;
  }

  bool markContinuationGranted() {
    if (continuationGranted) {
      return false;
    }
    continuationGranted = true;
    return true;
  }

  void stop() {
    syncProgress();
    _thresholdTimer?.cancel();
    _thresholdTimer = null;
    _stopwatch.stop();
  }
}

class QuizActionAdService {
  QuizActionAdService._();

  static const Duration rewardedAdDuration =
      AdTimingPolicy.createQuizInitialRequiredWatchDuration;
  static const String _googleTestAndroidRewardedAdUnitId =
      'ca-app-pub-3940256099942544/5224354917';
  static const String _supportResponseSla =
      'Support response target: within 24 hours (weekdays).';
  static const String _lastFallbackReasonKey = 'quiz_ad_last_fallback_reason';
  static const String _lastFallbackAtMsKey = 'quiz_ad_last_fallback_at_ms';
  static const Duration _adShowTimeout = Duration(seconds: 90);
  static const Duration _rewardEarnedDismissFallback = Duration(seconds: 8);
  static const Duration _rewardStateSettleAfterDismiss = Duration(
    milliseconds: 350,
  );

  static bool _initialized = false;
  static bool _initializing = false;
  static bool _showingAd = false;
  static bool _loadingAd = false;
  static String? _lastLoadError;
  static RewardedAd? _rewardedAd;
  static bool? _debugAndroidPlatformOverride;
  static bool _debugSkipSdkInitialization = false;
  static Future<bool> Function()? _debugOnlineOverride;
  static Future<bool> Function({required bool forceRefresh})?
  _debugEntitlementAccessOverride;
  static Future<QuizAdGateResult> Function({
    required QuizAdAction action,
    required int attemptIndex,
    required int requiredCompletions,
  })?
  _debugRewardedAttemptOverride;
  static bool _billingListenerAttached = false;
  static bool _adsSuppressedByEntitlement = false;

  static const RewardedAdTimingRule _createQuizTimingRule =
      AdTimingPolicy.createQuizInitialRewarded;
  static const RewardedAdTimingRule _generateQuizTimingRule =
      AdTimingPolicy.createQuizStep4Rewarded;

  static String get _androidAppId =>
      MonetizationRuntimeConfigService.instance.config.admobAndroidAppId;
  static String get _androidRewardedAdUnitId =>
      MonetizationRuntimeConfigService.instance.config.rewardedAdUnitId;
  static String get androidAppId => _androidAppId;
  static String get rewardedAdUnitId => _androidRewardedAdUnitId;
  static String get rewardedAdDurationLabel =>
      '${rewardedAdDuration.inSeconds}-second rewarded ad';
  static String get supportEmail => IssueReportService.targetEmail;
  static String get supportResponseSla => _supportResponseSla;
  static bool get _hasConfiguredRewardedAdUnit =>
      _androidRewardedAdUnitId.trim().isNotEmpty &&
      _androidRewardedAdUnitId != _googleTestAndroidRewardedAdUnitId;
  static bool get _isProductionAdConfigMissing =>
      kReleaseMode && !_hasConfiguredRewardedAdUnit;
  static bool get _testingOverridesEnabled => !kReleaseMode;
  static bool get _isAndroidPlatform => _testingOverridesEnabled
      ? (_debugAndroidPlatformOverride ?? Platform.isAndroid)
      : Platform.isAndroid;

  static RewardedAdTimingRule _timingRuleForAction(QuizAdAction action) {
    switch (action) {
      case QuizAdAction.createQuiz:
        return _createQuizTimingRule;
      case QuizAdAction.generateQuiz:
        return _generateQuizTimingRule;
    }
  }

  static Duration _displayWatchDurationForAction(QuizAdAction action) {
    return _timingRuleForAction(action).displayWatchDuration;
  }

  @visibleForTesting
  static Duration requiredWatchDurationForAction(QuizAdAction action) {
    return _timingRuleForAction(action).minimumWatchDurationToContinue;
  }

  @visibleForTesting
  static bool requiresRewardForAction(QuizAdAction action) {
    return _timingRuleForAction(action).requireRewardToContinue;
  }

  static bool _canGrantContinuation({
    required RewardedAdTimingRule timingRule,
    required Duration watchedDuration,
    required bool rewardEarned,
  }) {
    if (watchedDuration < timingRule.minimumWatchDurationToContinue) {
      return false;
    }
    if (timingRule.requireRewardToContinue && !rewardEarned) {
      return false;
    }
    return true;
  }

  @visibleForTesting
  static bool canContinueAfterDismissForTesting({
    required QuizAdAction action,
    required Duration watchedDuration,
    required bool rewardEarned,
  }) {
    return _canGrantContinuation(
      timingRule: _timingRuleForAction(action),
      watchedDuration: watchedDuration,
      rewardEarned: rewardEarned,
    );
  }

  static Future<bool> _hasEntitlementAccess({
    required bool forceRefresh,
  }) async {
    final override = _testingOverridesEnabled
        ? _debugEntitlementAccessOverride
        : null;
    if (override != null) {
      try {
        return await override(forceRefresh: forceRefresh);
      } catch (_) {
        return false;
      }
    }
    try {
      return await BillingService.hasEntitlementAccess(
        forceRefresh: forceRefresh,
      );
    } catch (_) {
      return BillingService.adFreeEntitlementActive;
    }
  }

  @visibleForTesting
  static void debugSetAndroidPlatformOverride(bool? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugAndroidPlatformOverride = value;
  }

  @visibleForTesting
  static void debugSetOnlineOverride(Future<bool> Function()? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugOnlineOverride = value;
  }

  @visibleForTesting
  static void debugSetSkipSdkInitialization(bool value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugSkipSdkInitialization = value;
  }

  @visibleForTesting
  static void debugSetEntitlementAccessOverride(
    Future<bool> Function({required bool forceRefresh})? value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugEntitlementAccessOverride = value;
  }

  @visibleForTesting
  static void debugSetRewardedAttemptOverride(
    Future<QuizAdGateResult> Function({
      required QuizAdAction action,
      required int attemptIndex,
      required int requiredCompletions,
    })?
    value,
  ) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugRewardedAttemptOverride = value;
  }

  @visibleForTesting
  static void debugResetForTesting() {
    if (!_testingOverridesEnabled) {
      return;
    }
    _detachBillingSnapshotListener();
    _initialized = false;
    _initializing = false;
    _showingAd = false;
    _loadingAd = false;
    _lastLoadError = null;
    _disposeRewardedAd();
    _debugAndroidPlatformOverride = null;
    AdConsentService.privacyRevision.removeListener(_disposeRewardedAd);
    _debugSkipSdkInitialization = false;
    _debugOnlineOverride = null;
    _debugEntitlementAccessOverride = null;
    _debugRewardedAttemptOverride = null;
    _adsSuppressedByEntitlement = false;
    MonetizationRuntimeConfigService.instance.debugReset();
  }

  static Future<void> initialize() async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    _attachBillingSnapshotListener();
    if (_initialized ||
        _initializing ||
        !_isAndroidPlatform ||
        _isProductionAdConfigMissing) {
      return;
    }
    if (_adsSuppressedByEntitlement) {
      _disposeRewardedAd();
      return;
    }

    _initializing = true;
    try {
      if (_testingOverridesEnabled && _debugSkipSdkInitialization) {
        _initialized = true;
        AdMobRuntimeDiagnosticsService.instance.logAdUnitSelection(
          format: 'rewarded',
          adUnitId: rewardedAdUnitId,
        );
        return;
      }
      if (!await AdConsentService.canRequestAds()) return;
      await MobileAds.instance.initialize();
      AdConsentService.privacyRevision.addListener(_disposeRewardedAd);
      _initialized = true;
      await AdMobRuntimeDiagnosticsService.instance
          .ensureReleaseSafeRequestConfiguration(caller: 'rewarded');
      AdMobRuntimeDiagnosticsService.instance.logAdUnitSelection(
        format: 'rewarded',
        adUnitId: rewardedAdUnitId,
      );
      unawaited(_primeRewardedAd());
    } finally {
      _initializing = false;
    }
  }

  static void _attachBillingSnapshotListener() {
    if (_billingListenerAttached) {
      return;
    }
    BillingService.snapshotListenable.addListener(
      _handleBillingSnapshotChanged,
    );
    _billingListenerAttached = true;
    _handleBillingSnapshotChanged();
  }

  static void _detachBillingSnapshotListener() {
    if (!_billingListenerAttached) {
      return;
    }
    BillingService.snapshotListenable.removeListener(
      _handleBillingSnapshotChanged,
    );
    _billingListenerAttached = false;
  }

  static void _handleBillingSnapshotChanged() {
    final active = BillingService.adFreeEntitlementActive;
    if (_adsSuppressedByEntitlement == active) {
      if (active) {
        _disposeRewardedAd();
        unawaited(
          OperationalEventService.logEvent(
            'ad_enforcement_rewarded_steady_active',
            fields: {
              'showing_ad': _showingAd,
              'loading_ad': _loadingAd,
              'has_cached_ad': _rewardedAd != null,
            },
          ),
        );
      }
      return;
    }

    _adsSuppressedByEntitlement = active;
    unawaited(
      OperationalEventService.logEvent(
        'ad_enforcement_rewarded_transition',
        fields: {
          'ad_free_active': active,
          'showing_ad': _showingAd,
          'loading_ad': _loadingAd,
          'has_cached_ad': _rewardedAd != null,
        },
      ),
    );
    if (active) {
      _disposeRewardedAd();
      unawaited(
        OperationalEventService.logEvent(
          'ad_enforcement_rewarded_suppressed',
        ),
      );
      return;
    }
    if (_initialized && !_loadingAd && !_showingAd) {
      unawaited(_primeRewardedAd());
      unawaited(
        OperationalEventService.logEvent(
          'ad_enforcement_rewarded_unsuppressed_prime_requested',
        ),
      );
    }
  }

  static void _disposeRewardedAd() {
    _rewardedAd?.dispose();
    _rewardedAd = null;
  }

  static Future<QuizAdGateStatus> getStatus() async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    final hasPremium = await _hasEntitlementAccess(forceRefresh: false);
    if (hasPremium) {
      return const QuizAdGateStatus(
        isOnline: true,
        adReady: true,
        statusLabel: 'Remove Ads active',
        statusMessage:
            'Rewarded ad gate is skipped because Remove Ads is active.',
      );
    }

    if (!_isAndroidPlatform) {
      return const QuizAdGateStatus(
        isOnline: false,
        adReady: false,
        statusLabel: 'Ad gate unavailable',
        statusMessage:
            'Rewarded ads are only available on Android in this build.',
      );
    }

    if (_isProductionAdConfigMissing) {
      return const QuizAdGateStatus(
        isOnline: false,
        adReady: false,
        statusLabel: 'Ad setup required',
        statusMessage:
            'Rewarded ads are not configured for this release build yet.',
      );
    }

    if (!await AdConsentService.canRequestAds()) {
      return const QuizAdGateStatus(
        isOnline: true,
        adReady: true,
        statusLabel: 'Continue without ads',
        statusMessage:
            'Ads are unavailable under your current privacy settings.',
      );
    }

    final online = await _isOnline();
    if (!online) {
      return QuizAdGateStatus(
        isOnline: false,
        adReady: false,
        statusLabel: 'Ad not ready',
        statusMessage:
            'An internet connection is required to load the ad before generating a quiz.',
      );
    }

    await initialize();
    if (_rewardedAd == null && !_loadingAd) {
      unawaited(_primeRewardedAd());
    }

    final ready = _rewardedAd != null;
    if (ready) {
      return QuizAdGateStatus(
        isOnline: true,
        adReady: true,
        statusLabel: 'Ad ready',
        statusMessage:
            'A ${rewardedAdDuration.inSeconds}-second ad is ready. Finish it to continue.',
      );
    }

    return QuizAdGateStatus(
      isOnline: true,
      adReady: false,
      statusLabel: 'Preparing AdMob',
      statusMessage: _lastLoadError == null
          ? 'Loading an ad for the next quiz action.'
          : 'The last ad failed to load. Retry when connection is stable.',
    );
  }

  static Future<void> primeAdIfNeeded() async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    if (_rewardedAd != null ||
        _loadingAd ||
        !_isAndroidPlatform ||
        _adsSuppressedByEntitlement) {
      return;
    }
    await initialize();
    await _primeRewardedAd();
  }

  static Future<QuizAdGateResult> requireAccess(
    BuildContext context, {
    required QuizAdAction action,
    int requiredCompletions = 1,
  }) async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    final normalizedRequiredCompletions = requiredCompletions < 1
        ? 1
        : requiredCompletions;
    final hasPremium = await _hasEntitlementAccess(forceRefresh: false);
    if (hasPremium) {
      return QuizAdGateResult(
        granted: true,
        usedFallback: false,
        message: '${action.label} started. Remove Ads is active.',
        completedAds: normalizedRequiredCompletions,
        requiredAds: normalizedRequiredCompletions,
      );
    }

    if (_isAndroidPlatform &&
        !_isProductionAdConfigMissing &&
        !await AdConsentService.requestConsentForQuizAction()) {
      return QuizAdGateResult(
        granted: true,
        usedFallback: true,
        message: '${action.label} started without an ad.',
      );
    }
    if (!context.mounted) {
      return const QuizAdGateResult(
        granted: false,
        usedFallback: false,
        message: 'The quiz screen was closed.',
      );
    }

    final online = await _isOnline();
    if (!online) {
      final reason = _offlineAdRequiredReason(action);
      await _recordFallback(reason);
      return QuizAdGateResult(
        granted: false,
        usedFallback: false,
        message: reason,
      );
    }

    if (_isProductionAdConfigMissing) {
      return _handleAdUnavailable(
        context,
        action: action,
        reason: 'Rewarded ads are not configured for this release build yet.',
      );
    }
    if (!_isAndroidPlatform) {
      return _handleAdUnavailable(
        context,
        action: action,
        reason:
            'Rewarded ads are not available on this platform in the current build.',
      );
    }

    await initialize();
    if (_showingAd) {
      return const QuizAdGateResult(
        granted: false,
        usedFallback: false,
        message: 'Another ad is already in progress. Please finish it first.',
      );
    }

    final debugAttemptOverride = _testingOverridesEnabled
        ? _debugRewardedAttemptOverride
        : null;

    return _consumeRequiredRewardedCompletions(
      context,
      action: action,
      requiredCompletions: normalizedRequiredCompletions,
      runAttempt: (attemptIndex) async {
        if (debugAttemptOverride != null) {
          return debugAttemptOverride(
            action: action,
            attemptIndex: attemptIndex,
            requiredCompletions: normalizedRequiredCompletions,
          );
        }

        final ad = _rewardedAd ?? await _loadRewardedAd();
        if (ad == null) {
          final requiredSeconds = _displayWatchDurationForAction(
            action,
          ).inSeconds;
          final dynamicReason = _lastLoadError?.trim();
          return _handleAdUnavailable(
            context,
            action: action,
            reason: dynamicReason == null || dynamicReason.isEmpty
                ? (online
                      ? 'AdMob could not provide a $requiredSeconds-second rewarded ad for this action right now.'
                      : _offlineAdRequiredReason(action))
                : dynamicReason,
          );
        }

        _rewardedAd = null;
        return _showRewardedAd(context, ad, action: action);
      },
    );
  }

  static Future<QuizAdGateResult> _consumeRequiredRewardedCompletions(
    BuildContext context, {
    required QuizAdAction action,
    required int requiredCompletions,
    required Future<QuizAdGateResult> Function(int attemptIndex) runAttempt,
  }) async {
    var completedAds = 0;

    while (completedAds < requiredCompletions) {
      final attemptResult = await runAttempt(completedAds + 1);
      if (!attemptResult.granted) {
        return QuizAdGateResult(
          granted: false,
          usedFallback: attemptResult.usedFallback,
          message: _withAdProgressPrefix(
            attemptResult.message,
            completedAds: completedAds,
            requiredCompletions: requiredCompletions,
          ),
          completedAds: completedAds,
          requiredAds: requiredCompletions,
        );
      }

      completedAds += 1;
      if (completedAds < requiredCompletions) {
        _showAdsRemainingFeedback(
          context,
          action: action,
          completedAds: completedAds,
          requiredCompletions: requiredCompletions,
        );
      }
    }

    return QuizAdGateResult(
      granted: true,
      usedFallback: false,
      message: _unlockedMessageForCompletions(
        action: action,
        requiredCompletions: requiredCompletions,
      ),
      completedAds: completedAds,
      requiredAds: requiredCompletions,
    );
  }

  static String _withAdProgressPrefix(
    String message, {
    required int completedAds,
    required int requiredCompletions,
  }) {
    final trimmed = message.trim();
    if (completedAds <= 0 || completedAds >= requiredCompletions) {
      return trimmed;
    }
    return 'Completed $completedAds of $requiredCompletions rewarded ads. $trimmed';
  }

  static String _unlockedMessageForCompletions({
    required QuizAdAction action,
    required int requiredCompletions,
  }) {
    if (requiredCompletions <= 1) {
      return '${action.label} unlocked after ad completion.';
    }
    return '${action.label} unlocked after completing $requiredCompletions rewarded ads.';
  }

  static String _adsRemainingMessage({
    required QuizAdAction action,
    required int completedAds,
    required int requiredCompletions,
  }) {
    final remainingAds = requiredCompletions - completedAds;
    final plural = remainingAds == 1 ? '' : 's';
    return 'Ad completed ($completedAds/$requiredCompletions). '
        '$remainingAds rewarded ad$plural remaining to continue ${action.label}.';
  }

  static void _showAdsRemainingFeedback(
    BuildContext context, {
    required QuizAdAction action,
    required int completedAds,
    required int requiredCompletions,
  }) {
    if (!context.mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar(reason: SnackBarClosedReason.dismiss)
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1600),
          content: Text(
            _adsRemainingMessage(
              action: action,
              completedAds: completedAds,
              requiredCompletions: requiredCompletions,
            ),
          ),
        ),
      );
  }

  static String _rewardedAttemptCompletedMessage() {
    return 'Rewarded ad completed.';
  }

  static Future<RewardedAd?> _loadRewardedAd() async {
    if (!await AdConsentService.canRequestAds()) {
      _disposeRewardedAd();
      return null;
    }
    if (_adsSuppressedByEntitlement) {
      _disposeRewardedAd();
      return null;
    }
    if (_isProductionAdConfigMissing) {
      _lastLoadError =
          'Rewarded ads are not configured for this release build.';
      return null;
    }
    if (_loadingAd) {
      for (var attempt = 0; attempt < 16; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
        if (!_loadingAd) {
          return _rewardedAd;
        }
      }
      return _rewardedAd;
    }

    final online = await _isOnline();
    if (!online) {
      _lastLoadError =
          'No internet connection for ${rewardedAdDuration.inSeconds}-second rewarded ad loading.';
      return null;
    }

    _loadingAd = true;
    final completer = Completer<RewardedAd?>();
    AdMobRuntimeDiagnosticsService.instance.logAdUnitSelection(
      format: 'rewarded',
      adUnitId: rewardedAdUnitId,
    );
    RewardedAd.load(
      adUnitId: rewardedAdUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _lastLoadError = null;
          if (!completer.isCompleted) {
            completer.complete(ad);
          }
        },
        onAdFailedToLoad: (error) {
          _lastLoadError = error.message;
          if (!completer.isCompleted) {
            completer.complete(null);
          }
        },
      ),
    );

    try {
      final ad = await completer.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () {
          _lastLoadError =
              '${rewardedAdDuration.inSeconds}-second rewarded ad load timed out.';
          return null;
        },
      );
      if (ad != null && _adsSuppressedByEntitlement) {
        ad.dispose();
        _rewardedAd = null;
        return null;
      }
      _rewardedAd = ad;
      return ad;
    } finally {
      _loadingAd = false;
    }
  }

  static Future<void> _primeRewardedAd() async {
    if (_rewardedAd != null || _loadingAd || _adsSuppressedByEntitlement) {
      return;
    }
    await _loadRewardedAd();
  }

  static Future<QuizAdGateResult> _showRewardedAd(
    BuildContext context,
    RewardedAd ad, {
    required QuizAdAction action,
  }) async {
    final timingRule = _timingRuleForAction(action);
    final watchSession = _RewardedAdWatchSession(timingRule: timingRule)
      ..start();
    final completer = Completer<QuizAdGateResult>();
    var disposed = false;
    Timer? rewardEarnedFallbackTimer;
    _showingAd = true;

    bool canGrantCurrentAttempt() {
      return watchSession.canContinue;
    }

    String deniedAttemptMessage() {
      watchSession.syncProgress();
      final requiredSeconds =
          timingRule.minimumWatchDurationToContinue.inSeconds;
      if (timingRule.requireRewardToContinue && !watchSession.rewardEarned) {
        return 'The ad was closed before completion, so ${action.label} did not continue.';
      }
      return 'The ad was closed too early. Continue watching for at least $requiredSeconds seconds to continue ${action.label}.';
    }

    void safeDispose() {
      if (disposed) {
        return;
      }
      disposed = true;
      ad.dispose();
    }

    void completeIfPending(QuizAdGateResult result, {bool disposeAd = true}) {
      if (completer.isCompleted) {
        return;
      }
      rewardEarnedFallbackTimer?.cancel();
      rewardEarnedFallbackTimer = null;
      if (result.granted && !watchSession.markContinuationGranted()) {
        return;
      }
      watchSession.stop();
      if (disposeAd) {
        safeDispose();
      }
      _showingAd = false;
      completer.complete(result);
      unawaited(_primeRewardedAd());
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) async {
        if (!watchSession.rewardEarned) {
          await Future<void>.delayed(_rewardStateSettleAfterDismiss);
        }
        final granted = canGrantCurrentAttempt();
        completeIfPending(
          QuizAdGateResult(
            granted: granted,
            usedFallback: false,
            message: granted
                ? _rewardedAttemptCompletedMessage()
                : deniedAttemptMessage(),
          ),
        );
      },
      onAdFailedToShowFullScreenContent: (ad, error) async {
        _lastLoadError = error.message;
        final denied = await _handleAdUnavailable(
          context,
          action: action,
          reason: error.message,
        );
        completeIfPending(denied);
      },
    );

    try {
      ad.show(
        onUserEarnedReward: (_, __) {
          watchSession.markRewardEarned();
          rewardEarnedFallbackTimer?.cancel();
          final remainingWatchDuration = watchSession.remainingToThreshold;
          final fallbackDelay =
              remainingWatchDuration > _rewardEarnedDismissFallback
              ? remainingWatchDuration
              : _rewardEarnedDismissFallback;
          rewardEarnedFallbackTimer = Timer(fallbackDelay, () {
            if (!canGrantCurrentAttempt()) {
              return;
            }
            completeIfPending(
              QuizAdGateResult(
                granted: true,
                usedFallback: false,
                message: _rewardedAttemptCompletedMessage(),
              ),
            );
          });
        },
      );
    } catch (_) {
      final denied = await _handleAdUnavailable(
        context,
        action: action,
        reason: 'Failed to show rewarded ad. Please try again.',
      );
      completeIfPending(denied);
    }

    return completer.future.timeout(
      _adShowTimeout,
      onTimeout: () {
        final granted = canGrantCurrentAttempt();
        if (!granted) {
          _lastLoadError =
              'Rewarded ad did not finish within the expected time window.';
        }
        final result = granted
            ? QuizAdGateResult(
                granted: true,
                usedFallback: false,
                message: _rewardedAttemptCompletedMessage(),
              )
            : QuizAdGateResult(
                granted: false,
                usedFallback: false,
                message: deniedAttemptMessage(),
              );
        completeIfPending(result);
        return result;
      },
    );
  }

  static Future<QuizAdGateResult> _handleAdUnavailable(
    BuildContext context, {
    required QuizAdAction action,
    required String reason,
  }) async {
    final requiredSeconds = _displayWatchDurationForAction(action).inSeconds;
    final friendlyReason = _friendlyAdFailureReason(
      action: action,
      rawReason: reason,
    );
    await _recordFallback(friendlyReason);
    final reasonText = friendlyReason.trim();
    final deniedMessage = reasonText.isEmpty
        ? '${action.label} was blocked because a full rewarded ad is required.'
        : '${action.label} was blocked because a full rewarded ad is required. $reasonText';

    if (!context.mounted) {
      return QuizAdGateResult(
        granted: false,
        usedFallback: false,
        message: deniedMessage,
      );
    }

    final retry = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: Text('${action.label} blocked'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${action.label} requires a completed $requiredSeconds-second rewarded ad or an active Remove Ads purchase.',
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(friendlyReason),
              ),
              const SizedBox(height: 12),
              const Text(
                'This action cannot continue without the ad requirement.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Retry Ad'),
            ),
          ],
        );
      },
    );

    if (retry == true) {
      final stillOnline = await _isOnline();
      if (!stillOnline) {
        final offlineReason = _offlineAdRequiredReason(action);
        await _recordFallback(offlineReason);
        return QuizAdGateResult(
          granted: false,
          usedFallback: false,
          message: offlineReason,
        );
      }

      final retriedAd = _rewardedAd ?? await _loadRewardedAd();
      if (retriedAd != null) {
        _rewardedAd = null;
        return _showRewardedAd(context, retriedAd, action: action);
      }

      await _recordFallback(
        _friendlyAdFailureReason(
          action: action,
          rawReason: _lastLoadError ?? 'Retry failed to load a rewarded ad.',
        ),
      );
    }

    return QuizAdGateResult(
      granted: false,
      usedFallback: false,
      message: deniedMessage,
    );
  }

  static Future<void> _recordFallback(String reason) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastFallbackReasonKey, reason.trim());
    await prefs.setInt(
      _lastFallbackAtMsKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  static String _friendlyAdFailureReason({
    required QuizAdAction action,
    required String rawReason,
  }) {
    final trimmed = rawReason.trim();
    if (trimmed.isEmpty) {
      return _genericAdFailureMessage(action);
    }

    if (trimmed == _offlineAdRequiredReason(action)) {
      return trimmed;
    }

    final normalized = trimmed.toLowerCase();
    if (normalized.contains('internet') ||
        normalized.contains('network') ||
        normalized.contains('offline') ||
        normalized.contains('timed out') ||
        normalized.contains('timeout') ||
        normalized.contains('failed to load') ||
        normalized.contains('failed to show') ||
        normalized.contains('admob') ||
        normalized.contains('internal') ||
        normalized.contains('no fill') ||
        normalized.contains('not configured')) {
      return _genericAdFailureMessage(action);
    }

    return _genericAdFailureMessage(action);
  }

  static String _genericAdFailureMessage(QuizAdAction action) {
    switch (action) {
      case QuizAdAction.createQuiz:
        return 'The ad could not load right now. Please check your internet connection and try Create Quiz again.';
      case QuizAdAction.generateQuiz:
        return 'An internet connection is required to load the ad before generating a quiz.';
    }
  }

  static String _offlineAdRequiredReason(QuizAdAction action) {
    switch (action) {
      case QuizAdAction.createQuiz:
        return 'An internet connection is required to load the ad before starting Create Quiz.';
      case QuizAdAction.generateQuiz:
        return 'An internet connection is required to load the ad before generating a quiz.';
    }
  }

  static Future<bool> _isOnline() async {
    final override = _testingOverridesEnabled ? _debugOnlineOverride : null;
    if (override != null) {
      return override();
    }

    try {
      final results = await Connectivity().checkConnectivity();
      return !results.contains(ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }
}
