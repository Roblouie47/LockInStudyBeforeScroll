import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_feature_config.dart';
import 'app_share_service.dart';
import 'operational_event_service.dart';
import 'pinned_http_client.dart';

enum CouponConsumePurpose { createQuizStep1, generateQuizStep4 }

extension CouponConsumePurposeX on CouponConsumePurpose {
  String get apiValue {
    switch (this) {
      case CouponConsumePurpose.createQuizStep1:
        return 'create_quiz_step1';
      case CouponConsumePurpose.generateQuizStep4:
        return 'generate_quiz_step4';
    }
  }

  String get analyticsEvent {
    switch (this) {
      case CouponConsumePurpose.createQuizStep1:
        return 'coupon_applied_create_quiz_step1';
      case CouponConsumePurpose.generateQuizStep4:
        return 'coupon_applied_generate_quiz_step4';
    }
  }
}

CouponConsumePurpose? couponConsumePurposeFromApiValue(String value) {
  switch (value.trim()) {
    case 'create_quiz_step1':
      return CouponConsumePurpose.createQuizStep1;
    case 'generate_quiz_step4':
      return CouponConsumePurpose.generateQuizStep4;
    default:
      return null;
  }
}

enum ReferralLeaderboardPeriod { weekly, allTime }

extension ReferralLeaderboardPeriodX on ReferralLeaderboardPeriod {
  String get apiValue {
    switch (this) {
      case ReferralLeaderboardPeriod.weekly:
        return 'weekly';
      case ReferralLeaderboardPeriod.allTime:
        return 'all_time';
    }
  }

  String get label {
    switch (this) {
      case ReferralLeaderboardPeriod.weekly:
        return 'Weekly';
      case ReferralLeaderboardPeriod.allTime:
        return 'All Time';
    }
  }
}

ReferralLeaderboardPeriod referralLeaderboardPeriodFromApiValue(String value) {
  switch (value.trim().toLowerCase()) {
    case 'all_time':
      return ReferralLeaderboardPeriod.allTime;
    default:
      return ReferralLeaderboardPeriod.weekly;
  }
}

@immutable
class ReferralLeaderboardEntry {
  const ReferralLeaderboardEntry({
    required this.rank,
    required this.userId,
    required this.displayName,
    required this.avatarUrl,
    required this.score,
    required this.isCurrentUser,
  });

  final int rank;
  final String userId;
  final String displayName;
  final String? avatarUrl;
  final int score;
  final bool isCurrentUser;
}

@immutable
class ReferralLeaderboardMe {
  const ReferralLeaderboardMe({
    required this.rank,
    required this.userId,
    required this.displayName,
    required this.avatarUrl,
    required this.score,
    required this.percentile,
  });

  final int rank;
  final String userId;
  final String displayName;
  final String? avatarUrl;
  final int score;
  final int percentile;
}

@immutable
class ReferralLeaderboardSnapshot {
  const ReferralLeaderboardSnapshot({
    required this.period,
    required this.updatedAt,
    required this.top,
    required this.me,
  });

  final ReferralLeaderboardPeriod period;
  final DateTime updatedAt;
  final List<ReferralLeaderboardEntry> top;
  final ReferralLeaderboardMe me;
}

@immutable
class DisplayNameSetResult {
  const DisplayNameSetResult({required this.ok, this.displayName, this.error});

  final bool ok;
  final String? displayName;
  final String? error;
}

@immutable
class ReferralCouponSnapshot {
  const ReferralCouponSnapshot({
    required this.initializing,
    required this.authenticated,
    required this.couponBalance,
    required this.invites,
    required this.successfulReferrals,
    this.userId,
    this.googleSub,
    this.displayName,
    this.referralCode,
    this.referralLink,
    this.pendingReferralCode,
    this.lastError,
    this.lastSyncedAt,
  });

  final bool initializing;
  final bool authenticated;
  final String? userId;
  final String? googleSub;
  final String? displayName;
  final String? referralCode;
  final String? referralLink;
  final int couponBalance;
  final int invites;
  final int successfulReferrals;
  final String? pendingReferralCode;
  final String? lastError;
  final DateTime? lastSyncedAt;

  static const ReferralCouponSnapshot initial = ReferralCouponSnapshot(
    initializing: false,
    authenticated: false,
    couponBalance: 0,
    invites: 0,
    successfulReferrals: 0,
  );

  bool get requiresDisplayNameSetup {
    if (!authenticated) {
      return false;
    }
    final normalized = displayName?.trim() ?? '';
    return normalized.isEmpty;
  }

  ReferralCouponSnapshot copyWith({
    bool? initializing,
    bool? authenticated,
    Object? userId = _noValue,
    Object? googleSub = _noValue,
    Object? displayName = _noValue,
    Object? referralCode = _noValue,
    Object? referralLink = _noValue,
    int? couponBalance,
    int? invites,
    int? successfulReferrals,
    Object? pendingReferralCode = _noValue,
    Object? lastError = _noValue,
    Object? lastSyncedAt = _noValue,
  }) {
    return ReferralCouponSnapshot(
      initializing: initializing ?? this.initializing,
      authenticated: authenticated ?? this.authenticated,
      userId: identical(userId, _noValue) ? this.userId : userId as String?,
      googleSub: identical(googleSub, _noValue)
          ? this.googleSub
          : googleSub as String?,
      displayName: identical(displayName, _noValue)
          ? this.displayName
          : displayName as String?,
      referralCode: identical(referralCode, _noValue)
          ? this.referralCode
          : referralCode as String?,
      referralLink: identical(referralLink, _noValue)
          ? this.referralLink
          : referralLink as String?,
      couponBalance: couponBalance ?? this.couponBalance,
      invites: invites ?? this.invites,
      successfulReferrals: successfulReferrals ?? this.successfulReferrals,
      pendingReferralCode: identical(pendingReferralCode, _noValue)
          ? this.pendingReferralCode
          : pendingReferralCode as String?,
      lastError: identical(lastError, _noValue)
          ? this.lastError
          : lastError as String?,
      lastSyncedAt: identical(lastSyncedAt, _noValue)
          ? this.lastSyncedAt
          : lastSyncedAt as DateTime?,
    );
  }
}

@immutable
class CouponConsumeResult {
  const CouponConsumeResult({
    required this.consumed,
    required this.remainingBalance,
    this.transactionId,
    this.message,
    this.usedFallback = false,
  });

  final bool consumed;
  final int remainingBalance;
  final String? transactionId;
  final String? message;
  final bool usedFallback;

  factory CouponConsumeResult.notConsumed({
    required int remainingBalance,
    String? message,
    bool usedFallback = false,
  }) {
    return CouponConsumeResult(
      consumed: false,
      remainingBalance: remainingBalance,
      message: message,
      usedFallback: usedFallback,
    );
  }
}

@immutable
class CouponCreationRefundResult {
  const CouponCreationRefundResult({
    required this.refunded,
    required this.status,
    required this.balance,
    required this.requestId,
    this.transactionId,
    this.queuedForRetry = false,
  });

  final bool refunded;
  final String status;
  final int balance;
  final String requestId;
  final String? transactionId;
  final bool queuedForRetry;
}

@immutable
class CouponCreationCompletionResult {
  const CouponCreationCompletionResult({
    required this.completed,
    required this.status,
    required this.requestId,
    this.queuedForRetry = false,
  });

  final bool completed;
  final String status;
  final String requestId;
  final bool queuedForRetry;
}

@immutable
class ReferralRedeemResult {
  const ReferralRedeemResult({required this.status, this.reason});

  final String status;
  final String? reason;
}

class ReferralCouponService {
  ReferralCouponService._();

  static final ReferralCouponService instance = ReferralCouponService._();

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static const String _secureSessionTokenKey =
      'referral_coupon_session_token_v1';
  static const String _pendingReferralCodeKey =
      'referral_coupon_pending_code_v1';
  static const String _pendingReferralRequestIdKey =
      'referral_coupon_pending_request_id_v1';
  static const String _pendingConsumeStep1RequestIdKey =
      'referral_coupon_pending_consume_step1_request_id_v1';
  static const String _pendingConsumeStep1DraftIdKey =
      'referral_coupon_pending_consume_step1_draft_id_v1';
  static const String _pendingConsumeStep1CreationSessionIdKey =
      'referral_coupon_pending_consume_step1_creation_session_id_v1';
  static const String _pendingConsumeStep4RequestIdKey =
      'referral_coupon_pending_consume_step4_request_id_v1';
  static const String _pendingConsumeStep4DraftIdKey =
      'referral_coupon_pending_consume_step4_draft_id_v1';
  static const String _pendingConsumeStep4CreationSessionIdKey =
      'referral_coupon_pending_consume_step4_creation_session_id_v1';
  static const String _suppressSilentSignInKey =
      'referral_suppress_silent_sign_in_v1';
  static const String activeCreationCouponSessionStateKey =
      'upload_active_creation_coupon_session_v1';
  static const String _pendingCreationCouponActionsKey =
      'referral_coupon_pending_creation_actions_v1';
  static const int _displayNameMinLength = 3;
  static const int _displayNameMaxLength = 24;
  static final RegExp _uuidV4Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  static final RegExp _displayNamePattern = RegExp(
    r"^[A-Za-z0-9 .,'!?()\-_:;@#&]+$",
  );

  final ValueNotifier<ReferralCouponSnapshot> _snapshotNotifier =
      ValueNotifier<ReferralCouponSnapshot>(ReferralCouponSnapshot.initial);
  final Map<String, Future<CouponConsumeResult>> _consumeInFlightByPurpose =
      <String, Future<CouponConsumeResult>>{};
  final Map<String, Future<CouponCreationRefundResult>>
  _refundInFlightBySessionPurpose =
      <String, Future<CouponCreationRefundResult>>{};
  final Map<String, Future<CouponCreationCompletionResult>>
  _completeInFlightBySessionPurpose =
      <String, Future<CouponCreationCompletionResult>>{};
  final Map<String, String> _secureMemoryFallback = <String, String>{};
  final Random _secureRandom = Random.secure();

  Future<void>? _initializationFuture;
  Future<void>? _creationCouponActionFlushFuture;
  GoogleSignIn? _googleSignIn;

  Future<CouponConsumeResult> Function({
    required CouponConsumePurpose purpose,
    String? quizDraftId,
  })?
  _debugConsumeOverride;

  Future<CouponCreationRefundResult> Function({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    required String reason,
    required String requestId,
  })?
  _debugRefundOverride;

  Future<CouponCreationCompletionResult> Function({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    required String reason,
    required String requestId,
  })?
  _debugCompletionOverride;

  Future<DisplayNameSetResult> Function(String displayName)?
  _debugDisplayNameSetOverride;

  Future<ReferralLeaderboardSnapshot> Function({
    required ReferralLeaderboardPeriod period,
    required int limit,
  })?
  _debugLeaderboardFetchOverride;

  bool? _debugServiceEnabledOverride;
  Future<bool> Function(String message, String? subject)? _debugShareOverride;

  ValueListenable<ReferralCouponSnapshot> get snapshotListenable =>
      _snapshotNotifier;
  ReferralCouponSnapshot get currentSnapshot => _snapshotNotifier.value;

  bool get _isAndroidPlatform => Platform.isAndroid;

  bool get isAvailable {
    final debugOverride = _debugServiceEnabledOverride;
    if (debugOverride != null) {
      return debugOverride;
    }
    if (!_isAndroidPlatform) {
      return false;
    }
    final backend = _resolveBackendBaseUri();
    if (backend == null) {
      return false;
    }
    if (!kReleaseMode) {
      return true;
    }
    final deletionPage = AppFeatureConfig.parsePublicHttpsUrl(
      AppFeatureConfig.accountDeletionUrl,
    );
    final policyPage = AppFeatureConfig.parsePublicHttpsUrl(
      AppFeatureConfig.privacyPolicyUrl,
    );
    return AppFeatureConfig.googleSignInServerClientId.trim().isNotEmpty &&
        deletionPage != null &&
        policyPage != null &&
        PinnedHttpClient.parseSha256Pins(
          AppFeatureConfig.referralBackendTlsPins,
        ).isNotEmpty;
  }

  Future<void> initializeOnStartup({bool forceRefresh = false}) {
    if (!isAvailable) {
      _setSnapshot(
        currentSnapshot.copyWith(authenticated: false, lastError: null),
      );
      return Future<void>.value();
    }

    if (!forceRefresh) {
      final inFlight = _initializationFuture;
      if (inFlight != null) {
        return inFlight;
      }
    }

    final operation = _initializeOnStartupInternal();
    _initializationFuture = operation;
    return operation.whenComplete(() {
      if (identical(_initializationFuture, operation)) {
        _initializationFuture = null;
      }
    });
  }

  Future<void> _initializeOnStartupInternal() async {
    _setSnapshot(currentSnapshot.copyWith(initializing: true, lastError: null));

    try {
      final pendingCode = await _readPendingReferralCode();
      if (pendingCode != null) {
        _setSnapshot(
          currentSnapshot.copyWith(pendingReferralCode: pendingCode),
        );
      }

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_suppressSilentSignInKey) == true) {
        return;
      }

      final account = await _signInSilently();
      if (account == null) {
        _setSnapshot(
          currentSnapshot.copyWith(
            initializing: false,
            authenticated: false,
            userId: null,
            googleSub: null,
            displayName: null,
            referralCode: null,
            referralLink: null,
          ),
        );
        return;
      }

      final idToken = await _resolveGoogleIdToken(account);
      if (idToken == null) {
        _setSnapshot(
          currentSnapshot.copyWith(
            initializing: false,
            authenticated: false,
            lastError:
                'Google Play identity is available but no ID token was returned.',
          ),
        );
        return;
      }

      final auth = await _authenticateWithBackend(idToken);
      if (auth == null) {
        _setSnapshot(
          currentSnapshot.copyWith(
            initializing: false,
            authenticated: false,
            lastError: 'Could not authenticate referral account right now.',
          ),
        );
        return;
      }

      await _writeSecure(_secureSessionTokenKey, auth.sessionToken);
      _setSnapshot(
        currentSnapshot.copyWith(
          initializing: true,
          authenticated: true,
          userId: auth.userId,
          googleSub: auth.googleSub,
          displayName: auth.displayName,
          referralCode: auth.referralCode,
          lastError: null,
        ),
      );

      await _refreshReferralAndCouponState(sessionToken: auth.sessionToken);
      await redeemPendingReferralIfPossible(source: 'startup_restore');
      await processPendingCreationCouponActions();
    } catch (_) {
      _setSnapshot(
        currentSnapshot.copyWith(
          initializing: false,
          authenticated: false,
          lastError:
              'Referral service startup failed. You can retry from Share.',
        ),
      );
    } finally {
      _setSnapshot(currentSnapshot.copyWith(initializing: false));
    }
  }

  Future<bool> signInInteractive() async {
    if (!isAvailable) {
      return false;
    }

    _setSnapshot(currentSnapshot.copyWith(initializing: true, lastError: null));

    try {
      final account = await _signInInteractive();
      if (account == null) {
        _setSnapshot(currentSnapshot.copyWith(initializing: false));
        return false;
      }

      final idToken = await _resolveGoogleIdToken(account);
      if (idToken == null) {
        _setSnapshot(
          currentSnapshot.copyWith(
            initializing: false,
            authenticated: false,
            lastError: 'Google sign-in succeeded but no ID token was returned.',
          ),
        );
        return false;
      }

      final auth = await _authenticateWithBackend(idToken);
      if (auth == null) {
        _setSnapshot(
          currentSnapshot.copyWith(
            initializing: false,
            authenticated: false,
            lastError: 'Could not authenticate referral account right now.',
          ),
        );
        return false;
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_suppressSilentSignInKey);
      await _writeSecure(_secureSessionTokenKey, auth.sessionToken);
      _setSnapshot(
        currentSnapshot.copyWith(
          initializing: true,
          authenticated: true,
          userId: auth.userId,
          googleSub: auth.googleSub,
          displayName: auth.displayName,
          referralCode: auth.referralCode,
          lastError: null,
        ),
      );
      await _refreshReferralAndCouponState(sessionToken: auth.sessionToken);
      await redeemPendingReferralIfPossible(source: 'interactive_sign_in');
      await processPendingCreationCouponActions();
      return true;
    } catch (_) {
      _setSnapshot(
        currentSnapshot.copyWith(
          initializing: false,
          lastError: 'Google sign-in failed. Please try again.',
        ),
      );
      return false;
    } finally {
      _setSnapshot(currentSnapshot.copyWith(initializing: false));
    }
  }

  Future<void> signOut() async {
    try {
      await _googleSignInInstance.signOut();
    } catch (_) {
      // Best-effort sign-out.
    }
    await _deleteSecure(_secureSessionTokenKey);
    _setSnapshot(ReferralCouponSnapshot.initial.copyWith(lastError: null));
  }

  Future<bool> deleteAccount() async {
    if (!isAvailable || !currentSnapshot.authenticated) {
      return false;
    }
    final sessionToken = await _readSecure(_secureSessionTokenKey);
    if (sessionToken == null || sessionToken.isEmpty) {
      return false;
    }
    final account = await _signInSilently() ?? await _signInInteractive();
    if (account == null) {
      return false;
    }
    final idToken = await _resolveGoogleIdToken(account);
    if (idToken == null) {
      return false;
    }
    try {
      await _requestJson(
        method: 'DELETE',
        endpointPath: '/me',
        sessionToken: sessionToken,
        body: {'idToken': idToken},
      );
    } catch (_) {
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_suppressSilentSignInKey, true);
    await signOut();
    for (final key in [
      _pendingReferralCodeKey,
      _pendingReferralRequestIdKey,
      _pendingConsumeStep1RequestIdKey,
      _pendingConsumeStep1DraftIdKey,
      _pendingConsumeStep1CreationSessionIdKey,
      _pendingConsumeStep4RequestIdKey,
      _pendingConsumeStep4DraftIdKey,
      _pendingConsumeStep4CreationSessionIdKey,
      _pendingCreationCouponActionsKey,
      activeCreationCouponSessionStateKey,
    ]) {
      await prefs.remove(key);
    }
    return true;
  }

  String? validateDisplayNameInput(String value) {
    final normalized = value.trim();
    if (normalized.length < _displayNameMinLength ||
        normalized.length > _displayNameMaxLength) {
      return 'Display name must be 3-24 characters.';
    }
    if (!_displayNamePattern.hasMatch(normalized)) {
      return 'Use English letters, numbers, spaces, or basic punctuation only.';
    }
    return null;
  }

  Future<DisplayNameSetResult> setDisplayName(String displayName) async {
    final normalized = displayName.trim();
    final validationError = validateDisplayNameInput(normalized);
    if (validationError != null) {
      return DisplayNameSetResult(ok: false, error: validationError);
    }

    final debugOverride = _debugDisplayNameSetOverride;
    if (debugOverride != null) {
      final result = await debugOverride(normalized);
      if (result.ok && (result.displayName?.trim().isNotEmpty ?? false)) {
        _setSnapshot(
          currentSnapshot.copyWith(
            displayName: result.displayName?.trim(),
            lastError: null,
            lastSyncedAt: DateTime.now(),
          ),
        );
      }
      return result;
    }

    if (!isAvailable) {
      return const DisplayNameSetResult(
        ok: false,
        error: 'Referral service is unavailable right now.',
      );
    }

    var sessionToken = await _readSecure(_secureSessionTokenKey);
    if (sessionToken == null || sessionToken.isEmpty) {
      await initializeOnStartup(forceRefresh: true);
      sessionToken = await _readSecure(_secureSessionTokenKey);
    }

    if (sessionToken == null || sessionToken.isEmpty) {
      return const DisplayNameSetResult(
        ok: false,
        error: 'Sign in with Google is required first.',
      );
    }

    try {
      final response = await _requestJson(
        method: 'POST',
        endpointPath: '/me/display-name',
        sessionToken: sessionToken,
        body: {'displayName': normalized},
      );

      final saved = (response['displayName'] as String?)?.trim();
      if (saved == null || saved.isEmpty) {
        return const DisplayNameSetResult(
          ok: false,
          error: 'Could not save display name right now.',
        );
      }

      _setSnapshot(
        currentSnapshot.copyWith(
          displayName: saved,
          lastError: null,
          lastSyncedAt: DateTime.now(),
        ),
      );

      await OperationalEventService.logEvent(
        'display_name_set',
        fields: {
          'userId': currentSnapshot.userId,
          'displayName': saved,
          'timestamp': DateTime.now().toIso8601String(),
        },
      );

      return DisplayNameSetResult(ok: true, displayName: saved);
    } catch (_) {
      return const DisplayNameSetResult(
        ok: false,
        error: 'Could not save display name right now.',
      );
    }
  }

  Future<ReferralLeaderboardSnapshot> fetchReferralLeaderboard({
    ReferralLeaderboardPeriod period = ReferralLeaderboardPeriod.weekly,
    int limit = 50,
  }) async {
    final safeLimit = limit.clamp(1, 50).toInt();

    final debugOverride = _debugLeaderboardFetchOverride;
    if (debugOverride != null) {
      return debugOverride(period: period, limit: safeLimit);
    }

    if (!isAvailable) {
      throw StateError('Referral service is unavailable.');
    }

    var sessionToken = await _readSecure(_secureSessionTokenKey);
    if (sessionToken == null || sessionToken.isEmpty) {
      await initializeOnStartup(forceRefresh: true);
      sessionToken = await _readSecure(_secureSessionTokenKey);
    }

    if (sessionToken == null || sessionToken.isEmpty) {
      throw StateError('Sign in with Google is required first.');
    }

    final response = await _requestJson(
      method: 'GET',
      endpointPath: '/leaderboard/referrals',
      sessionToken: sessionToken,
      queryParameters: <String, String>{
        'period': period.apiValue,
        'limit': '$safeLimit',
      },
    );

    final parsedPeriod = referralLeaderboardPeriodFromApiValue(
      '${response['period'] ?? period.apiValue}',
    );
    final updatedAt =
        DateTime.tryParse('${response['updatedAt'] ?? ''}') ?? DateTime.now();

    final rawTop = (response['top'] as List?) ?? const <dynamic>[];
    final top = rawTop
        .whereType<Map>()
        .map((entry) {
          final map = Map<String, dynamic>.from(entry.cast<String, dynamic>());
          return ReferralLeaderboardEntry(
            rank: (map['rank'] as num?)?.toInt() ?? 0,
            userId: '${map['userId'] ?? ''}',
            displayName: _normalizeLeaderboardDisplayName(
              map['displayName'],
              fallback: 'Learner',
            ),
            avatarUrl: (map['avatarUrl'] as String?)?.trim(),
            score: (map['score'] as num?)?.toInt() ?? 0,
            isCurrentUser: map['isCurrentUser'] == true,
          );
        })
        .toList(growable: false);

    final meMap =
        (response['me'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final me = ReferralLeaderboardMe(
      rank: (meMap['rank'] as num?)?.toInt() ?? 1,
      userId: '${meMap['userId'] ?? (currentSnapshot.userId ?? '')}',
      displayName: _normalizeLeaderboardDisplayName(
        meMap['displayName'],
        fallback: (currentSnapshot.displayName?.trim().isNotEmpty ?? false)
            ? currentSnapshot.displayName!.trim()
            : 'You',
      ),
      avatarUrl: (meMap['avatarUrl'] as String?)?.trim(),
      score: (meMap['score'] as num?)?.toInt() ?? 0,
      percentile: (meMap['percentile'] as num?)?.toInt() ?? 100,
    );

    return ReferralLeaderboardSnapshot(
      period: parsedPeriod,
      updatedAt: updatedAt,
      top: top,
      me: me,
    );
  }

  Future<bool> shareReferralLink() async {
    if (!isAvailable) {
      return false;
    }

    final debugShare = _debugShareOverride;
    if (debugShare != null && currentSnapshot.authenticated) {
      final existingCode = currentSnapshot.referralCode?.trim();
      final existingLink = currentSnapshot.referralLink?.trim();
      if (existingCode != null &&
          existingCode.isNotEmpty &&
          existingLink != null &&
          existingLink.isNotEmpty) {
        final shareMessage =
            'Join me on LockIn: Study Before Scroll. Use my referral code $existingCode and start here: $existingLink';
        final shared = await debugShare(shareMessage, 'LockIn referral invite');
        await OperationalEventService.logEvent(
          'referral_link_shared',
          fields: {
            'userId': currentSnapshot.userId,
            'referralCode': existingCode,
            'result': shared ? 'shared' : 'unavailable',
            'timestamp': DateTime.now().toIso8601String(),
          },
        );
        return shared;
      }
    }

    if (!currentSnapshot.authenticated) {
      final signedIn = await signInInteractive();
      if (!signedIn) {
        return false;
      }
    }

    final sessionToken = await _readSecure(_secureSessionTokenKey);
    if (sessionToken == null || sessionToken.isEmpty) {
      return false;
    }

    await _refreshReferralAndCouponState(sessionToken: sessionToken);
    final snapshot = currentSnapshot;
    final referralLink = snapshot.referralLink?.trim();
    final referralCode = snapshot.referralCode?.trim();
    if (referralLink == null ||
        referralLink.isEmpty ||
        referralCode == null ||
        referralCode.isEmpty) {
      return false;
    }

    final shareMessage =
        'Join me on LockIn: Study Before Scroll. Use my referral code $referralCode and start here: $referralLink';

    final shared = debugShare != null
        ? await debugShare(shareMessage, 'LockIn referral invite')
        : await AppShareService.shareText(
            message: shareMessage,
            subject: 'LockIn referral invite',
          );

    await OperationalEventService.logEvent(
      'referral_link_shared',
      fields: {
        'userId': snapshot.userId,
        'referralCode': referralCode,
        'result': shared ? 'shared' : 'unavailable',
        'timestamp': DateTime.now().toIso8601String(),
      },
    );

    return shared;
  }

  Future<void> handleIncomingReferralCode(
    String referralCode, {
    required String source,
  }) async {
    final normalizedCode = _normalizeReferralCode(referralCode);
    if (normalizedCode == null) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final existingCode = prefs.getString(_pendingReferralCodeKey)?.trim();
    if (existingCode != normalizedCode) {
      await prefs.setString(_pendingReferralCodeKey, normalizedCode);
      await prefs.setString(_pendingReferralRequestIdKey, _newRequestId());
    }

    _setSnapshot(currentSnapshot.copyWith(pendingReferralCode: normalizedCode));

    await OperationalEventService.logEvent(
      'referral_link_opened',
      fields: {
        'userId': currentSnapshot.userId,
        'referralCode': normalizedCode,
        'source': source,
        'timestamp': DateTime.now().toIso8601String(),
      },
    );

    await redeemPendingReferralIfPossible(source: source);
  }

  Future<ReferralRedeemResult?> redeemPendingReferralIfPossible({
    required String source,
  }) async {
    if (!isAvailable) {
      return null;
    }

    final pendingCode = await _readPendingReferralCode();
    if (pendingCode == null) {
      _setSnapshot(currentSnapshot.copyWith(pendingReferralCode: null));
      return null;
    }

    final sessionToken = await _readSecure(_secureSessionTokenKey);
    if (sessionToken == null || sessionToken.isEmpty) {
      _setSnapshot(currentSnapshot.copyWith(pendingReferralCode: pendingCode));
      return const ReferralRedeemResult(
        status: 'deferred',
        reason: 'missing_session',
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final requestId =
        prefs.getString(_pendingReferralRequestIdKey)?.trim() ??
        _newRequestId();
    await prefs.setString(_pendingReferralRequestIdKey, requestId);

    try {
      final response = await _requestJson(
        method: 'POST',
        endpointPath: '/referrals/redeem',
        sessionToken: sessionToken,
        body: {'referralCode': pendingCode, 'requestId': requestId},
      );

      final status = (response['status'] as String?)?.trim() ?? 'rejected';
      final reason = (response['reason'] as String?)?.trim();

      await OperationalEventService.logEvent(
        'referral_redeemed',
        fields: {
          'userId': currentSnapshot.userId,
          'referralCode': pendingCode,
          'result': status,
          'reason': reason,
          'source': source,
          'timestamp': DateTime.now().toIso8601String(),
        },
      );

      if (status == 'accepted' ||
          status == 'rejected' ||
          status == 'already_redeemed') {
        await prefs.remove(_pendingReferralCodeKey);
        await prefs.remove(_pendingReferralRequestIdKey);
        _setSnapshot(currentSnapshot.copyWith(pendingReferralCode: null));
      }

      await _refreshReferralAndCouponState(sessionToken: sessionToken);
      return ReferralRedeemResult(status: status, reason: reason);
    } catch (_) {
      _setSnapshot(currentSnapshot.copyWith(pendingReferralCode: pendingCode));
      return const ReferralRedeemResult(
        status: 'deferred',
        reason: 'network_or_server_error',
      );
    }
  }

  Future<CouponConsumeResult> consumeCoupon({
    required CouponConsumePurpose purpose,
    String? quizDraftId,
    String? creationSessionId,
  }) async {
    final debugOverride = _debugConsumeOverride;
    if (debugOverride != null) {
      return debugOverride(purpose: purpose, quizDraftId: quizDraftId);
    }

    if (!isAvailable) {
      return CouponConsumeResult.notConsumed(
        remainingBalance: currentSnapshot.couponBalance,
        message: 'Referral coupons are unavailable right now.',
        usedFallback: true,
      );
    }

    final key = purpose.apiValue;
    final inFlight = _consumeInFlightByPurpose[key];
    if (inFlight != null) {
      return inFlight;
    }

    final operation = _consumeCouponInternal(
      purpose: purpose,
      quizDraftId: quizDraftId,
      creationSessionId: creationSessionId,
    );
    _consumeInFlightByPurpose[key] = operation;
    return operation.whenComplete(() {
      if (identical(_consumeInFlightByPurpose[key], operation)) {
        _consumeInFlightByPurpose.remove(key);
      }
    });
  }

  Future<CouponConsumeResult> _consumeCouponInternal({
    required CouponConsumePurpose purpose,
    String? quizDraftId,
    String? creationSessionId,
  }) async {
    final normalizedDraftId = _normalizeDraftId(quizDraftId);
    final normalizedCreationSessionId =
        _normalizeCreationSessionId(creationSessionId) ?? _newRequestId();
    final online = await _isOnline();
    if (!online) {
      return CouponConsumeResult.notConsumed(
        remainingBalance: currentSnapshot.couponBalance,
        message: 'No internet connection. Falling back to watch flow.',
        usedFallback: true,
      );
    }

    var sessionToken = await _readSecure(_secureSessionTokenKey);
    if (sessionToken == null || sessionToken.isEmpty) {
      await initializeOnStartup(forceRefresh: true);
      sessionToken = await _readSecure(_secureSessionTokenKey);
    }

    if (sessionToken == null || sessionToken.isEmpty) {
      return CouponConsumeResult.notConsumed(
        remainingBalance: currentSnapshot.couponBalance,
        message: 'Sign in is required before applying coupons.',
        usedFallback: true,
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final pending = _readPendingConsumeState(prefs, purpose);
    final requestId =
        pending != null &&
            pending.quizDraftId == normalizedDraftId &&
            pending.creationSessionId == normalizedCreationSessionId
        ? pending.requestId
        : _newRequestId();
    _writePendingConsumeState(
      prefs,
      purpose,
      requestId: requestId,
      quizDraftId: normalizedDraftId,
      creationSessionId: normalizedCreationSessionId,
    );

    try {
      final response = await _requestJson(
        method: 'POST',
        endpointPath: '/coupons/consume',
        sessionToken: sessionToken,
        body: {
          'purpose': purpose.apiValue,
          'creationSessionId': normalizedCreationSessionId,
          'requestId': requestId,
          'metadata': {'quizDraftId': normalizedDraftId},
        },
      );

      await _clearPendingConsumeState(prefs, purpose);

      final consumed = response['consumed'] == true;
      final remainingBalance =
          (response['remainingBalance'] as num?)?.toInt() ??
          currentSnapshot.couponBalance;
      final transactionId = (response['transactionId'] as String?)?.trim();

      _setSnapshot(
        currentSnapshot.copyWith(
          couponBalance: remainingBalance < 0 ? 0 : remainingBalance,
          lastError: null,
          lastSyncedAt: DateTime.now(),
        ),
      );

      if (consumed) {
        await OperationalEventService.logEvent(
          purpose.analyticsEvent,
          fields: {
            'userId': currentSnapshot.userId,
            'result': 'applied',
            'timestamp': DateTime.now().toIso8601String(),
          },
        );
      }

      return CouponConsumeResult(
        consumed: consumed,
        remainingBalance: remainingBalance,
        transactionId: transactionId,
        message: consumed
            ? 'Coupon applied successfully.'
            : 'No coupon available. Falling back to watch flow.',
        usedFallback: !consumed,
      );
    } catch (_) {
      return CouponConsumeResult.notConsumed(
        remainingBalance: currentSnapshot.couponBalance,
        message: 'Coupon service unavailable. Falling back to watch flow.',
        usedFallback: true,
      );
    }
  }

  String createCreationSessionId() {
    return _newRequestId();
  }

  Future<CouponCreationRefundResult> refundCreationCoupon({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    String reason = 'quiz_creation_abandoned',
    String? requestId,
    bool queueOnFailure = true,
  }) {
    final normalizedCreationSessionId = _normalizeCreationSessionId(
      creationSessionId,
    );
    final normalizedReason = reason.trim().isEmpty
        ? 'quiz_creation_abandoned'
        : reason.trim();
    final requestKey = _couponCreationInFlightKey(
      purpose,
      normalizedCreationSessionId,
    );

    final inFlight = _refundInFlightBySessionPurpose[requestKey];
    if (inFlight != null) {
      return inFlight;
    }

    final operation = () async {
      final resolvedRequestId = await _resolveCouponCreationActionRequestId(
        actionType: _CreationCouponActionType.refund,
        purpose: purpose,
        creationSessionId: normalizedCreationSessionId,
        requestId: requestId,
      );

      if (normalizedCreationSessionId == null) {
        return CouponCreationRefundResult(
          refunded: false,
          status: 'not_eligible',
          balance: currentSnapshot.couponBalance,
          requestId: resolvedRequestId,
        );
      }

      final debugOverride = _debugRefundOverride;
      if (debugOverride != null) {
        return debugOverride(
          purpose: purpose,
          creationSessionId: normalizedCreationSessionId,
          reason: normalizedReason,
          requestId: resolvedRequestId,
        );
      }

      return _refundCreationCouponInternal(
        purpose: purpose,
        creationSessionId: normalizedCreationSessionId,
        reason: normalizedReason,
        requestId: resolvedRequestId,
        queueOnFailure: queueOnFailure,
      );
    }();

    _refundInFlightBySessionPurpose[requestKey] = operation;
    return operation.whenComplete(() {
      if (identical(_refundInFlightBySessionPurpose[requestKey], operation)) {
        _refundInFlightBySessionPurpose.remove(requestKey);
      }
    });
  }

  Future<CouponCreationCompletionResult> completeCreationCoupon({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    String reason = 'quiz_creation_completed',
    String? requestId,
    bool queueOnFailure = true,
  }) {
    final normalizedCreationSessionId = _normalizeCreationSessionId(
      creationSessionId,
    );
    final normalizedReason = reason.trim().isEmpty
        ? 'quiz_creation_completed'
        : reason.trim();
    final requestKey = _couponCreationInFlightKey(
      purpose,
      normalizedCreationSessionId,
    );

    final inFlight = _completeInFlightBySessionPurpose[requestKey];
    if (inFlight != null) {
      return inFlight;
    }

    final operation = () async {
      final resolvedRequestId = await _resolveCouponCreationActionRequestId(
        actionType: _CreationCouponActionType.complete,
        purpose: purpose,
        creationSessionId: normalizedCreationSessionId,
        requestId: requestId,
      );

      if (normalizedCreationSessionId == null) {
        return CouponCreationCompletionResult(
          completed: false,
          status: 'not_eligible',
          requestId: resolvedRequestId,
        );
      }

      final debugOverride = _debugCompletionOverride;
      if (debugOverride != null) {
        return debugOverride(
          purpose: purpose,
          creationSessionId: normalizedCreationSessionId,
          reason: normalizedReason,
          requestId: resolvedRequestId,
        );
      }

      return _completeCreationCouponInternal(
        purpose: purpose,
        creationSessionId: normalizedCreationSessionId,
        reason: normalizedReason,
        requestId: resolvedRequestId,
        queueOnFailure: queueOnFailure,
      );
    }();

    _completeInFlightBySessionPurpose[requestKey] = operation;
    return operation.whenComplete(() {
      if (identical(_completeInFlightBySessionPurpose[requestKey], operation)) {
        _completeInFlightBySessionPurpose.remove(requestKey);
      }
    });
  }

  Future<void> processPendingCreationCouponActions() {
    if (!isAvailable) {
      return Future<void>.value();
    }

    final inFlight = _creationCouponActionFlushFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final operation = _processPendingCreationCouponActionsInternal();
    _creationCouponActionFlushFuture = operation;
    return operation.whenComplete(() {
      if (identical(_creationCouponActionFlushFuture, operation)) {
        _creationCouponActionFlushFuture = null;
      }
    });
  }

  Future<void> _processPendingCreationCouponActionsInternal() async {
    final prefs = await SharedPreferences.getInstance();
    final actions = _readPendingCreationCouponActions(prefs);
    if (actions.isEmpty) {
      return;
    }

    await _writePendingCreationCouponActions(
      prefs,
      const <_PendingCreationCouponAction>[],
    );

    for (final action in actions) {
      if (action.type == _CreationCouponActionType.refund) {
        await refundCreationCoupon(
          purpose: action.purpose,
          creationSessionId: action.creationSessionId,
          reason: action.reason,
          requestId: action.requestId,
          queueOnFailure: true,
        );
      } else {
        await completeCreationCoupon(
          purpose: action.purpose,
          creationSessionId: action.creationSessionId,
          reason: action.reason,
          requestId: action.requestId,
          queueOnFailure: true,
        );
      }
    }
  }

  Future<CouponCreationRefundResult> _refundCreationCouponInternal({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    required String reason,
    required String requestId,
    required bool queueOnFailure,
  }) async {
    await OperationalEventService.logEvent(
      'coupon_refund_requested',
      fields: {
        'userId': currentSnapshot.userId,
        'creationSessionId': creationSessionId,
        'requestId': requestId,
        'reason': reason,
        'timestamp': DateTime.now().toIso8601String(),
      },
    );

    final online = await _isOnline();
    if (!online) {
      return _queueRefundRetry(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
        requestId: requestId,
        queueOnFailure: queueOnFailure,
        failureStatus: 'offline',
      );
    }

    final sessionToken = await _resolveSessionTokenForCouponTransition();
    if (sessionToken == null || sessionToken.isEmpty) {
      return _queueRefundRetry(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
        requestId: requestId,
        queueOnFailure: queueOnFailure,
        failureStatus: 'missing_session',
      );
    }

    try {
      final response = await _requestJson(
        method: 'POST',
        endpointPath: '/coupons/refund',
        sessionToken: sessionToken,
        body: {
          'purpose': purpose.apiValue,
          'creationSessionId': creationSessionId,
          'requestId': requestId,
          'reason': reason,
        },
      );

      await _removePendingCreationCouponAction(
        type: _CreationCouponActionType.refund,
        purpose: purpose,
        creationSessionId: creationSessionId,
      );

      final refunded = response['refunded'] == true;
      final status =
          (response['status'] as String?)?.trim().toLowerCase() ??
          'not_eligible';
      final balance =
          (response['balance'] as num?)?.toInt() ??
          currentSnapshot.couponBalance;
      final transactionId = (response['transactionId'] as String?)?.trim();

      if (refunded) {
        _setSnapshot(
          currentSnapshot.copyWith(
            couponBalance: balance < 0 ? 0 : balance,
            lastError: null,
            lastSyncedAt: DateTime.now(),
          ),
        );
        await OperationalEventService.logEvent(
          'coupon_refund_success',
          fields: {
            'userId': currentSnapshot.userId,
            'creationSessionId': creationSessionId,
            'requestId': requestId,
            'reason': reason,
            'status': status,
            'timestamp': DateTime.now().toIso8601String(),
          },
        );
      } else if (status == 'already_completed') {
        await OperationalEventService.logEvent(
          'coupon_refund_skipped_completed',
          fields: {
            'userId': currentSnapshot.userId,
            'creationSessionId': creationSessionId,
            'requestId': requestId,
            'reason': reason,
            'status': status,
            'timestamp': DateTime.now().toIso8601String(),
          },
        );
      } else {
        await OperationalEventService.logEvent(
          'coupon_refund_failed',
          fields: {
            'userId': currentSnapshot.userId,
            'creationSessionId': creationSessionId,
            'requestId': requestId,
            'reason': reason,
            'status': status,
            'timestamp': DateTime.now().toIso8601String(),
          },
        );
      }

      return CouponCreationRefundResult(
        refunded: refunded,
        status: status,
        balance: balance,
        transactionId: transactionId == null || transactionId.isEmpty
            ? null
            : transactionId,
        requestId: requestId,
      );
    } catch (_) {
      return _queueRefundRetry(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
        requestId: requestId,
        queueOnFailure: queueOnFailure,
        failureStatus: 'network_or_server_error',
      );
    }
  }

  Future<CouponCreationRefundResult> _queueRefundRetry({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    required String reason,
    required String requestId,
    required bool queueOnFailure,
    required String failureStatus,
  }) async {
    if (queueOnFailure) {
      await _upsertPendingCreationCouponAction(
        _PendingCreationCouponAction(
          type: _CreationCouponActionType.refund,
          purpose: purpose,
          creationSessionId: creationSessionId,
          requestId: requestId,
          reason: reason,
        ),
      );
    }

    await OperationalEventService.logEvent(
      'coupon_refund_failed',
      fields: {
        'userId': currentSnapshot.userId,
        'creationSessionId': creationSessionId,
        'requestId': requestId,
        'reason': reason,
        'status': failureStatus,
        'queuedRetry': queueOnFailure,
        'timestamp': DateTime.now().toIso8601String(),
      },
    );

    return CouponCreationRefundResult(
      refunded: false,
      status: queueOnFailure ? 'queued_retry' : failureStatus,
      balance: currentSnapshot.couponBalance,
      requestId: requestId,
      queuedForRetry: queueOnFailure,
    );
  }

  Future<CouponCreationCompletionResult> _completeCreationCouponInternal({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    required String reason,
    required String requestId,
    required bool queueOnFailure,
  }) async {
    final online = await _isOnline();
    if (!online) {
      return _queueCompletionRetry(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
        requestId: requestId,
        queueOnFailure: queueOnFailure,
        failureStatus: 'offline',
      );
    }

    final sessionToken = await _resolveSessionTokenForCouponTransition();
    if (sessionToken == null || sessionToken.isEmpty) {
      return _queueCompletionRetry(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
        requestId: requestId,
        queueOnFailure: queueOnFailure,
        failureStatus: 'missing_session',
      );
    }

    try {
      final response = await _requestJson(
        method: 'POST',
        endpointPath: '/coupons/complete',
        sessionToken: sessionToken,
        body: {
          'purpose': purpose.apiValue,
          'creationSessionId': creationSessionId,
          'requestId': requestId,
          'reason': reason,
        },
      );

      await _removePendingCreationCouponAction(
        type: _CreationCouponActionType.complete,
        purpose: purpose,
        creationSessionId: creationSessionId,
      );

      final completed = response['completed'] == true;
      final status =
          (response['status'] as String?)?.trim().toLowerCase() ??
          'not_eligible';
      return CouponCreationCompletionResult(
        completed: completed,
        status: status,
        requestId: requestId,
      );
    } catch (_) {
      return _queueCompletionRetry(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
        requestId: requestId,
        queueOnFailure: queueOnFailure,
        failureStatus: 'network_or_server_error',
      );
    }
  }

  Future<CouponCreationCompletionResult> _queueCompletionRetry({
    required CouponConsumePurpose purpose,
    required String creationSessionId,
    required String reason,
    required String requestId,
    required bool queueOnFailure,
    required String failureStatus,
  }) async {
    if (queueOnFailure) {
      await _upsertPendingCreationCouponAction(
        _PendingCreationCouponAction(
          type: _CreationCouponActionType.complete,
          purpose: purpose,
          creationSessionId: creationSessionId,
          requestId: requestId,
          reason: reason,
        ),
      );
    }

    return CouponCreationCompletionResult(
      completed: false,
      status: queueOnFailure ? 'queued_retry' : failureStatus,
      requestId: requestId,
      queuedForRetry: queueOnFailure,
    );
  }

  Future<String?> _resolveSessionTokenForCouponTransition() async {
    var sessionToken = await _readSecure(_secureSessionTokenKey);
    if (sessionToken == null || sessionToken.isEmpty) {
      await initializeOnStartup(forceRefresh: true);
      sessionToken = await _readSecure(_secureSessionTokenKey);
    }
    return sessionToken;
  }

  String _couponCreationInFlightKey(
    CouponConsumePurpose purpose,
    String? creationSessionId,
  ) {
    return '${purpose.apiValue}|${creationSessionId ?? 'unknown'}';
  }

  Future<String> _resolveCouponCreationActionRequestId({
    required _CreationCouponActionType actionType,
    required CouponConsumePurpose purpose,
    required String? creationSessionId,
    String? requestId,
  }) async {
    final normalizedRequestId = requestId?.trim().toLowerCase();
    if (normalizedRequestId != null &&
        _uuidV4Pattern.hasMatch(normalizedRequestId)) {
      return normalizedRequestId;
    }

    if (creationSessionId != null) {
      final prefs = await SharedPreferences.getInstance();
      for (final action in _readPendingCreationCouponActions(prefs)) {
        if (action.type == actionType &&
            action.purpose == purpose &&
            action.creationSessionId == creationSessionId) {
          return action.requestId;
        }
      }
    }

    return _newRequestId();
  }

  Future<void> _upsertPendingCreationCouponAction(
    _PendingCreationCouponAction action,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final actions = _readPendingCreationCouponActions(
      prefs,
    ).toList(growable: true);
    final index = actions.indexWhere(
      (entry) =>
          entry.type == action.type &&
          entry.purpose == action.purpose &&
          entry.creationSessionId == action.creationSessionId,
    );
    if (index >= 0) {
      actions[index] = action;
    } else {
      actions.add(action);
    }
    await _writePendingCreationCouponActions(prefs, actions);
  }

  Future<void> _removePendingCreationCouponAction({
    required _CreationCouponActionType type,
    required CouponConsumePurpose purpose,
    required String creationSessionId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final actions = _readPendingCreationCouponActions(prefs)
        .where(
          (action) =>
              !(action.type == type &&
                  action.purpose == purpose &&
                  action.creationSessionId == creationSessionId),
        )
        .toList(growable: false);
    await _writePendingCreationCouponActions(prefs, actions);
  }

  List<_PendingCreationCouponAction> _readPendingCreationCouponActions(
    SharedPreferences prefs,
  ) {
    final raw = prefs.getString(_pendingCreationCouponActionsKey)?.trim();
    if (raw == null || raw.isEmpty) {
      return const <_PendingCreationCouponAction>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const <_PendingCreationCouponAction>[];
      }

      final actions = <_PendingCreationCouponAction>[];
      for (final entry in decoded) {
        if (entry is! Map) {
          continue;
        }
        final action = _PendingCreationCouponAction.fromMap(
          Map<String, dynamic>.from(entry.cast<String, dynamic>()),
        );
        if (action != null) {
          actions.add(action);
        }
      }
      return actions;
    } catch (_) {
      return const <_PendingCreationCouponAction>[];
    }
  }

  Future<void> _writePendingCreationCouponActions(
    SharedPreferences prefs,
    List<_PendingCreationCouponAction> actions,
  ) async {
    if (actions.isEmpty) {
      await prefs.remove(_pendingCreationCouponActionsKey);
      return;
    }

    final encoded = jsonEncode(
      actions.map((action) => action.toMap()).toList(growable: false),
    );
    await prefs.setString(_pendingCreationCouponActionsKey, encoded);
  }

  Future<void> _refreshReferralAndCouponState({
    required String sessionToken,
  }) async {
    final profileResponse = await _requestJson(
      method: 'GET',
      endpointPath: '/me',
      sessionToken: sessionToken,
    );
    final referralResponse = await _requestJson(
      method: 'GET',
      endpointPath: '/referrals/me',
      sessionToken: sessionToken,
    );

    final displayName = (profileResponse['displayName'] as String?)?.trim();
    final profileReferralCode = (profileResponse['referralCode'] as String?)
        ?.trim();
    final referralCode =
        (referralResponse['referralCode'] as String?)?.trim() ??
        profileReferralCode;
    final referralLink = (referralResponse['referralLink'] as String?)?.trim();
    final stats =
        (referralResponse['stats'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final invites = (stats['invites'] as num?)?.toInt() ?? 0;
    final successfulReferrals =
        (stats['successfulReferrals'] as num?)?.toInt() ?? 0;
    final balance =
        (profileResponse['couponBalance'] as num?)?.toInt() ??
        currentSnapshot.couponBalance;

    _setSnapshot(
      currentSnapshot.copyWith(
        displayName: (displayName == null || displayName.isEmpty)
            ? null
            : displayName,
        referralCode: referralCode,
        referralLink: referralLink,
        invites: invites < 0 ? 0 : invites,
        successfulReferrals: successfulReferrals < 0 ? 0 : successfulReferrals,
        couponBalance: balance < 0 ? 0 : balance,
        lastError: null,
        lastSyncedAt: DateTime.now(),
      ),
    );
  }

  Future<_BackendAuthResponse?> _authenticateWithBackend(String idToken) async {
    try {
      final response = await _requestJson(
        method: 'POST',
        endpointPath: '/auth/google-play',
        body: {'idToken': idToken},
      );

      final sessionToken = (response['sessionToken'] as String?)?.trim();
      final userMap =
          (response['user'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      final userId = (userMap['id'] as String?)?.trim();
      final googleSub = (userMap['googleSub'] as String?)?.trim();
      final displayName = (userMap['displayName'] as String?)?.trim();
      final referralCode = (userMap['referralCode'] as String?)?.trim();

      if (sessionToken == null ||
          sessionToken.isEmpty ||
          userId == null ||
          userId.isEmpty ||
          googleSub == null ||
          googleSub.isEmpty ||
          referralCode == null ||
          referralCode.isEmpty) {
        return null;
      }

      return _BackendAuthResponse(
        sessionToken: sessionToken,
        userId: userId,
        googleSub: googleSub,
        displayName: displayName,
        referralCode: referralCode,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _requestJson({
    required String method,
    required String endpointPath,
    String? sessionToken,
    Map<String, Object?>? body,
    Map<String, String>? queryParameters,
  }) async {
    final baseUri = _resolveBackendBaseUri();
    if (baseUri == null) {
      throw StateError('Referral backend is not configured.');
    }
    final uri = _resolveEndpointUri(
      baseUri,
      endpointPath,
      queryParameters: queryParameters,
    );

    final headers = <String, String>{
      'accept': 'application/json',
      if (body != null) 'content-type': 'application/json',
      if (sessionToken != null && sessionToken.trim().isNotEmpty)
        'authorization': 'Bearer ${sessionToken.trim()}',
    };

    final client = _createHttpClient(baseUri);
    try {
      late final http.Response response;
      if (method == 'GET') {
        response = await client
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 12));
      } else if (method == 'POST' || method == 'DELETE') {
        final request = http.Request(method, uri)..headers.addAll(headers);
        if (body != null) {
          request.body = jsonEncode(body);
        }
        response = await (() async {
          return http.Response.fromStream(await client.send(request));
        })().timeout(const Duration(seconds: 12));
      } else {
        throw StateError('Unsupported method $method.');
      }

      final decoded = _decodeJsonMap(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = (decoded['message'] as String?)?.trim();
        throw HttpException(
          message == null || message.isEmpty
              ? 'Request failed with status ${response.statusCode}.'
              : message,
          uri: uri,
        );
      }
      return decoded;
    } finally {
      client.close();
    }
  }

  Map<String, dynamic> _decodeJsonMap(String rawBody) {
    if (rawBody.trim().isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map) {
      return <String, dynamic>{};
    }
    return Map<String, dynamic>.from(decoded);
  }

  Uri? _resolveBackendBaseUri() {
    final raw = AppFeatureConfig.referralBackendBaseUrl.trim();
    if (raw.isEmpty) {
      return null;
    }
    final parsed = Uri.tryParse(raw);
    if (parsed == null || parsed.host.trim().isEmpty) {
      return null;
    }

    final scheme = parsed.scheme.toLowerCase();
    if (scheme != 'https' && (kReleaseMode || scheme != 'http')) {
      return null;
    }
    return parsed;
  }

  Uri _resolveEndpointUri(
    Uri baseUri,
    String endpointPath, {
    Map<String, String>? queryParameters,
  }) {
    final normalizedBasePath = baseUri.path.endsWith('/')
        ? baseUri.path.substring(0, baseUri.path.length - 1)
        : baseUri.path;
    final normalizedEndpoint = endpointPath.startsWith('/')
        ? endpointPath
        : '/$endpointPath';
    return baseUri.replace(
      path: '$normalizedBasePath$normalizedEndpoint',
      queryParameters: queryParameters == null || queryParameters.isEmpty
          ? null
          : queryParameters,
    );
  }

  http.Client _createHttpClient(Uri baseUri) {
    if (baseUri.scheme.toLowerCase() != 'https') {
      return http.Client();
    }

    final pins = PinnedHttpClient.parseSha256Pins(
      AppFeatureConfig.referralBackendTlsPins,
    );
    if (pins.isEmpty) {
      if (kReleaseMode) {
        throw const PinnedTransportException(
          'missing_tls_pins',
          'Referral backend TLS pins are missing in release.',
        );
      }
      return http.Client();
    }

    return PinnedHttpClient(
      allowedHosts: <String>{baseUri.host.toLowerCase()},
      sha256Pins: pins,
    );
  }

  Future<bool> _isOnline() async {
    try {
      final connectivity = await Connectivity().checkConnectivity();
      return !connectivity.contains(ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }

  Future<GoogleSignInAccount?> _signInSilently() async {
    try {
      return await _googleSignInInstance.signInSilently(suppressErrors: true);
    } catch (_) {
      return null;
    }
  }

  Future<GoogleSignInAccount?> _signInInteractive() async {
    try {
      return await _googleSignInInstance.signIn();
    } catch (_) {
      return null;
    }
  }

  Future<String?> _resolveGoogleIdToken(GoogleSignInAccount account) async {
    try {
      final auth = await account.authentication;
      final idToken = auth.idToken?.trim();
      if (idToken == null || idToken.isEmpty) {
        return null;
      }
      return idToken;
    } catch (_) {
      return null;
    }
  }

  GoogleSignIn get _googleSignInInstance {
    final existing = _googleSignIn;
    if (existing != null) {
      return existing;
    }

    final serverClientId = AppFeatureConfig.googleSignInServerClientId.trim();
    final signIn = GoogleSignIn(
      scopes: const <String>['email', 'profile', 'openid'],
      serverClientId: serverClientId.isEmpty ? null : serverClientId,
    );
    _googleSignIn = signIn;
    return signIn;
  }

  Future<String?> _readPendingReferralCode() async {
    final prefs = await SharedPreferences.getInstance();
    final pendingCode = prefs.getString(_pendingReferralCodeKey)?.trim();
    if (pendingCode == null || pendingCode.isEmpty) {
      return null;
    }
    return pendingCode;
  }

  _PendingConsumeState? _readPendingConsumeState(
    SharedPreferences prefs,
    CouponConsumePurpose purpose,
  ) {
    final requestIdKey = _requestIdKeyForPurpose(purpose);
    final draftIdKey = _draftIdKeyForPurpose(purpose);
    final creationSessionIdKey = _creationSessionIdKeyForPurpose(purpose);
    final requestId = prefs.getString(requestIdKey)?.trim();
    if (requestId == null || requestId.isEmpty) {
      return null;
    }
    final draftId = _normalizeDraftId(prefs.getString(draftIdKey));
    final creationSessionId = _normalizeCreationSessionId(
      prefs.getString(creationSessionIdKey),
    );
    return _PendingConsumeState(
      requestId: requestId,
      quizDraftId: draftId,
      creationSessionId: creationSessionId,
    );
  }

  Future<void> _writePendingConsumeState(
    SharedPreferences prefs,
    CouponConsumePurpose purpose, {
    required String requestId,
    String? quizDraftId,
    required String creationSessionId,
  }) async {
    await prefs.setString(_requestIdKeyForPurpose(purpose), requestId);
    if (quizDraftId == null || quizDraftId.isEmpty) {
      await prefs.remove(_draftIdKeyForPurpose(purpose));
    } else {
      await prefs.setString(_draftIdKeyForPurpose(purpose), quizDraftId);
    }
    await prefs.setString(
      _creationSessionIdKeyForPurpose(purpose),
      creationSessionId,
    );
  }

  Future<void> _clearPendingConsumeState(
    SharedPreferences prefs,
    CouponConsumePurpose purpose,
  ) async {
    await prefs.remove(_requestIdKeyForPurpose(purpose));
    await prefs.remove(_draftIdKeyForPurpose(purpose));
    await prefs.remove(_creationSessionIdKeyForPurpose(purpose));
  }

  String _requestIdKeyForPurpose(CouponConsumePurpose purpose) {
    switch (purpose) {
      case CouponConsumePurpose.createQuizStep1:
        return _pendingConsumeStep1RequestIdKey;
      case CouponConsumePurpose.generateQuizStep4:
        return _pendingConsumeStep4RequestIdKey;
    }
  }

  String _draftIdKeyForPurpose(CouponConsumePurpose purpose) {
    switch (purpose) {
      case CouponConsumePurpose.createQuizStep1:
        return _pendingConsumeStep1DraftIdKey;
      case CouponConsumePurpose.generateQuizStep4:
        return _pendingConsumeStep4DraftIdKey;
    }
  }

  String _creationSessionIdKeyForPurpose(CouponConsumePurpose purpose) {
    switch (purpose) {
      case CouponConsumePurpose.createQuizStep1:
        return _pendingConsumeStep1CreationSessionIdKey;
      case CouponConsumePurpose.generateQuizStep4:
        return _pendingConsumeStep4CreationSessionIdKey;
    }
  }

  String? _normalizeDraftId(String? value) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    return normalized.length <= 128 ? normalized : normalized.substring(0, 128);
  }

  String? _normalizeCreationSessionId(String? value) {
    final normalized = value?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    if (!_uuidV4Pattern.hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  String? _normalizeReferralCode(String value) {
    final normalized = value.trim().toUpperCase();
    if (normalized.length < 6 || normalized.length > 24) {
      return null;
    }
    if (!RegExp(r'^[A-Z0-9]+$').hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  String _normalizeLeaderboardDisplayName(
    Object? value, {
    required String fallback,
  }) {
    final normalized = '${value ?? ''}'.trim();
    return normalized.isEmpty ? fallback : normalized;
  }

  String _newRequestId() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<String?> _readSecure(String key) async {
    try {
      final value = await _secureStorage.read(key: key);
      if (value != null) {
        return value;
      }
    } on MissingPluginException {
      return _secureMemoryFallback[key];
    } catch (_) {
      return _secureMemoryFallback[key];
    }
    return _secureMemoryFallback[key];
  }

  Future<void> _writeSecure(String key, String value) async {
    _secureMemoryFallback[key] = value;
    try {
      await _secureStorage.write(key: key, value: value);
    } on MissingPluginException {
      // Ignore in tests where secure storage plugin is absent.
    } catch (_) {
      // Keep in-memory fallback.
    }
  }

  Future<void> _deleteSecure(String key) async {
    _secureMemoryFallback.remove(key);
    try {
      await _secureStorage.delete(key: key);
    } on MissingPluginException {
      // Ignore in tests where secure storage plugin is absent.
    } catch (_) {
      // Ignore deletion errors.
    }
  }

  void _setSnapshot(ReferralCouponSnapshot snapshot) {
    if (_snapshotNotifier.value == snapshot) {
      return;
    }
    _snapshotNotifier.value = snapshot;
  }

  @visibleForTesting
  void debugSetServiceEnabledOverride(bool? value) {
    _debugServiceEnabledOverride = value;
  }

  @visibleForTesting
  void debugSetShareOverride(
    Future<bool> Function(String message, String? subject)? value,
  ) {
    _debugShareOverride = value;
  }

  @visibleForTesting
  void debugSetConsumeOverride(
    Future<CouponConsumeResult> Function({
      required CouponConsumePurpose purpose,
      String? quizDraftId,
    })?
    value,
  ) {
    _debugConsumeOverride = value;
  }

  @visibleForTesting
  void debugSetRefundOverride(
    Future<CouponCreationRefundResult> Function({
      required CouponConsumePurpose purpose,
      required String creationSessionId,
      required String reason,
      required String requestId,
    })?
    value,
  ) {
    _debugRefundOverride = value;
  }

  @visibleForTesting
  void debugSetCompletionOverride(
    Future<CouponCreationCompletionResult> Function({
      required CouponConsumePurpose purpose,
      required String creationSessionId,
      required String reason,
      required String requestId,
    })?
    value,
  ) {
    _debugCompletionOverride = value;
  }

  @visibleForTesting
  void debugSetDisplayNameSetOverride(
    Future<DisplayNameSetResult> Function(String displayName)? value,
  ) {
    _debugDisplayNameSetOverride = value;
  }

  @visibleForTesting
  void debugSetLeaderboardFetchOverride(
    Future<ReferralLeaderboardSnapshot> Function({
      required ReferralLeaderboardPeriod period,
      required int limit,
    })?
    value,
  ) {
    _debugLeaderboardFetchOverride = value;
  }

  @visibleForTesting
  void debugSetSnapshot(ReferralCouponSnapshot snapshot) {
    _snapshotNotifier.value = snapshot;
  }

  @visibleForTesting
  void debugResetForTesting() {
    _initializationFuture = null;
    _creationCouponActionFlushFuture = null;
    _googleSignIn = null;
    _consumeInFlightByPurpose.clear();
    _refundInFlightBySessionPurpose.clear();
    _completeInFlightBySessionPurpose.clear();
    _debugConsumeOverride = null;
    _debugRefundOverride = null;
    _debugCompletionOverride = null;
    _debugDisplayNameSetOverride = null;
    _debugLeaderboardFetchOverride = null;
    _debugShareOverride = null;
    _debugServiceEnabledOverride = null;
    _secureMemoryFallback.clear();
    _snapshotNotifier.value = ReferralCouponSnapshot.initial;
  }
}

class _BackendAuthResponse {
  const _BackendAuthResponse({
    required this.sessionToken,
    required this.userId,
    required this.googleSub,
    required this.displayName,
    required this.referralCode,
  });

  final String sessionToken;
  final String userId;
  final String googleSub;
  final String? displayName;
  final String referralCode;
}

class _PendingConsumeState {
  const _PendingConsumeState({
    required this.requestId,
    required this.quizDraftId,
    required this.creationSessionId,
  });

  final String requestId;
  final String? quizDraftId;
  final String? creationSessionId;
}

enum _CreationCouponActionType { refund, complete }

extension _CreationCouponActionTypeX on _CreationCouponActionType {
  String get storageValue {
    switch (this) {
      case _CreationCouponActionType.refund:
        return 'refund';
      case _CreationCouponActionType.complete:
        return 'complete';
    }
  }

  static _CreationCouponActionType? fromStorageValue(String value) {
    switch (value.trim().toLowerCase()) {
      case 'refund':
        return _CreationCouponActionType.refund;
      case 'complete':
        return _CreationCouponActionType.complete;
      default:
        return null;
    }
  }
}

class _PendingCreationCouponAction {
  const _PendingCreationCouponAction({
    required this.type,
    required this.purpose,
    required this.creationSessionId,
    required this.requestId,
    required this.reason,
  });

  final _CreationCouponActionType type;
  final CouponConsumePurpose purpose;
  final String creationSessionId;
  final String requestId;
  final String reason;

  Map<String, String> toMap() {
    return {
      'type': type.storageValue,
      'purpose': purpose.apiValue,
      'creationSessionId': creationSessionId,
      'requestId': requestId,
      'reason': reason,
    };
  }

  static _PendingCreationCouponAction? fromMap(Map<String, dynamic> map) {
    final rawType = '${map['type'] ?? ''}';
    final rawPurpose = '${map['purpose'] ?? ''}';
    final creationSessionId = '${map['creationSessionId'] ?? ''}'
        .trim()
        .toLowerCase();
    final requestId = '${map['requestId'] ?? ''}'.trim().toLowerCase();
    final reason = '${map['reason'] ?? ''}'.trim();

    final type = _CreationCouponActionTypeX.fromStorageValue(rawType);
    final purpose = couponConsumePurposeFromApiValue(rawPurpose);
    if (type == null || purpose == null) {
      return null;
    }
    if (!ReferralCouponService._uuidV4Pattern.hasMatch(creationSessionId)) {
      return null;
    }
    if (!ReferralCouponService._uuidV4Pattern.hasMatch(requestId)) {
      return null;
    }
    if (reason.isEmpty) {
      return null;
    }

    return _PendingCreationCouponAction(
      type: type,
      purpose: purpose,
      creationSessionId: creationSessionId,
      requestId: requestId,
      reason: reason,
    );
  }
}

const Object _noValue = Object();
