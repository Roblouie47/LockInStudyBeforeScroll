import 'dart:async';

import 'package:flutter/foundation.dart';

import 'native_channel_service.dart';

class MonetizationRuntimeConfig {
  static const String googleTestAdmobAppId =
      'ca-app-pub-3940256099942544~3347511713';
  static const String googleTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/6300978111';
  static const String googleTestRewardedAdUnitId =
      'ca-app-pub-3940256099942544/5224354917';
  static const String googleTestAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/9257395921';
  static const String googleTestNativeAdUnitId =
      'ca-app-pub-3940256099942544/2247696110';
  static const String _googleTestPublisherId = 'ca-app-pub-3940256099942544';

  const MonetizationRuntimeConfig({
    required this.admobAndroidAppId,
    required this.bannerAdUnitId,
    required this.rewardedAdUnitId,
    required this.appOpenAdUnitId,
    this.nativeAdUnitId = '',
    required this.removeAdsProductId,
    required this.billingBackendBaseUrl,
    required this.billingBackendSigningPublicKeyB64,
    required this.playIntegrityCloudProjectNumber,
    required this.expectedReleaseSigningCertSha256,
    this.billingBackendTlsPins = '',
    this.appVersionCode = 0,
  });

  factory MonetizationRuntimeConfig.defaults() {
    const useReleaseDefaults = bool.fromEnvironment('dart.vm.product');
    const defaultAdmobAppId = useReleaseDefaults ? '' : googleTestAdmobAppId;
    const defaultBannerAdUnitId = useReleaseDefaults
        ? ''
        : googleTestBannerAdUnitId;
    const defaultRewardedAdUnitId = useReleaseDefaults
        ? ''
        : googleTestRewardedAdUnitId;
    const defaultAppOpenAdUnitId = useReleaseDefaults
        ? ''
        : googleTestAppOpenAdUnitId;
    const defaultNativeAdUnitId = '';

    return MonetizationRuntimeConfig(
      admobAndroidAppId: const String.fromEnvironment(
        'ADMOB_ANDROID_APP_ID',
        defaultValue: defaultAdmobAppId,
      ),
      bannerAdUnitId: const String.fromEnvironment(
        'ADMOB_ANDROID_BANNER_AD_UNIT_ID',
        defaultValue: defaultBannerAdUnitId,
      ),
      rewardedAdUnitId: const String.fromEnvironment(
        'ADMOB_ANDROID_REWARDED_AD_UNIT_ID',
        defaultValue: defaultRewardedAdUnitId,
      ),
      appOpenAdUnitId: const String.fromEnvironment(
        'ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID',
        defaultValue: defaultAppOpenAdUnitId,
      ),
      nativeAdUnitId: const String.fromEnvironment(
        'ADMOB_ANDROID_NATIVE_AD_UNIT_ID',
        defaultValue: defaultNativeAdUnitId,
      ),
      removeAdsProductId: const String.fromEnvironment(
        'REMOVE_ADS_PRODUCT_ID',
        defaultValue: 'remove_ads_99_php',
      ),
      billingBackendBaseUrl: const String.fromEnvironment(
        'BILLING_BACKEND_BASE_URL',
        defaultValue: '',
      ),
      billingBackendSigningPublicKeyB64: const String.fromEnvironment(
        'BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64',
        defaultValue: '',
      ),
      billingBackendTlsPins: const String.fromEnvironment(
        'BILLING_BACKEND_TLS_PINS',
        defaultValue: '',
      ),
      playIntegrityCloudProjectNumber: const int.fromEnvironment(
        'PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER',
        defaultValue: 0,
      ),
      expectedReleaseSigningCertSha256: const String.fromEnvironment(
        'EXPECTED_RELEASE_SIGNING_CERT_SHA256',
        defaultValue: '',
      ),
      appVersionCode: const int.fromEnvironment(
        'APP_VERSION_CODE',
        defaultValue: 0,
      ),
    );
  }

  final String admobAndroidAppId;
  final String bannerAdUnitId;
  final String rewardedAdUnitId;
  final String appOpenAdUnitId;
  final String nativeAdUnitId;
  final String removeAdsProductId;
  final String billingBackendBaseUrl;
  final String billingBackendSigningPublicKeyB64;
  final String billingBackendTlsPins;
  final int playIntegrityCloudProjectNumber;
  final String expectedReleaseSigningCertSha256;
  final int appVersionCode;

  static bool isGoogleSampleAdmobAppId(String value) {
    final normalized = value.trim();
    return normalized == googleTestAdmobAppId ||
        normalized.startsWith('$_googleTestPublisherId~');
  }

  static bool isGoogleSampleAdUnitId(String value) {
    final normalized = value.trim();
    return normalized == googleTestBannerAdUnitId ||
        normalized == googleTestRewardedAdUnitId ||
        normalized == googleTestAppOpenAdUnitId ||
      normalized == googleTestNativeAdUnitId ||
        normalized.startsWith('$_googleTestPublisherId/');
  }

  static String classifyAdUnitId(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      return 'missing';
    }
    return isGoogleSampleAdUnitId(normalized) ? 'google_test' : 'live';
  }

  bool get usesAnyLiveAdConfiguration {
    final configuredValues = <String>[
      admobAndroidAppId.trim(),
      bannerAdUnitId.trim(),
      rewardedAdUnitId.trim(),
      appOpenAdUnitId.trim(),
      nativeAdUnitId.trim(),
    ];
    return configuredValues.any((value) {
      if (value.isEmpty) {
        return false;
      }
      if (value.contains('~')) {
        return !isGoogleSampleAdmobAppId(value);
      }
      return !isGoogleSampleAdUnitId(value);
    });
  }

  MonetizationRuntimeConfig copyWith({
    String? admobAndroidAppId,
    String? bannerAdUnitId,
    String? rewardedAdUnitId,
    String? appOpenAdUnitId,
    String? nativeAdUnitId,
    String? removeAdsProductId,
    String? billingBackendBaseUrl,
    String? billingBackendSigningPublicKeyB64,
    String? billingBackendTlsPins,
    int? playIntegrityCloudProjectNumber,
    String? expectedReleaseSigningCertSha256,
    int? appVersionCode,
  }) {
    return MonetizationRuntimeConfig(
      admobAndroidAppId: admobAndroidAppId ?? this.admobAndroidAppId,
      bannerAdUnitId: bannerAdUnitId ?? this.bannerAdUnitId,
      rewardedAdUnitId: rewardedAdUnitId ?? this.rewardedAdUnitId,
      appOpenAdUnitId: appOpenAdUnitId ?? this.appOpenAdUnitId,
      nativeAdUnitId: nativeAdUnitId ?? this.nativeAdUnitId,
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
      appVersionCode: appVersionCode ?? this.appVersionCode,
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
      nativeAdUnitId: readString('nativeAdUnitId', fallback.nativeAdUnitId),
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
      appVersionCode: readInt('appVersionCode', fallback.appVersionCode),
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
