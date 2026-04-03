import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'app_launch_session_service.dart';
import 'operational_event_service.dart';

class AppOpenAdService {
  AppOpenAdService._();

  static const String _googleTestAndroidAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/9257395921';
  static const String _androidAppOpenAdUnitId = String.fromEnvironment(
    'ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID',
    defaultValue: _googleTestAndroidAppOpenAdUnitId,
  );
  static const Duration _adLoadTimeout = Duration(seconds: 8);
  static const Duration _adShowTimeout = Duration(seconds: 16);
  static const String startupAdExplanation = 'This process may contain ads.';

  static bool _initialized = false;
  static bool _initializing = false;
  static bool _loadingAd = false;
  static bool _showingAd = false;
  static AppOpenAd? _appOpenAd;
  static String? _lastLoadError;
  static Future<bool> Function()? _debugShowColdStartAdOverride;

  static bool get _hasConfiguredAppOpenAdUnit =>
      _androidAppOpenAdUnitId.trim().isNotEmpty &&
      _androidAppOpenAdUnitId != _googleTestAndroidAppOpenAdUnitId;
  static bool get _isProductionAdConfigMissing =>
      kReleaseMode && !_hasConfiguredAppOpenAdUnit;

  static Future<void> initializeForSession() async {
    AppLaunchSessionService.startSessionIfNeeded();
    if (!Platform.isAndroid || _isProductionAdConfigMissing) {
      return;
    }

    if (!_initialized && !_initializing) {
      _initializing = true;
      try {
        await MobileAds.instance.initialize();
        _initialized = true;
      } finally {
        _initializing = false;
      }
    }

    if (_appOpenAd == null && !_loadingAd) {
      unawaited(_primeAdIfNeeded());
    }
  }

  static void onLifecycleStateChanged(AppLifecycleState state) {
    final source = AppLaunchSessionService.recordLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      unawaited(
        OperationalEventService.logEvent(
          'app_lifecycle_resumed',
          fields: {
            'resume_source': source.name,
            'session_id_hash': AppLaunchSessionService.sessionId.hashCode,
          },
        ),
      );
      if (!_showingAd && _appOpenAd == null && !_loadingAd) {
        unawaited(_primeAdIfNeeded());
      }
    }
  }

  static Future<bool> showOnColdStartIfEligible({
    VoidCallback? onBeforeAdShown,
    Duration explanationLeadIn = const Duration(milliseconds: 650),
  }) async {
    if (!AppLaunchSessionService.consumeStartupAdTrigger()) {
      return false;
    }

    final debugShowOverride = _debugShowColdStartAdOverride;
    if (debugShowOverride != null) {
      onBeforeAdShown?.call();
      if (explanationLeadIn > Duration.zero) {
        await Future<void>.delayed(explanationLeadIn);
      }
      return debugShowOverride();
    }

    if (!Platform.isAndroid || _isProductionAdConfigMissing) {
      if (_isProductionAdConfigMissing) {
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_skipped_missing_config',
          ),
        );
      }
      return false;
    }

    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached ||
        lifecycle == AppLifecycleState.hidden) {
      return false;
    }

    await initializeForSession();

    final ad = _appOpenAd ?? await _loadAppOpenAd();
    if (ad == null || _showingAd) {
      return false;
    }

    onBeforeAdShown?.call();
    if (explanationLeadIn > Duration.zero) {
      await Future<void>.delayed(explanationLeadIn);
    }

    _appOpenAd = null;
    return _showAd(ad);
  }

  static Future<void> _primeAdIfNeeded() async {
    if (_appOpenAd != null || _loadingAd || !Platform.isAndroid) {
      return;
    }
    await _loadAppOpenAd();
  }

  static Future<AppOpenAd?> _loadAppOpenAd() async {
    if (_loadingAd) {
      for (var attempt = 0; attempt < 18; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
        if (!_loadingAd) {
          return _appOpenAd;
        }
      }
      return _appOpenAd;
    }

    _loadingAd = true;
    final completer = Completer<AppOpenAd?>();

    AppOpenAd.load(
      adUnitId: _androidAppOpenAdUnitId,
      request: const AdRequest(),
      adLoadCallback: AppOpenAdLoadCallback(
        onAdLoaded: (ad) {
          _lastLoadError = null;
          if (!completer.isCompleted) {
            completer.complete(ad);
          }
        },
        onAdFailedToLoad: (error) {
          _lastLoadError = error.message;
          unawaited(
            OperationalEventService.logEvent(
              'app_open_ad_load_failed',
              fields: {'error': error.message},
            ),
          );
          if (!completer.isCompleted) {
            completer.complete(null);
          }
        },
      ),
    );

    try {
      final ad = await completer.future.timeout(
        _adLoadTimeout,
        onTimeout: () {
          _lastLoadError = 'App-open ad load timed out.';
          unawaited(
            OperationalEventService.logEvent('app_open_ad_load_timeout'),
          );
          return null;
        },
      );
      _appOpenAd = ad;
      return ad;
    } finally {
      _loadingAd = false;
    }
  }

  static Future<bool> _showAd(AppOpenAd ad) async {
    if (_showingAd) {
      ad.dispose();
      return false;
    }

    final completer = Completer<bool>();
    var disposed = false;
    _showingAd = true;

    void safeDispose() {
      if (disposed) {
        return;
      }
      disposed = true;
      ad.dispose();
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) {
        unawaited(OperationalEventService.logEvent('app_open_ad_shown'));
      },
      onAdDismissedFullScreenContent: (_) {
        safeDispose();
        _showingAd = false;
        unawaited(OperationalEventService.logEvent('app_open_ad_dismissed'));
        if (!completer.isCompleted) {
          completer.complete(true);
        }
        unawaited(_primeAdIfNeeded());
      },
      onAdFailedToShowFullScreenContent: (_, error) {
        safeDispose();
        _showingAd = false;
        _lastLoadError = error.message;
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_show_failed',
            fields: {'error': error.message},
          ),
        );
        if (!completer.isCompleted) {
          completer.complete(false);
        }
        unawaited(_primeAdIfNeeded());
      },
    );

    try {
      ad.show();
    } catch (_) {
      _showingAd = false;
      safeDispose();
      unawaited(
        OperationalEventService.logEvent(
          'app_open_ad_show_exception',
          fields: {'last_load_error': _lastLoadError},
        ),
      );
      unawaited(_primeAdIfNeeded());
      return false;
    }

    return completer.future.timeout(
      _adShowTimeout,
      onTimeout: () {
        _showingAd = false;
        safeDispose();
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_show_timeout',
            fields: {'last_load_error': _lastLoadError},
          ),
        );
        return false;
      },
    );
  }

  @visibleForTesting
  static void resetForTesting() {
    _appOpenAd?.dispose();
    _appOpenAd = null;
    _initialized = false;
    _initializing = false;
    _loadingAd = false;
    _showingAd = false;
    _lastLoadError = null;
    _debugShowColdStartAdOverride = null;
  }

  @visibleForTesting
  static void debugSetShowColdStartAdOverride(
    Future<bool> Function()? value,
  ) {
    _debugShowColdStartAdOverride = value;
  }
}
