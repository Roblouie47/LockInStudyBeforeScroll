import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'issue_report_service.dart';

enum QuizAdAction { createQuiz, generateQuiz }

extension QuizAdActionX on QuizAdAction {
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
        return 'Loading the 30-second ad before the create-quiz flow starts...';
      case QuizAdAction.generateQuiz:
        return 'Loading the 30-second ad before quiz generation starts...';
    }
  }

  String get helperMessage {
    switch (this) {
      case QuizAdAction.createQuiz:
        return 'Watch a ${QuizActionAdService.rewardedAdDuration.inSeconds}-second rewarded ad to start Create Quiz.';
      case QuizAdAction.generateQuiz:
        return 'Watch a ${QuizActionAdService.rewardedAdDuration.inSeconds}-second rewarded ad to start Generate Quiz.';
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
  });

  final bool granted;
  final bool usedFallback;
  final String message;
}

class QuizActionAdService {
  QuizActionAdService._();

  static const Duration rewardedAdDuration = Duration(seconds: 30);
  static const String _googleTestAndroidAppId =
      'ca-app-pub-3940256099942544~3347511713';
  static const String _googleTestAndroidRewardedAdUnitId =
      'ca-app-pub-3940256099942544/5224354917';
  static const String _androidAppId = String.fromEnvironment(
    'ADMOB_ANDROID_APP_ID',
    defaultValue: _googleTestAndroidAppId,
  );
  static const String _androidRewardedAdUnitId = String.fromEnvironment(
    'ADMOB_ANDROID_REWARDED_AD_UNIT_ID',
    defaultValue: _googleTestAndroidRewardedAdUnitId,
  );
  static const String _supportResponseSla =
      'Support response target: within 24 hours (weekdays).';
  static const String _lastFallbackReasonKey = 'quiz_ad_last_fallback_reason';
  static const String _lastFallbackAtMsKey = 'quiz_ad_last_fallback_at_ms';

  static bool _initialized = false;
  static bool _initializing = false;
  static bool _showingAd = false;
  static bool _loadingAd = false;
  static String? _lastLoadError;
  static RewardedAd? _rewardedAd;

  static String get androidAppId => _androidAppId;
  static String get rewardedAdDurationLabel =>
      '${rewardedAdDuration.inSeconds}-second rewarded ad';
  static String get supportEmail => IssueReportService.targetEmail;
  static String get supportResponseSla => _supportResponseSla;
  static bool get _hasConfiguredRewardedAdUnit =>
      _androidRewardedAdUnitId.trim().isNotEmpty &&
      _androidRewardedAdUnitId != _googleTestAndroidRewardedAdUnitId;
  static bool get _isProductionAdConfigMissing =>
      kReleaseMode && !_hasConfiguredRewardedAdUnit;

  static Future<void> initialize() async {
    if (_initialized ||
        _initializing ||
        !Platform.isAndroid ||
        _isProductionAdConfigMissing) {
      return;
    }

    _initializing = true;
    try {
      await MobileAds.instance.initialize();
      _initialized = true;
      unawaited(_primeRewardedAd());
    } finally {
      _initializing = false;
    }
  }

  static Future<QuizAdGateStatus> getStatus() async {
    if (_isProductionAdConfigMissing) {
      return const QuizAdGateStatus(
        isOnline: false,
        adReady: false,
        statusLabel: 'Ad setup required',
        statusMessage:
            'Rewarded ads are not configured for this release build yet.',
      );
    }
    if (Platform.isAndroid) {
      await initialize();
      if (_rewardedAd == null && !_loadingAd) {
        unawaited(_primeRewardedAd());
      }
    }
    final online = await _isOnline();
    final ready = _rewardedAd != null;
    if (!Platform.isAndroid) {
      return const QuizAdGateStatus(
        isOnline: false,
        adReady: false,
        statusLabel: 'Ad gate unavailable',
        statusMessage:
            'Rewarded ads are only available on Android in this build.',
      );
    }
    if (ready) {
      return const QuizAdGateStatus(
        isOnline: true,
        adReady: true,
        statusLabel: 'Ad ready',
        statusMessage: 'A 30-second ad is ready. Finish it to continue.',
      );
    }
    if (!online) {
      return QuizAdGateStatus(
        isOnline: false,
        adReady: false,
        statusLabel: 'Offline ad fallback',
        statusMessage:
            'Ads need internet unless a 30-second ad was already cached. If not, LockIn shows a fallback.',
      );
    }
    return QuizAdGateStatus(
      isOnline: true,
      adReady: false,
      statusLabel: 'Preparing AdMob',
      statusMessage: _lastLoadError == null
          ? 'Loading an ad for the next quiz action.'
          : 'The last ad failed to load. LockIn will retry and offer a fallback.',
    );
  }

  static Future<void> primeAdIfNeeded() async {
    if (_rewardedAd != null || _loadingAd || !Platform.isAndroid) {
      return;
    }
    await initialize();
    await _primeRewardedAd();
  }

  static Future<QuizAdGateResult> requireAccess(
    BuildContext context, {
    required QuizAdAction action,
  }) async {
    if (_isProductionAdConfigMissing) {
      return _showFallbackDialog(
        context,
        action: action,
        reason: 'Rewarded ads are not configured for this release build yet.',
      );
    }
    if (!Platform.isAndroid) {
      return _showFallbackDialog(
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

    final ad = _rewardedAd ?? await _loadRewardedAd();
    if (ad == null) {
      final online = await _isOnline();
      return _showFallbackDialog(
        context,
        action: action,
        reason: online
            ? (_lastLoadError ??
                  'AdMob could not provide a 30-second rewarded ad for this action right now.')
            : 'The device is offline and no 30-second rewarded ad is cached yet.',
      );
    }

    _rewardedAd = null;
    return _showRewardedAd(context, ad, action: action);
  }

  static Future<RewardedAd?> _loadRewardedAd() async {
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
          'No internet connection for 30-second rewarded ad loading.';
      return null;
    }

    _loadingAd = true;
    final completer = Completer<RewardedAd?>();
    RewardedAd.load(
      adUnitId: _androidRewardedAdUnitId,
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
          _lastLoadError = '30-second rewarded ad load timed out.';
          return null;
        },
      );
      _rewardedAd = ad;
      return ad;
    } finally {
      _loadingAd = false;
    }
  }

  static Future<void> _primeRewardedAd() async {
    if (_rewardedAd != null || _loadingAd) {
      return;
    }
    await _loadRewardedAd();
  }

  static Future<QuizAdGateResult> _showRewardedAd(
    BuildContext context,
    RewardedAd ad, {
    required QuizAdAction action,
  }) async {
    final completer = Completer<QuizAdGateResult>();
    var rewardEarned = false;
    _showingAd = true;

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _showingAd = false;
        unawaited(_primeRewardedAd());
        if (!completer.isCompleted) {
          completer.complete(
            QuizAdGateResult(
              granted: rewardEarned,
              usedFallback: false,
              message: rewardEarned
                  ? '${action.label} unlocked after ad completion.'
                  : 'The ad was closed before completion, so ${action.label} did not continue.',
            ),
          );
        }
      },
      onAdFailedToShowFullScreenContent: (ad, error) async {
        ad.dispose();
        _showingAd = false;
        _lastLoadError = error.message;
        if (!completer.isCompleted) {
          final fallback = await _showFallbackDialog(
            context,
            action: action,
            reason: error.message,
          );
          completer.complete(fallback);
        }
        unawaited(_primeRewardedAd());
      },
    );

    ad.show(
      onUserEarnedReward: (_, __) {
        rewardEarned = true;
      },
    );

    return completer.future;
  }

  static Future<QuizAdGateResult> _showFallbackDialog(
    BuildContext context, {
    required QuizAdAction action,
    required String reason,
  }) async {
    await _recordFallback(reason);
    if (!context.mounted) {
      return QuizAdGateResult(
        granted: false,
        usedFallback: false,
        message: '$reason ${action.label} was canceled.',
      );
    }

    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: Text('${action.label} ad unavailable'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'LockIn normally needs a 30-second rewarded ad before ${action.label.toLowerCase()} continues.',
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(reason),
              ),
              const SizedBox(height: 12),
              const Text(
                'Fallback: continue once without an ad, or try again later.',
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
              child: const Text('Continue anyway'),
            ),
          ],
        );
      },
    );

    if (proceed == true) {
      return QuizAdGateResult(
        granted: true,
        usedFallback: true,
        message:
            '${action.label} continued without an ad because AdMob was unavailable.',
      );
    }

    return QuizAdGateResult(
      granted: false,
      usedFallback: false,
      message: '${action.label} was canceled because the ad was not available.',
    );
  }

  static Future<void> _recordFallback(String reason) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastFallbackReasonKey, reason);
    await prefs.setInt(
      _lastFallbackAtMsKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  static Future<bool> _isOnline() async {
    try {
      final results = await Connectivity().checkConnectivity();
      return !results.contains(ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }
}
