import 'dart:async';

import 'package:flutter/foundation.dart';

import 'native_channel_service.dart';

class MonetizationRuntimeConfig {
  const MonetizationRuntimeConfig({
    required this.admobAndroidAppId,
    required this.bannerAdUnitId,
    required this.rewardedAdUnitId,
    required this.appOpenAdUnitId,
    required this.removeAdsProductId,
    required this.billingBackendBaseUrl,
    required this.billingBackendSigningPublicKeyB64,
    required this.playIntegrityCloudProjectNumber,
    required this.expectedReleaseSigningCertSha256,
    this.billingBackendTlsPins = '',
  });

  factory MonetizationRuntimeConfig.defaults() {
    return const MonetizationRuntimeConfig(
      admobAndroidAppId: String.fromEnvironment(
        'ADMOB_ANDROID_APP_ID',
        defaultValue: 'ca-app-pub-3940256099942544~3347511713',
      ),
      bannerAdUnitId: String.fromEnvironment(
        'ADMOB_ANDROID_BANNER_AD_UNIT_ID',
        defaultValue: 'ca-app-pub-3940256099942544/6300978111',
      ),
      rewardedAdUnitId: String.fromEnvironment(
        'ADMOB_ANDROID_REWARDED_AD_UNIT_ID',
        defaultValue: 'ca-app-pub-3940256099942544/5224354917',
      ),
      appOpenAdUnitId: String.fromEnvironment(
        'ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID',
        defaultValue: 'ca-app-pub-3940256099942544/9257395921',
      ),
      removeAdsProductId: String.fromEnvironment(
        'REMOVE_ADS_PRODUCT_ID',
        defaultValue: 'remove_ads_99_php',
      ),
      billingBackendBaseUrl: String.fromEnvironment(
        'BILLING_BACKEND_BASE_URL',
        defaultValue: '',
      ),
      billingBackendSigningPublicKeyB64: String.fromEnvironment(
        'BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64',
        defaultValue: '',
      ),
      billingBackendTlsPins: String.fromEnvironment(
        'BILLING_BACKEND_TLS_PINS',
        defaultValue: '',
      ),
      playIntegrityCloudProjectNumber: int.fromEnvironment(
        'PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER',
        defaultValue: 0,
      ),
      expectedReleaseSigningCertSha256: String.fromEnvironment(
        'EXPECTED_RELEASE_SIGNING_CERT_SHA256',
        defaultValue: '',
      ),
    );
  }

  final String admobAndroidAppId;
  final String bannerAdUnitId;
  final String rewardedAdUnitId;
  final String appOpenAdUnitId;
  final String removeAdsProductId;
  final String billingBackendBaseUrl;
  final String billingBackendSigningPublicKeyB64;
  final String billingBackendTlsPins;
  final int playIntegrityCloudProjectNumber;
  final String expectedReleaseSigningCertSha256;

  MonetizationRuntimeConfig copyWith({
    String? admobAndroidAppId,
    String? bannerAdUnitId,
    String? rewardedAdUnitId,
    String? appOpenAdUnitId,
    String? removeAdsProductId,
    String? billingBackendBaseUrl,
    String? billingBackendSigningPublicKeyB64,
    String? billingBackendTlsPins,
    int? playIntegrityCloudProjectNumber,
    String? expectedReleaseSigningCertSha256,
  }) {
    return MonetizationRuntimeConfig(
      admobAndroidAppId: admobAndroidAppId ?? this.admobAndroidAppId,
      bannerAdUnitId: bannerAdUnitId ?? this.bannerAdUnitId,
      rewardedAdUnitId: rewardedAdUnitId ?? this.rewardedAdUnitId,
      appOpenAdUnitId: appOpenAdUnitId ?? this.appOpenAdUnitId,
      removeAdsProductId: removeAdsProductId ?? this.removeAdsProductId,
      billingBackendBaseUrl:
          billingBackendBaseUrl ?? this.billingBackendBaseUrl,
      billingBackendSigningPublicKeyB64:
          billingBackendSigningPublicKeyB64 ??
          this.billingBackendSigningPublicKeyB64,
      billingBackendTlsPins:
          billingBackendTlsPins ?? this.billingBackendTlsPins,
      playIntegrityCloudProjectNumber:
          playIntegrityCloudProjectNumber ??
          this.playIntegrityCloudProjectNumber,
      expectedReleaseSigningCertSha256:
          expectedReleaseSigningCertSha256 ??
          this.expectedReleaseSigningCertSha256,
    );
  }

  factory MonetizationRuntimeConfig.fromNativeMap(
    Map<String, dynamic> raw, {
    required MonetizationRuntimeConfig fallback,
  }) {
    String readString(String key, String current) {
      final value = (raw[key] as String?)?.trim();
      if (value == null || value.isEmpty) {
        return current;
      }
      return value;
    }

    int readInt(String key, int current) {
      final value = raw[key];
      if (value is num) {
        return value.toInt();
      }
      if (value is String) {
        return int.tryParse(value.trim()) ?? current;
      }
      return current;
    }

    return fallback.copyWith(
      admobAndroidAppId: readString(
        'admobAndroidAppId',
        fallback.admobAndroidAppId,
      ),
      bannerAdUnitId: readString('bannerAdUnitId', fallback.bannerAdUnitId),
      rewardedAdUnitId: readString(
        'rewardedAdUnitId',
        fallback.rewardedAdUnitId,
      ),
      appOpenAdUnitId: readString('appOpenAdUnitId', fallback.appOpenAdUnitId),
      removeAdsProductId: readString(
        'removeAdsProductId',
        fallback.removeAdsProductId,
      ),
      billingBackendBaseUrl: readString(
        'billingBackendBaseUrl',
        fallback.billingBackendBaseUrl,
      ),
      billingBackendSigningPublicKeyB64: readString(
        'billingBackendSigningPublicKeyB64',
        fallback.billingBackendSigningPublicKeyB64,
      ),
      billingBackendTlsPins: readString(
        'billingBackendTlsPins',
        fallback.billingBackendTlsPins,
      ),
      playIntegrityCloudProjectNumber: readInt(
        'playIntegrityCloudProjectNumber',
        fallback.playIntegrityCloudProjectNumber,
      ),
      expectedReleaseSigningCertSha256: readString(
        'expectedReleaseSigningCertSha256',
        fallback.expectedReleaseSigningCertSha256,
      ),
    );
  }
}

class MonetizationRuntimeConfigService {
  MonetizationRuntimeConfigService._();

  static final MonetizationRuntimeConfigService instance =
      MonetizationRuntimeConfigService._();

  MonetizationRuntimeConfig _config = MonetizationRuntimeConfig.defaults();
  Future<void>? _loading;
  bool get _testingOverridesEnabled => !kReleaseMode;

  MonetizationRuntimeConfig? _debugOverride;

  MonetizationRuntimeConfig get config => _debugOverride ?? _config;

  Future<void> ensureLoaded({bool forceRefresh = false}) async {
    if (_debugOverride != null) {
      return;
    }

    if (!forceRefresh && _loading != null) {
      return _loading!;
    }

    final completer = Completer<void>();
    _loading = completer.future;

    try {
      final defaults = MonetizationRuntimeConfig.defaults();
      final raw = await NativeChannelService.getMonetizationRuntimeConfig();
      _config = MonetizationRuntimeConfig.fromNativeMap(
        raw,
        fallback: defaults,
      );
      completer.complete();
    } catch (_) {
      _config = MonetizationRuntimeConfig.defaults();
      completer.complete();
    }
  }

  void debugSetOverride(MonetizationRuntimeConfig? value) {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugOverride = value;
  }

  void debugReset() {
    if (!_testingOverridesEnabled) {
      return;
    }
    _debugOverride = null;
    _config = MonetizationRuntimeConfig.defaults();
    _loading = null;
  }
}
