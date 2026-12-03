import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_consent_service.dart';
import 'admob_runtime_diagnostics_service.dart';
import 'ad_timing_policy.dart';
import 'app_launch_session_service.dart';
import 'billing_service.dart';
import 'monetization_runtime_config_service.dart';
import 'operational_event_service.dart';

class AppOpenAdService {
  AppOpenAdService._();

  // App-open ads are intentionally disabled. Keep service surface so other
  // ad formats can continue using shared monetization setup safely.
  static const bool _appOpenAdsEnabled = false;

  static const String _googleTestAndroidAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/9257395921';
  static const Duration appOpenAdDuration =
      AdTimingPolicy.appOpenPreferredDuration;
  static const Duration appOpenAdMaxDuration =
      AdTimingPolicy.appOpenMaxDuration;
  static const Duration _adLoadTimeout = Duration(seconds: 10);
  static const Duration _adShowTimeout = appOpenAdMaxDuration;
  static const Duration _adShowReadinessWait = Duration(milliseconds: 1200);
  static const Duration _appOpenAdMaxAge = Duration(hours: 4);
  static const Duration _retryAfterNoFill = Duration(seconds: 30);
  static const Duration _retryAfterLoadFailure = Duration(seconds: 12);
  static const String startupAdExplanation =
      'Startup continues directly with no launch ad.';

  static bool _initialized = false;
  static Future<void>? _initializationFuture;
  static bool _showingAd = false;
  static AppOpenAd? _appOpenAd;
  static DateTime? _appOpenAdLoadedAt;
  static Future<AppOpenAd?>? _adLoadFuture;
  static Timer? _adRetryTimer;
  static String? _lastLoadError;
  static Future<bool> Function()? _debugShowColdStartAdOverride;
  static Future<bool> Function({required bool forceRefresh})?
  _debugEntitlementAccessOverride;
  static bool _billingListenerAttached = false;
  static bool _adsSuppressedByEntitlement = false;
  static bool get _testingOverridesEnabled => !kReleaseMode;

  static bool get _hasConfiguredAppOpenAdUnit =>
      _androidAppOpenAdUnitId.trim().isNotEmpty &&
      _androidAppOpenAdUnitId != _googleTestAndroidAppOpenAdUnitId;
  static String get _androidAppOpenAdUnitId =>
      MonetizationRuntimeConfigService.instance.config.appOpenAdUnitId;
  static String get appOpenAdUnitId => _androidAppOpenAdUnitId;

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
      return BillingService.adFreeEntitlementActive;
    }
  }

  static bool get _isProductionAdConfigMissing =>
      kReleaseMode && !_hasConfiguredAppOpenAdUnit;

  static bool get _hasFreshCachedAd {
    final ad = _appOpenAd;
    final loadedAt = _appOpenAdLoadedAt;
    if (ad == null || loadedAt == null) {
      return false;
    }
    return DateTime.now().difference(loadedAt) < _appOpenAdMaxAge;
  }

  static Future<void> initializeForSession() async {
    if (!_appOpenAdsEnabled) {
      _cancelScheduledRetry();
      _disposeCachedAd();
      _detachBillingSnapshotListener();
      return;
    }
    AppLaunchSessionService.startSessionIfNeeded();
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    _attachBillingSnapshotListener();
    if (!Platform.isAndroid || _isProductionAdConfigMissing) {
      return;
    }
    if (_adsSuppressedByEntitlement) {
      _cancelScheduledRetry();
      _disposeCachedAd();
      return;
    }
    if (await _hasEntitlementAccess(forceRefresh: false)) {
      _cancelScheduledRetry();
      _disposeCachedAd();
      return;
    }

    if (!await AdConsentService.canRequestAds()) return;
    await _ensureMobileAdsInitialized();
    unawaited(_primeAdIfNeeded());
  }

  static void onLifecycleStateChanged(AppLifecycleState state) {
    if (!_appOpenAdsEnabled) {
      return;
    }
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
      if (!_showingAd) {
        unawaited(_primeAdIfNeeded());
      }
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
        _cancelScheduledRetry();
        _disposeCachedAd();
        unawaited(
          OperationalEventService.logEvent(
            'ad_enforcement_app_open_steady_active',
            fields: {
              'showing_ad': _showingAd,
              'has_cached_ad': _appOpenAd != null,
            },
          ),
        );
      }
      return;
    }

    _adsSuppressedByEntitlement = active;
    unawaited(
      OperationalEventService.logEvent(
        'ad_enforcement_app_open_transition',
        fields: {
          'ad_free_active': active,
          'showing_ad': _showingAd,
          'has_cached_ad': _appOpenAd != null,
        },
      ),
    );
    if (active) {
      _cancelScheduledRetry();
      _disposeCachedAd();
      unawaited(
        OperationalEventService.logEvent('ad_enforcement_app_open_suppressed'),
      );
      return;
    }
    if (!_showingAd) {
      unawaited(_primeAdIfNeeded());
      unawaited(
        OperationalEventService.logEvent(
          'ad_enforcement_app_open_unsuppressed_prime_requested',
        ),
      );
    }
  }

  static Future<bool> showOnColdStartIfEligible({
    VoidCallback? onBeforeAdShown,
    Duration explanationLeadIn = const Duration(milliseconds: 650),
  }) async {
    if (!_appOpenAdsEnabled) {
      return false;
    }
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

    if (!await AdConsentService.canRequestAds()) {
      _disposeCachedAd();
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

    final ad = await _obtainReadyAdForShow();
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
      unawaited(_primeAdIfNeeded());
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

    _detachCachedAd(ad);
    return _showAd(ad);
  }

  static Future<void> _ensureMobileAdsInitialized() async {
    if (_initialized) {
      await AdMobRuntimeDiagnosticsService.instance
          .ensureReleaseSafeRequestConfiguration(caller: 'app_open');
      return;
    }
    final inFlight = _initializationFuture;
    if (inFlight != null) {
      await inFlight;
      await AdMobRuntimeDiagnosticsService.instance
          .ensureReleaseSafeRequestConfiguration(caller: 'app_open');
      return;
    }

    final future = MobileAds.instance.initialize().then((_) {
      _initialized = true;
    });
    _initializationFuture = future;
    try {
      await future;
      await AdMobRuntimeDiagnosticsService.instance
          .ensureReleaseSafeRequestConfiguration(caller: 'app_open');
    } finally {
      if (identical(_initializationFuture, future)) {
        _initializationFuture = null;
      }
    }
  }

  static void _disposeCachedAd() {
    _appOpenAd?.dispose();
    _appOpenAd = null;
    _appOpenAdLoadedAt = null;
  }

  static void _detachCachedAd(AppOpenAd ad) {
    if (!identical(_appOpenAd, ad)) {
      return;
    }
    _appOpenAd = null;
    _appOpenAdLoadedAt = null;
  }

  static void _disposeStaleAdIfNeeded() {
    if (_appOpenAd == null || _hasFreshCachedAd) {
      return;
    }
    _debugLog(
      'Discarding stale app-open ad instance [adUnit=$appOpenAdUnitId]',
    );
    unawaited(
      OperationalEventService.logEvent(
        'app_open_ad_discarded_stale',
        fields: {'ad_unit_id': appOpenAdUnitId},
      ),
    );
    _disposeCachedAd();
  }

  static void _cancelScheduledRetry() {
    _adRetryTimer?.cancel();
    _adRetryTimer = null;
  }

  static void _scheduleRetryLoad({
    required Duration delay,
    required String reason,
  }) {
    if (_appOpenAd != null || _adsSuppressedByEntitlement) {
      return;
    }
    _adRetryTimer?.cancel();
    _debugLog(
      'Scheduling app-open ad retry in ${delay.inMilliseconds}ms '
      '[reason=$reason] [adUnit=$appOpenAdUnitId]',
    );
    _adRetryTimer = Timer(delay, () {
      _adRetryTimer = null;
      unawaited(_primeAdIfNeeded());
    });
  }

  static Future<AppOpenAd?> _obtainReadyAdForShow() async {
    _disposeStaleAdIfNeeded();
    if (_appOpenAd != null) {
      return _appOpenAd;
    }
    final loadFuture = _primeAdIfNeeded();
    return loadFuture.timeout(
      _adShowReadinessWait,
      onTimeout: () {
        _debugLog(
          'App-open ad readiness wait timed out '
          '[waitMs=${_adShowReadinessWait.inMilliseconds}] '
          '[adUnit=$appOpenAdUnitId]',
        );
        return null;
      },
    );
  }

  static Future<AppOpenAd?> _primeAdIfNeeded() async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    if (!Platform.isAndroid || _isProductionAdConfigMissing) {
      return null;
    }
    if (_adsSuppressedByEntitlement) {
      _cancelScheduledRetry();
      _disposeCachedAd();
      return null;
    }
    if (await _hasEntitlementAccess(forceRefresh: false)) {
      _cancelScheduledRetry();
      _disposeCachedAd();
      return null;
    }
    if (!await AdConsentService.canRequestAds()) {
      _disposeCachedAd();
      return null;
    }
    await _ensureMobileAdsInitialized();
    _disposeStaleAdIfNeeded();

    if (_appOpenAd != null) {
      return _appOpenAd;
    }
    final inFlight = _adLoadFuture;
    if (inFlight != null) {
      return inFlight;
    }
    return _loadAppOpenAd();
  }

  static Future<AppOpenAd?> _loadAppOpenAd() async {
    _disposeStaleAdIfNeeded();
    if (_appOpenAd != null) {
      return _appOpenAd;
    }
    final inFlight = _adLoadFuture;
    if (inFlight != null) {
      return inFlight;
    }

    _cancelScheduledRetry();
    final completer = Completer<AppOpenAd?>();
    var requestOpen = true;
    Timer? timeoutTimer;

    void finish(AppOpenAd? ad) {
      if (!requestOpen) {
        ad?.dispose();
        return;
      }
      requestOpen = false;
      timeoutTimer?.cancel();
      if (ad != null) {
        if (_adsSuppressedByEntitlement) {
          ad.dispose();
          if (!completer.isCompleted) {
            completer.complete(null);
          }
          return;
        }
        _disposeCachedAd();
        _appOpenAd = ad;
        _appOpenAdLoadedAt = DateTime.now();
        _lastLoadError = null;
      }
      if (!completer.isCompleted) {
        completer.complete(ad);
      }
    }

    timeoutTimer = Timer(_adLoadTimeout, () {
      if (!requestOpen) {
        return;
      }
      requestOpen = false;
      _lastLoadError = 'App-open ad load timed out.';
      _debugLog('App-open ad load timed out [adUnit=$appOpenAdUnitId]');
      unawaited(
        OperationalEventService.logEvent(
          'app_open_ad_load_timeout',
          fields: {'ad_unit_id': appOpenAdUnitId},
        ),
      );
      if (!completer.isCompleted) {
        completer.complete(null);
      }
      _scheduleRetryLoad(delay: _retryAfterLoadFailure, reason: 'timeout');
    });

    AdMobRuntimeDiagnosticsService.instance.logAdUnitSelection(
      format: 'app_open',
      adUnitId: appOpenAdUnitId,
    );
    AppOpenAd.load(
      adUnitId: appOpenAdUnitId,
      request: const AdRequest(),
      adLoadCallback: AppOpenAdLoadCallback(
        onAdLoaded: (ad) {
          if (!requestOpen) {
            ad.dispose();
            return;
          }
          finish(ad);
        },
        onAdFailedToLoad: (error) {
          if (!requestOpen) {
            return;
          }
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
          final retryDelay = error.code == 3
              ? _retryAfterNoFill
              : _retryAfterLoadFailure;
          _scheduleRetryLoad(
            delay: retryDelay,
            reason: error.code == 3 ? 'no_fill' : 'load_failed',
          );
          finish(null);
        },
      ),
    );

    final future = completer.future;
    _adLoadFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_adLoadFuture, future)) {
        _adLoadFuture = null;
      }
      timeoutTimer.cancel();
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
        unawaited(_primeAdIfNeeded());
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
    _cancelScheduledRetry();
    _disposeCachedAd();
    _detachBillingSnapshotListener();
    _initialized = false;
    _initializationFuture = null;
    _showingAd = false;
    _adLoadFuture = null;
    _lastLoadError = null;
    _adsSuppressedByEntitlement = false;
    _debugShowColdStartAdOverride = null;
    _debugEntitlementAccessOverride = null;
    MonetizationRuntimeConfigService.instance.debugReset();
  }

  @visibleForTesting
  static void debugSetShowColdStartAdOverride(Future<bool> Function()? value) {
    _debugShowColdStartAdOverride = value;
  }

  @visibleForTesting
  static void debugSetEntitlementAccessOverride(
    Future<bool> Function({required bool forceRefresh})? value,
  ) {
    _debugEntitlementAccessOverride = value;
  }
}
