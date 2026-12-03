import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

class AdConsentService {
  AdConsentService._();

  static Future<bool>? _update;
  static final ValueNotifier<int> privacyRevision = ValueNotifier<int>(0);

  static Future<bool> canRequestAds() async {
    // The Android ad services already reject other platforms. Tests exercise
    // their existing platform overrides without loading a native consent SDK.
    if (!Platform.isAndroid) return true;
    try {
      await (_update ??= _requestConsent());
      return await ConsentInformation.instance.canRequestAds();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _requestConsent() async {
    final updated = Completer<bool>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () => updated.complete(true),
      (_) => updated.complete(false),
    );
    return updated.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => false,
    );
  }

  static Future<bool> requestConsentForQuizAction() async {
    if (await canRequestAds()) return true;
    await _showConsentFormIfRequired();
    return canRequestAds();
  }

  static Future<bool> _showConsentFormIfRequired() async {
    if (!Platform.isAndroid) return false;
    try {
      final updated = await (_update ??= _requestConsent());
      if (!updated ||
          await ConsentInformation.instance.getConsentStatus() !=
              ConsentStatus.required) {
        return false;
      }
      FormError? error;
      await ConsentForm.loadAndShowConsentFormIfRequired(
        (result) => error = result,
      );
      return error == null;
    } catch (_) {
      return false;
    } finally {
      privacyRevision.value++;
    }
  }

  static Future<bool> needsPrivacyOptions() async {
    if (!Platform.isAndroid) return false;
    try {
      await (_update ??= _requestConsent());
      return await ConsentInformation.instance
              .getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> showPrivacyOptions() async {
    if (!await needsPrivacyOptions()) return _showConsentFormIfRequired();
    try {
      FormError? error;
      await ConsentForm.showPrivacyOptionsForm((result) => error = result);
      return error == null;
    } catch (_) {
      return false;
    } finally {
      privacyRevision.value++;
    }
  }
}
