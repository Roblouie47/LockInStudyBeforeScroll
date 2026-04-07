import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'app_launch_session_service.dart';
import 'billing_service.dart';
import 'monetization_runtime_config_service.dart';
import 'operational_event_service.dart';

class AppOpenAdService {
  AppOpenAdService._();

  static const String _googleTestAndroidAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/9257395921';
  static const Duration _adLoadTimeout = Duration(seconds: 10);
  static const Duration _adShowTimeout = Duration(seconds: 16);
  static const String startupAdExplanation = 'This process may contain ads.';

  static bool _initialized = false;
  static bool _initializing = false;
  static bool _loadingAd = false;
  static bool _showingAd = false;
  static AppOpenAd? _appOpenAd;
  static String? _lastLoadError;
  static Future<bool> Function()? _debugShowColdStartAdOverride;
  static Future<bool> Function({required bool forceRefresh})?
      _debugEntitlementAccessOverride;
  static bool get _testingOverridesEnabled => !kReleaseMode;

  static bool get _hasConfiguredAppOpenAdUnit =>
      _androidAppOpenAdUnitId.trim().isNotEmpty &&
      _androidAppOpenAdUnitId != _googleTestAndroidAppOpenAdUnitId;
  static String get _androidAppOpenAdUnitId =>
      MonetizationRuntimeConfigService.instance.config.appOpenAdUnitId;
  static String get appOpenAdUnitId =>
      kDebugMode ? _googleTestAndroidAppOpenAdUnitId : _androidAppOpenAdUnitId;

  static void _debugLog(String message) {
    if (!_testingOverridesEnabled) {
      return;
    }
    debugPrint('[app_open_ad] $message');
  }

  static Future<bool> _hasEntitlementAccess({
    required bool forceRefresh,
  }) async {
    final override = _debugEntitlementAccessOverride;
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
      return false;
    }
  }
  static bool get _isProductionAdConfigMissing =>
      kReleaseMode && !_hasConfiguredAppOpenAdUnit;

  static Future<void> initializeForSession() async {
    AppLaunchSessionService.startSessionIfNeeded();
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    if (!Platform.isAndroid || _isProductionAdConfigMissing) {
      return;
    }
    if (await _hasEntitlementAccess(forceRefresh: false)) {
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
    final debugShowOverride = _debugShowColdStartAdOverride;
    if (debugShowOverride != null) {
      if (await _hasEntitlementAccess(forceRefresh: false)) {
        unawaited(
          OperationalEventService.logEvent('app_open_ad_skipped_entitlement'),
        );
        return false;
      }
      if (!AppLaunchSessionService.consumeStartupAdTrigger()) {
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_skipped_trigger_consumed',
          ),
        );
        return false;
      }
      onBeforeAdShown?.call();
      if (explanationLeadIn > Duration.zero) {
        await Future<void>.delayed(explanationLeadIn);
      }
      return debugShowOverride();
    }

    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    if (await _hasEntitlementAccess(forceRefresh: false)) {
      unawaited(
        OperationalEventService.logEvent('app_open_ad_skipped_entitlement'),
      );
      return false;
    }

    if (!Platform.isAndroid || _isProductionAdConfigMissing) {
      if (!Platform.isAndroid) {
        unawaited(
          OperationalEventService.logEvent('app_open_ad_skipped_non_android'),
        );
      }
      if (_isProductionAdConfigMissing) {
        unawaited(
          OperationalEventService.logEvent(
            'app_open_ad_skipped_missing_config',
            fields: {'ad_unit_id': _androidAppOpenAdUnitId},
          ),
        );
      }
      return false;
    }

    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached ||
        lifecycle == AppLifecycleState.hidden) {
      unawaited(
        OperationalEventService.logEvent(
          'app_open_ad_skipped_lifecycle',
          fields: {'state': lifecycle?.name ?? 'unknown'},
        ),
      );
      return false;
    }

    await initializeForSession();

    final ad = _appOpenAd ?? await _loadAppOpenAd();
    if (ad == null || _showingAd) {
      unawaited(
        OperationalEventService.logEvent(
          'app_open_ad_skipped_not_ready',
          fields: {
            'showing_ad': _showingAd,
            'last_load_error': _lastLoadError,
            'ad_unit_id': appOpenAdUnitId,
          },
        ),
      );
      _debugLog(
        'Startup app-open ad not ready '
        '[showing=$_showingAd] '
        '[lastLoadError=${_lastLoadError ?? 'none'}] '
        '[adUnit=$appOpenAdUnitId]',
      );
      return false;
    }

    if (!AppLaunchSessionService.consumeStartupAdTrigger()) {
      unawaited(
        OperationalEventService.logEvent('app_open_ad_skipped_trigger_consumed'),
      );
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
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    if (_appOpenAd != null || _loadingAd || !Platform.isAndroid) {
      return;
    }
    if (await _hasEntitlementAccess(forceRefresh: false)) {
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
      adUnitId: appOpenAdUnitId,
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
          _debugLog(
            'App-open ad load failed '
            '[code=${error.code}] '
            '[domain=${error.domain}] '
            '[message=${error.message}] '
            '[responseInfo=${error.responseInfo}] '
            '[adUnit=$appOpenAdUnitId]',
          );
          unawaited(
            OperationalEventService.logEvent(
              'app_open_ad_load_failed',
              fields: {
                'error': error.message,
                'error_code': error.code,
                'error_domain': error.domain,
                'response_info': error.responseInfo?.toString(),
                'ad_unit_id': appOpenAdUnitId,
              },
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
          _debugLog('App-open ad load timed out [adUnit=$appOpenAdUnitId]');
          unawaited(
            OperationalEventService.logEvent(
              'app_open_ad_load_timeout',
              fields: {'ad_unit_id': appOpenAdUnitId},
            ),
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
    _debugEntitlementAccessOverride = null;
    MonetizationRuntimeConfigService.instance.debugReset();
  }

  @visibleForTesting
  static void debugSetShowColdStartAdOverride(
    Future<bool> Function()? value,
  ) {
    _debugShowColdStartAdOverride = value;
  }

  @visibleForTesting
  static void debugSetEntitlementAccessOverride(
    Future<bool> Function({required bool forceRefresh})? value,
  ) {
    _debugEntitlementAccessOverride = value;
  }
}
