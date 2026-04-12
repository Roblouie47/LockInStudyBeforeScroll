import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'monetization_runtime_config_service.dart';

class AdMobRuntimeDiagnosticsService {
  AdMobRuntimeDiagnosticsService._();

  static final AdMobRuntimeDiagnosticsService instance =
      AdMobRuntimeDiagnosticsService._();

  static const String _logName = 'lockin.ads';

  Future<void>? _requestConfigurationSync;
  RequestConfiguration? _lastKnownRequestConfiguration;
  final Set<String> _loggedSelections = <String>{};

  Future<void> ensureReleaseSafeRequestConfiguration({
    required String caller,
  }) async {
    final inFlight = _requestConfigurationSync;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _syncRequestConfiguration(caller: caller);
    _requestConfigurationSync = future;
    try {
      await future;
    } finally {
      if (identical(_requestConfigurationSync, future)) {
        _requestConfigurationSync = null;
      }
    }
  }

  Future<void> _syncRequestConfiguration({required String caller}) async {
    try {
      final current = await MobileAds.instance.getRequestConfiguration();
      _lastKnownRequestConfiguration = current;
      _logRequestConfiguration(
        caller: caller,
        configuration: current,
        stage: 'current',
      );

      if (!_shouldClearTestDeviceIds(current)) {
        return;
      }

      final updated = RequestConfiguration(
        maxAdContentRating: current.maxAdContentRating,
        tagForChildDirectedTreatment: current.tagForChildDirectedTreatment,
        tagForUnderAgeOfConsent: current.tagForUnderAgeOfConsent,
        testDeviceIds: const <String>[],
      );
      await MobileAds.instance.updateRequestConfiguration(updated);

      final refreshed = await MobileAds.instance.getRequestConfiguration();
      _lastKnownRequestConfiguration = refreshed;
      _logRequestConfiguration(
        caller: caller,
        configuration: refreshed,
        stage: 'updated',
      );
    } catch (error, stackTrace) {
      developer.log(
        'request_configuration_sync_failed caller=$caller error=$error',
        name: _logName,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void logAdUnitSelection({required String format, required String adUnitId}) {
    final entryKey = '$format:$adUnitId';
    if (!_loggedSelections.add(entryKey)) {
      return;
    }

    final config = MonetizationRuntimeConfigService.instance.config;
    final activeTestDeviceIds =
        _lastKnownRequestConfiguration?.testDeviceIds ?? const <String>[];

    developer.log(
      'ad_runtime_selection '
      'format=$format '
      'adUnitId=$adUnitId '
      'adUnitClass=${MonetizationRuntimeConfig.classifyAdUnitId(adUnitId)} '
      'release=$kReleaseMode '
      'requestTestDeviceIds=${activeTestDeviceIds.length} '
      'bannerConfig=${config.bannerAdUnitId} '
      'appOpenConfig=${config.appOpenAdUnitId} '
      'rewardedConfig=${config.rewardedAdUnitId}',
      name: _logName,
    );
  }

  bool _shouldClearTestDeviceIds(RequestConfiguration configuration) {
    final currentTestDeviceIds =
        configuration.testDeviceIds ?? const <String>[];
    if (currentTestDeviceIds.isEmpty) {
      return false;
    }

    if (kReleaseMode) {
      return true;
    }

    return MonetizationRuntimeConfigService
        .instance
        .config
        .usesAnyLiveAdConfiguration;
  }

  void _logRequestConfiguration({
    required String caller,
    required RequestConfiguration configuration,
    required String stage,
  }) {
    final activeTestDeviceIds = configuration.testDeviceIds ?? const <String>[];
    developer.log(
      'request_configuration_$stage '
      'caller=$caller '
      'release=$kReleaseMode '
      'testDeviceIds=${activeTestDeviceIds.length} '
      'cleared=${_shouldClearTestDeviceIds(configuration)}',
      name: _logName,
    );
  }
}
