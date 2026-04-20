import 'dart:async';

import 'package:app_links/app_links.dart';

enum ReferralDeepLinkInvalidReason {
  unsupportedScheme,
  unsupportedHost,
  malformedOrMissingCode,
}

extension ReferralDeepLinkInvalidReasonValue on ReferralDeepLinkInvalidReason {
  String get analyticsValue {
    switch (this) {
      case ReferralDeepLinkInvalidReason.unsupportedScheme:
        return 'unsupported_scheme';
      case ReferralDeepLinkInvalidReason.unsupportedHost:
        return 'unsupported_host';
      case ReferralDeepLinkInvalidReason.malformedOrMissingCode:
        return 'malformed_or_missing_code';
    }
  }
}

class ReferralDeepLinkService {
  ReferralDeepLinkService._();

  static final ReferralDeepLinkService instance = ReferralDeepLinkService._();

  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _subscription;
  bool _started = false;
  static const Set<String> _referralQueryKeys = <String>{
    'ref',
    'referralcode',
    'code',
  };

  Future<void> start({
    required Future<void> Function(String referralCode, String source)
    onReferralCode,
    Future<void> Function(
      Uri uri,
      String source,
      ReferralDeepLinkInvalidReason reason,
    )?
    onInvalidReferralLink,
    Set<String>? allowedHosts,
  }) async {
    if (_started) {
      return;
    }
    final normalizedAllowedHosts = _normalizeHosts(allowedHosts);
    _started = true;

    try {
      final initialUri = await _appLinks.getInitialLink();
      if (initialUri != null) {
        await _handleIncomingUri(
          uri: initialUri,
          source: 'initial_link',
          onReferralCode: onReferralCode,
          onInvalidReferralLink: onInvalidReferralLink,
          allowedHosts: normalizedAllowedHosts,
        );
      }
    } catch (_) {
      // Keep startup resilient if deep-link plugin is unavailable.
    }

    try {
      _subscription = _appLinks.uriLinkStream.listen(
        (uri) {
          unawaited(
            _handleIncomingUri(
              uri: uri,
              source: 'stream_link',
              onReferralCode: onReferralCode,
              onInvalidReferralLink: onInvalidReferralLink,
              allowedHosts: normalizedAllowedHosts,
            ),
          );
        },
        onError: (_) {
          // Ignore malformed deep links to keep the app stable.
        },
        cancelOnError: false,
      );
    } catch (_) {
      _started = false;
    }
  }

  Future<void> _handleIncomingUri({
    required Uri uri,
    required String source,
    required Future<void> Function(String referralCode, String source)
    onReferralCode,
    required Set<String> allowedHosts,
    Future<void> Function(
      Uri uri,
      String source,
      ReferralDeepLinkInvalidReason reason,
    )?
    onInvalidReferralLink,
  }) async {
    final invalidReason = validateReferralUri(uri, allowedHosts: allowedHosts);
    if (invalidReason != null) {
      if (onInvalidReferralLink != null) {
        await onInvalidReferralLink(uri, source, invalidReason);
      }
      return;
    }

    final code = extractReferralCode(uri);
    if (code == null) {
      return;
    }
    await onReferralCode(code, source);
  }

  bool isReferralCandidateUri(Uri uri) {
    for (final key in uri.queryParameters.keys) {
      if (_referralQueryKeys.contains(key.trim().toLowerCase())) {
        return true;
      }
    }

    final normalizedSegments = uri.pathSegments
        .map((segment) => segment.trim().toLowerCase())
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    return normalizedSegments.contains('invite');
  }

  ReferralDeepLinkInvalidReason? validateReferralUri(
    Uri uri, {
    Set<String>? allowedHosts,
  }) {
    if (!isReferralCandidateUri(uri)) {
      return null;
    }

    if (uri.scheme.trim().toLowerCase() != 'https') {
      return ReferralDeepLinkInvalidReason.unsupportedScheme;
    }

    final normalizedAllowedHosts = _normalizeHosts(allowedHosts);
    final normalizedHost = uri.host.trim().toLowerCase();
    if (normalizedAllowedHosts.isNotEmpty &&
        !normalizedAllowedHosts.contains(normalizedHost)) {
      return ReferralDeepLinkInvalidReason.unsupportedHost;
    }

    if (extractReferralCode(uri) == null) {
      return ReferralDeepLinkInvalidReason.malformedOrMissingCode;
    }

    return null;
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    _started = false;
  }

  String? extractReferralCode(Uri uri) {
    final normalizedQuery = <String, String?>{};
    for (final entry in uri.queryParameters.entries) {
      normalizedQuery[entry.key.trim().toLowerCase()] = entry.value;
    }

    for (final key in _referralQueryKeys) {
      final candidate = _normalizeCode(normalizedQuery[key]);
      if (candidate != null) {
        return candidate;
      }
    }

    final segments = uri.pathSegments
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    for (var index = 0; index < segments.length; index += 1) {
      if (segments[index].toLowerCase() != 'invite') {
        continue;
      }
      if (index + 1 >= segments.length) {
        continue;
      }
      final candidate = _normalizeCode(segments[index + 1]);
      if (candidate != null) {
        return candidate;
      }
    }

    return null;
  }

  Set<String> _normalizeHosts(Set<String>? allowedHosts) {
    if (allowedHosts == null || allowedHosts.isEmpty) {
      return const <String>{};
    }
    return allowedHosts
        .map((host) => host.trim().toLowerCase())
        .where((host) => host.isNotEmpty)
        .toSet();
  }

  String? _normalizeCode(String? value) {
    final normalized = value?.trim().toUpperCase();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    if (normalized.length < 6 || normalized.length > 24) {
      return null;
    }
    if (!RegExp(r'^[A-Z0-9]+$').hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }
}
