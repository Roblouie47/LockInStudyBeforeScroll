import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_consent_service.dart';
import 'admob_runtime_diagnostics_service.dart';
import 'billing_service.dart';
import 'monetization_runtime_config_service.dart';

class BannerAdService {
  BannerAdService._();

  static const String _googleTestAndroidBannerAdUnitId =
      'ca-app-pub-3940256099942544/6300978111';

  static bool _initialized = false;
  static Future<void>? _initializationFuture;
  static bool? _debugAndroidPlatformOverride;
  static bool _debugSkipSdkInitialization = false;

  static void _log(String message) {
    if (!kDebugMode) {
      return;
    }
    debugPrint('BannerAdService: $message');
  }

  static bool get _testingOverridesEnabled => !kReleaseMode;
  static bool get _isAndroidPlatform => _testingOverridesEnabled
      ? (_debugAndroidPlatformOverride ?? Platform.isAndroid)
      : Platform.isAndroid;

  static String get _androidBannerAdUnitId =>
      MonetizationRuntimeConfigService.instance.config.bannerAdUnitId;

  static String get bannerAdUnitId => _androidBannerAdUnitId;

  static bool get _hasConfiguredBannerAdUnit =>
      _androidBannerAdUnitId.trim().isNotEmpty &&
      _androidBannerAdUnitId != _googleTestAndroidBannerAdUnitId;

  static bool get _isProductionAdConfigMissing =>
      kReleaseMode && !_hasConfiguredBannerAdUnit;

  static Future<void> initialize() async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();
    if (_initialized || !_isAndroidPlatform || _isProductionAdConfigMissing) {
      return;
    }

    if (_testingOverridesEnabled && _debugSkipSdkInitialization) {
      _initialized = true;
      AdMobRuntimeDiagnosticsService.instance.logAdUnitSelection(
        format: 'banner',
        adUnitId: bannerAdUnitId,
      );
      _log('SDK initialize skipped by test override.');
      return;
    }

    if (!await AdConsentService.canRequestAds()) {
      return;
    }

    if (_initializationFuture != null) {
      _log('Awaiting in-flight MobileAds initialization.');
      await _initializationFuture;
      await AdMobRuntimeDiagnosticsService.instance
          .ensureReleaseSafeRequestConfiguration(caller: 'banner');
      AdMobRuntimeDiagnosticsService.instance.logAdUnitSelection(
        format: 'banner',
        adUnitId: bannerAdUnitId,
      );
      return;
    }

    _log('Starting MobileAds initialization.');
    _initializationFuture = _initializeSdk();
    try {
      await _initializationFuture;
      await AdMobRuntimeDiagnosticsService.instance
          .ensureReleaseSafeRequestConfiguration(caller: 'banner');
      AdMobRuntimeDiagnosticsService.instance.logAdUnitSelection(
        format: 'banner',
        adUnitId: bannerAdUnitId,
      );
    } finally {
      _initializationFuture = null;
    }
  }

  static Future<void> _initializeSdk() async {
    try {
      await MobileAds.instance.initialize();
      _initialized = true;
      _log('MobileAds initialization completed.');
    } catch (error) {
      _log('MobileAds initialization failed: $error');
      rethrow;
    }
  }

  static Future<bool> canShowBannerAds({
    bool refreshEntitlement = false,
  }) async {
    await MonetizationRuntimeConfigService.instance.ensureLoaded();

    if (!_isAndroidPlatform || _isProductionAdConfigMissing) {
      return false;
    }

    var hasEntitlementAccess = false;
    try {
      hasEntitlementAccess = await BillingService.hasEntitlementAccess(
        forceRefresh: refreshEntitlement,
      );
    } catch (_) {
      hasEntitlementAccess = BillingService.adFreeEntitlementActive;
    }

    if (hasEntitlementAccess) {
      return false;
    }

    if (!await AdConsentService.canRequestAds()) return false;
    await initialize();
    return true;
  }

  @visibleForTesting
  static void debugSetAndroidPlatformOverride(bool? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugAndroidPlatformOverride = value;
  }

  @visibleForTesting
  static void debugResetForTesting() {
    if (!_testingOverridesEnabled) {
      return;
    }
    _initialized = false;
    _initializationFuture = null;
    _debugAndroidPlatformOverride = null;
    _debugSkipSdkInitialization = false;
    MonetizationRuntimeConfigService.instance.debugReset();
  }

  @visibleForTesting
  static void debugSetSkipSdkInitialization(bool value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugSkipSdkInitialization = value;
  }

  static Future<AdSize?> adaptiveSizeForWidth(double availableWidth) async {
    final width = availableWidth.floor();
    if (width < 200) {
      return null;
    }

    try {
      final adaptive =
          await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(width);
      if (adaptive != null) {
        return adaptive;
      }
    } catch (_) {
      // Fall back to a fixed standard size if adaptive sizing is unavailable.
    }

    return width >= AdSize.banner.width ? AdSize.banner : null;
  }
}
