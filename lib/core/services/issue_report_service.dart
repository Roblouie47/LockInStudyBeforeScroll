import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_email_sender/flutter_email_sender.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'native_channel_service.dart';
import 'operational_event_service.dart';
import 'pinned_http_client.dart';

class IssueReportRateLimitException implements Exception {
  const IssueReportRateLimitException(this.message, {this.retryAfter});

  final String message;
  final Duration? retryAfter;

  @override
  String toString() => message;
}

class _IssueReportAuthSession {
  const _IssueReportAuthSession({
    required this.submitToken,
    required this.expiresAtUtc,
  });

  final String submitToken;
  final DateTime expiresAtUtc;
}

class IssueReportService {
  IssueReportService._();

  static const String targetEmail = 'roblouie670@gmail.com';
  static const _reporterIdKey = 'support_reporter_user_id_v1';
  static const _endpoint = String.fromEnvironment(
    'ISSUE_REPORT_ENDPOINT',
    defaultValue: '',
  );
  static const _authSessionEndpoint = String.fromEnvironment(
    'ISSUE_REPORT_AUTH_SESSION_ENDPOINT',
    defaultValue: '',
  );
  static const _tlsPins = String.fromEnvironment(
    'ISSUE_REPORT_TLS_PINS',
    defaultValue: '',
  );
  static const _flowVersion = '2';
  static const _requestTimeout = Duration(seconds: 18);
  static const _maxServerSessionTtl = Duration(minutes: 10);
  static const _minServerSessionTtl = Duration(seconds: 15);
  static const _maxServerRetryAfter = Duration(minutes: 30);
  static const _maxInlineScreenshotBytes = 2 * 1024 * 1024;
  static const _maxTitleLength = 120;
  static const _maxDescriptionLength = 4000;
  static const _rateLimitHistoryKey =
      'support_issue_report_attempt_history_ms_v1';
  static const _rateLimitBlockedUntilMsKey =
      'support_issue_report_blocked_until_ms_v1';
  static const _rateLimitLastAttemptAtMsKey =
      'support_issue_report_last_attempt_at_ms_v1';
  static const _serverRateLimitBlockedUntilMsKey =
      'support_issue_report_server_blocked_until_ms_v1';
  static const _tapCooldown = Duration(seconds: 4);
  static const _rateLimitWindow = Duration(minutes: 15);
  static const _maxRequestsPerWindow = 4;
  static const _temporaryBlockDuration = Duration(minutes: 20);
  static const _idempotencyBucket = Duration(minutes: 30);
  static final Random _secureRandom = Random.secure();
  static final Sha256 _sha256 = Sha256();
  static DateTime Function()? _debugNowOverride;
  static bool? _debugPreferNativeEmailLauncher;

  static DateTime _now() => _debugNowOverride?.call() ?? DateTime.now();

  static void debugSetNowOverride(DateTime Function()? value) {
    _debugNowOverride = value;
  }

  static void debugSetPreferNativeEmailLauncherForTesting(bool? value) {
    _debugPreferNativeEmailLauncher = value;
  }

  static Future<void> debugResetRateLimitForTesting() async {
    _debugNowOverride = null;
    _debugPreferNativeEmailLauncher = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_rateLimitHistoryKey);
    await prefs.remove(_rateLimitBlockedUntilMsKey);
    await prefs.remove(_rateLimitLastAttemptAtMsKey);
  }

  static Future<void> submitIssueReport({
    required String title,
    required String description,
    String? screenshotPath,
    bool includeDebugReport = false,
  }) async {
    final cleanTitle = _sanitizeTitle(title);
    final cleanDescription = _sanitizeDescription(description);
    if (cleanTitle.isEmpty || cleanDescription.isEmpty) {
      throw StateError('ISSUE_REPORT_INVALID_INPUT');
    }

    await _enforceRateLimit();

    final now = _now().toUtc();
    final reporterId = await _getOrCreateReporterId();
    final requestId = _generateOpaqueId(prefix: 'report');
    final attachmentPaths = <String>[];
    Map<String, Object?>? screenshotPayload;
    final serverConfigured = _hasMailServiceEndpoint;
    final shouldCollectDiagnostics =
        includeDebugReport && _endpoint.trim().isNotEmpty;
    final diagnostics = shouldCollectDiagnostics
        ? await _buildDiagnosticsSnapshot()
        : const <String, Object?>{};

    if (screenshotPath != null && screenshotPath.trim().isNotEmpty) {
      final file = File(screenshotPath.trim());
      if (await file.exists()) {
        attachmentPaths.add(file.path);
        screenshotPayload = await _buildScreenshotPayload(file);
      }
    }

    final screenshotDigest =
        (screenshotPayload?['bytes_sha256_hex'] as String?)?.trim() ?? '';
    final idempotencyKey = await _buildSupportIdempotencyKey(
      reporterId: reporterId,
      title: cleanTitle,
      description: cleanDescription,
      screenshotDigest: screenshotDigest,
      nowUtc: now,
    );

    final body = _buildCleanIssueEmailBody(
      title: cleanTitle,
      description: cleanDescription,
      hasAttachment: attachmentPaths.isNotEmpty,
    );

    final reportPayload = <String, Object?>{
      'request_id': requestId,
      'flow_version': _flowVersion,
      'user_id': reporterId,
      'timestamp_utc': now.toIso8601String(),
      'platform': Platform.operatingSystem,
      'title': cleanTitle,
      'description': cleanDescription,
      'target_email': targetEmail,
      'attachment_included': attachmentPaths.isNotEmpty,
      'include_debug_report': includeDebugReport,
      'idempotency_key': idempotencyKey,
      if (shouldCollectDiagnostics && diagnostics.isNotEmpty)
        'diagnostics': diagnostics,
      if (screenshotPayload != null) 'screenshot': screenshotPayload,
    };

    if (serverConfigured) {
      try {
        final delivered = await _submitToMailService(
          reportPayload,
          reporterId: reporterId,
          nowUtc: now,
          requestId: requestId,
          idempotencyKey: idempotencyKey,
        );
        if (delivered) {
          await _clearServerCooldown();
          return;
        }
      } on IssueReportRateLimitException catch (error) {
        await _applyServerRetryAfterCooldown(error.retryAfter);
        rethrow;
      }

      await OperationalEventService.logEvent('issue_report_server_unavailable');
      throw StateError('ISSUE_REPORT_SERVICE_UNAVAILABLE');
    }

    final email = Email(
      recipients: const [targetEmail],
      subject: '[LockIn Issue Report] $cleanTitle',
      body: body,
      attachmentPaths: attachmentPaths,
      isHTML: false,
    );

    await _sendViaEmailClient(email);
  }

  static Future<void> _sendViaEmailClient(Email email) async {
    if (_shouldUseNativeEmailLauncher) {
      await _sendViaNativeEmailClient(email);
      return;
    }
    await _sendViaFlutterEmailSender(email);
  }

  static bool get _shouldUseNativeEmailLauncher {
    final override = _debugPreferNativeEmailLauncher;
    if (override != null) {
      return override;
    }
    return Platform.isAndroid;
  }

  static Future<void> _sendViaNativeEmailClient(Email email) async {
    try {
      await NativeChannelService.launchIssueReportEmail(
        recipients: email.recipients,
        subject: email.subject,
        body: email.body,
        attachmentPaths: email.attachmentPaths ?? const <String>[],
        isHtml: email.isHTML,
      );
    } on MissingPluginException {
      await _sendViaFlutterEmailSender(email);
    } on PlatformException catch (error) {
      if (_isEmailLaunchFailureCode(error.code)) {
        rethrow;
      }
      await _sendViaFlutterEmailSender(email);
    }
  }

  static Future<void> _sendViaFlutterEmailSender(Email email) async {
    try {
      await FlutterEmailSender.send(email);
    } on PlatformException catch (error) {
      if (_isEmailLaunchFailureCode(error.code)) {
        rethrow;
      }
      await OperationalEventService.logEvent(
        'issue_report_email_handoff_unverified',
        fields: {
          'platform_error_code': error.code,
          if ((error.message ?? '').trim().isNotEmpty)
            'platform_error_message': error.message!.trim(),
        },
      );
    }
  }

  static bool _isEmailLaunchFailureCode(String code) {
    final normalizedCode = code.trim().toLowerCase();
    return normalizedCode == 'not_available' ||
        normalizedCode == 'activity_not_found' ||
        normalizedCode == 'no_email_client' ||
        normalizedCode == 'activity_launch_failed';
  }

  static Future<void> _enforceRateLimit() async {
    final prefs = await SharedPreferences.getInstance();
    final now = _now();
    final nowMs = now.millisecondsSinceEpoch;
    final serverConfigured = _hasMailServiceEndpoint;

    final serverBlockedUntilMs =
        prefs.getInt(_serverRateLimitBlockedUntilMsKey) ?? 0;
    if (serverBlockedUntilMs > nowMs) {
      final retryAfter = Duration(milliseconds: serverBlockedUntilMs - nowMs);
      throw IssueReportRateLimitException(
        'Support is temporarily busy. Please wait ${_formatRetryAfter(retryAfter)} before trying again.',
        retryAfter: retryAfter,
      );
    }
    if (serverBlockedUntilMs > 0) {
      await prefs.remove(_serverRateLimitBlockedUntilMsKey);
    }

    final blockedUntilMs = prefs.getInt(_rateLimitBlockedUntilMsKey) ?? 0;
    if (!serverConfigured && blockedUntilMs > nowMs) {
      final retryAfter = Duration(milliseconds: blockedUntilMs - nowMs);
      throw IssueReportRateLimitException(
        _blockedMessage(retryAfter),
        retryAfter: retryAfter,
      );
    }
    if (blockedUntilMs > 0) {
      await prefs.remove(_rateLimitBlockedUntilMsKey);
    }

    final lastAttemptAtMs = prefs.getInt(_rateLimitLastAttemptAtMsKey) ?? 0;
    final sinceLastAttemptMs = nowMs - lastAttemptAtMs;
    if (lastAttemptAtMs > 0 &&
        sinceLastAttemptMs >= 0 &&
        sinceLastAttemptMs < _tapCooldown.inMilliseconds) {
      final retryAfter = Duration(
        milliseconds: _tapCooldown.inMilliseconds - sinceLastAttemptMs,
      );
      throw IssueReportRateLimitException(
        _tapCooldownMessage(retryAfter),
        retryAfter: retryAfter,
      );
    }

    if (serverConfigured) {
      await prefs.setInt(_rateLimitLastAttemptAtMsKey, nowMs);
      return;
    }

    final windowStartMs = nowMs - _rateLimitWindow.inMilliseconds;
    final history =
        (prefs.getStringList(_rateLimitHistoryKey) ?? const <String>[])
            .map((value) => int.tryParse(value.trim()))
            .whereType<int>()
            .where((value) => value >= windowStartMs)
            .toList(growable: true)
          ..sort();

    if (history.length >= _maxRequestsPerWindow) {
      final blockedUntil = now.add(_temporaryBlockDuration);
      await prefs.setInt(
        _rateLimitBlockedUntilMsKey,
        blockedUntil.millisecondsSinceEpoch,
      );
      await OperationalEventService.logEvent(
        'issue_report_rate_limited',
        fields: {
          'window_minutes': _rateLimitWindow.inMinutes,
          'max_requests': _maxRequestsPerWindow,
          'blocked_minutes': _temporaryBlockDuration.inMinutes,
        },
      );
      throw IssueReportRateLimitException(
        _blockedMessage(_temporaryBlockDuration),
        retryAfter: _temporaryBlockDuration,
      );
    }

    history.add(nowMs);
    await prefs.setStringList(
      _rateLimitHistoryKey,
      history.map((value) => '$value').toList(growable: false),
    );
    await prefs.setInt(_rateLimitLastAttemptAtMsKey, nowMs);
  }

  static Future<void> _applyServerRetryAfterCooldown(
    Duration? retryAfter,
  ) async {
    if (retryAfter == null || retryAfter <= Duration.zero) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final next = _now().add(retryAfter).millisecondsSinceEpoch;
    final previous = prefs.getInt(_serverRateLimitBlockedUntilMsKey) ?? 0;
    if (next > previous) {
      await prefs.setInt(_serverRateLimitBlockedUntilMsKey, next);
    }
  }

  static Future<void> _clearServerCooldown() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_serverRateLimitBlockedUntilMsKey);
  }

  static String _tapCooldownMessage(Duration retryAfter) {
    return 'Please wait ${_formatRetryAfter(retryAfter)} before sending another support request.';
  }

  static String _blockedMessage(Duration retryAfter) {
    return 'Too many support requests were sent in a short time. Please wait ${_formatRetryAfter(retryAfter)} before trying again.';
  }

  static String _formatRetryAfter(Duration retryAfter) {
    if (retryAfter <= Duration.zero) {
      return 'a moment';
    }

    if (retryAfter.inMinutes >= 1) {
      final minutes = retryAfter.inSeconds.remainder(60) == 0
          ? retryAfter.inMinutes
          : retryAfter.inMinutes + 1;
      return '$minutes minute${minutes == 1 ? '' : 's'}';
    }

    final seconds = retryAfter.inSeconds.clamp(1, 59);
    return '$seconds second${seconds == 1 ? '' : 's'}';
  }

  static String _buildCleanIssueEmailBody({
    required String title,
    required String description,
    required bool hasAttachment,
  }) {
    final buffer = StringBuffer()
      ..writeln('Issue title:')
      ..writeln(title)
      ..writeln()
      ..writeln('What happened:')
      ..writeln(description)
      ..writeln()
      ..writeln('What I expected:')
      ..writeln('Please describe what you expected to happen.')
      ..writeln()
      ..writeln('Steps to reproduce:')
      ..writeln('1.')
      ..writeln('2.')
      ..writeln('3.');

    if (hasAttachment) {
      buffer
        ..writeln()
        ..writeln('Attachment: Screenshot included.');
    }

    return buffer.toString().trimRight();
  }

  static Future<bool> _submitToMailService(
    Map<String, Object?> payload, {
    required String reporterId,
    required DateTime nowUtc,
    required String requestId,
    required String idempotencyKey,
  }) async {
    final endpoint = _endpoint.trim();
    if (endpoint.isEmpty) {
      return false;
    }

    final uri = Uri.tryParse(endpoint);
    if (!_isValidHttpsUri(uri)) {
      await OperationalEventService.logEvent(
        'issue_report_insecure_endpoint_blocked',
      );
      return false;
    }

    final reportUri = uri!;
    final authSessionUri = _resolveAuthSessionUri(reportUri);
    if (!_isValidHttpsUri(authSessionUri)) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_endpoint_invalid',
      );
      return false;
    }

    if (authSessionUri.host.toLowerCase() != reportUri.host.toLowerCase()) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_host_mismatch',
      );
      return false;
    }

    final pins = PinnedHttpClient.parseSha256Pins(_tlsPins);
    if (pins.isEmpty) {
      await OperationalEventService.logEvent(
        'issue_report_transport_pins_missing',
      );
      return false;
    }

    final client = PinnedHttpClient(
      allowedHosts: <String>{reportUri.host.toLowerCase()},
      sha256Pins: pins,
      connectTimeout: _requestTimeout,
    );

    try {
      final authSession = await _requestAuthSession(
        client: client,
        authSessionUri: authSessionUri,
        reporterId: reporterId,
        nowUtc: nowUtc,
        requestId: requestId,
      );
      if (authSession == null) {
        return false;
      }

      if (authSession.expiresAtUtc.isBefore(
        _now().toUtc().add(const Duration(seconds: 5)),
      )) {
        await OperationalEventService.logEvent(
          'issue_report_auth_session_expired',
        );
        return false;
      }

      final response = await client
          .post(
            reportUri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'SupportSession ${authSession.submitToken}',
              'X-LockIn-Flow-Version': _flowVersion,
              'X-LockIn-Request-Id': requestId,
              'Idempotency-Key': idempotencyKey,
            },
            body: jsonEncode(payload),
          )
          .timeout(_requestTimeout);

      if (response.statusCode == HttpStatus.tooManyRequests) {
        throw _buildServerRateLimitException(response, nowUtc);
      }

      return response.statusCode >= 200 && response.statusCode < 300;
    } on IssueReportRateLimitException {
      rethrow;
    } on PinnedTransportException {
      await OperationalEventService.logEvent(
        'issue_report_transport_pinning_failed',
      );
      return false;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  static Future<_IssueReportAuthSession?> _requestAuthSession({
    required http.Client client,
    required Uri authSessionUri,
    required String reporterId,
    required DateTime nowUtc,
    required String requestId,
  }) async {
    if (reporterId.trim().isEmpty) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_missing_reporter',
      );
      return null;
    }

    final requestPayload = await _buildAuthSessionRequest(
      reporterId: reporterId.trim(),
      nowUtc: nowUtc,
      requestId: requestId,
    );

    final response = await client
        .post(
          authSessionUri,
          headers: {
            'Content-Type': 'application/json',
            'X-LockIn-Flow-Version': _flowVersion,
            'X-LockIn-Request-Id': requestId,
          },
          body: jsonEncode(requestPayload),
        )
        .timeout(_requestTimeout);

    if (response.statusCode == HttpStatus.tooManyRequests) {
      throw _buildServerRateLimitException(response, nowUtc);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_rejected',
        fields: {'status_code': response.statusCode},
      );
      return null;
    }

    final body = response.body.trim();
    if (body.isEmpty) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_invalid_payload',
      );
      return null;
    }

    final decoded = jsonDecode(body);
    if (decoded is! Map) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_invalid_payload',
      );
      return null;
    }

    final map = Map<String, Object?>.from(decoded);
    final submitToken = (map['submit_token'] ?? map['token'] ?? '')
        .toString()
        .trim();
    if (submitToken.isEmpty || submitToken.length > 4096) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_invalid_token',
      );
      return null;
    }

    final expiresAtUtc = _parseUtc(map['expires_at_utc']?.toString());
    if (expiresAtUtc == null) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_missing_expiry',
      );
      return null;
    }

    final ttl = expiresAtUtc.difference(nowUtc);
    if (ttl < _minServerSessionTtl || ttl > _maxServerSessionTtl) {
      await OperationalEventService.logEvent(
        'issue_report_auth_session_ttl_invalid',
      );
      return null;
    }

    return _IssueReportAuthSession(
      submitToken: submitToken,
      expiresAtUtc: expiresAtUtc,
    );
  }

  static Future<Map<String, Object?>> _buildAuthSessionRequest({
    required String reporterId,
    required DateTime nowUtc,
    required String requestId,
  }) async {
    final payload = <String, Object?>{
      'request_id': requestId,
      'requested_at_utc': nowUtc.toIso8601String(),
      'purpose': 'issue_report_submission',
      'user_id': reporterId,
      'platform': Platform.operatingSystem,
      'flow_version': _flowVersion,
      'client_nonce': _generateOpaqueId(prefix: 'auth'),
    };

    final securityPosture = await _buildSupportSecurityPosture();
    if (securityPosture.isNotEmpty) {
      payload['security_posture'] = securityPosture;
    }

    final playIntegrityProof = await _buildPlayIntegrityProof();
    if (playIntegrityProof != null) {
      payload['play_integrity'] = playIntegrityProof;
    }

    return payload;
  }

  static Future<Map<String, Object?>> _buildSupportSecurityPosture() async {
    try {
      final posture = await NativeChannelService.getBillingSecurityPosture();
      return <String, Object?>{
        'store_installer_trusted': posture['storeInstallerTrusted'] == true,
        'signing_cert_trusted': posture['signingCertTrusted'] == true,
        'app_debuggable': posture['appDebuggable'] == true,
        'adb_enabled': posture['adbEnabled'] == true,
        'developer_options_enabled': posture['developerOptionsEnabled'] == true,
        'emulator_likely': posture['emulatorLikely'] == true,
        'root_likely': posture['rootLikely'] == true,
        'hook_framework_likely': posture['hookFrameworkLikely'] == true,
        'test_keys_likely': posture['testKeysLikely'] == true,
      };
    } catch (_) {
      return const <String, Object?>{};
    }
  }

  static Future<Map<String, Object?>?> _buildPlayIntegrityProof() async {
    int? cloudProjectNumber;
    try {
      final runtimeConfig =
          await NativeChannelService.getMonetizationRuntimeConfig();
      cloudProjectNumber = _readPositiveInt(
        runtimeConfig['playIntegrityCloudProjectNumber'],
      );
    } catch (_) {
      cloudProjectNumber = null;
    }

    if (cloudProjectNumber == null) {
      return null;
    }

    final nonce = _generateOpaqueId(prefix: 'pi');
    try {
      final token = await NativeChannelService.requestPlayIntegrityToken(
        nonce: nonce,
        cloudProjectNumber: cloudProjectNumber,
      );
      if (token == null || token.trim().isEmpty) {
        return null;
      }
      return {'nonce': nonce, 'token': token.trim()};
    } catch (_) {
      return null;
    }
  }

  static int? _readPositiveInt(Object? value) {
    if (value is int) {
      return value > 0 ? value : null;
    }
    if (value is num) {
      final parsed = value.toInt();
      return parsed > 0 ? parsed : null;
    }
    final parsed = int.tryParse('${value ?? ''}'.trim());
    if (parsed == null || parsed <= 0) {
      return null;
    }
    return parsed;
  }

  static String _sanitizeTitle(String value) {
    final normalized = value
        .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.length <= _maxTitleLength) {
      return normalized;
    }
    return normalized.substring(0, _maxTitleLength).trimRight();
  }

  static String _sanitizeDescription(String value) {
    final normalized = value
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(
          RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]'),
          '',
        )
        .trim();
    if (normalized.length <= _maxDescriptionLength) {
      return normalized;
    }
    return normalized.substring(0, _maxDescriptionLength).trimRight();
  }

  static Uri _resolveAuthSessionUri(Uri reportUri) {
    final explicit = _authSessionEndpoint.trim();
    if (explicit.isNotEmpty) {
      final parsed = Uri.tryParse(explicit);
      if (parsed != null) {
        return parsed;
      }
    }

    final path = reportUri.path.endsWith('/')
        ? '${reportUri.path}session'
        : '${reportUri.path}/session';
    return reportUri.replace(path: path, query: null, fragment: null);
  }

  static bool _isValidHttpsUri(Uri? uri) {
    if (uri == null) {
      return false;
    }
    return uri.scheme.toLowerCase() == 'https' && uri.host.trim().isNotEmpty;
  }

  static IssueReportRateLimitException _buildServerRateLimitException(
    http.Response response,
    DateTime nowUtc,
  ) {
    final retryAfter =
        _parseRetryAfter(response.headers['retry-after'], nowUtc) ??
        const Duration(minutes: 5);
    return IssueReportRateLimitException(
      'Support is temporarily busy. Please wait ${_formatRetryAfter(retryAfter)} before trying again.',
      retryAfter: retryAfter,
    );
  }

  static Duration? _parseRetryAfter(String? rawValue, DateTime nowUtc) {
    final raw = rawValue?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }

    final asSeconds = int.tryParse(raw);
    if (asSeconds != null && asSeconds > 0) {
      final clampedSeconds = asSeconds.clamp(1, _maxServerRetryAfter.inSeconds);
      return Duration(seconds: clampedSeconds);
    }

    final asDate = _parseUtc(raw);
    if (asDate == null) {
      return null;
    }

    final diff = asDate.difference(nowUtc);
    if (diff <= Duration.zero) {
      return null;
    }

    if (diff > _maxServerRetryAfter) {
      return _maxServerRetryAfter;
    }
    return diff;
  }

  static DateTime? _parseUtc(String? value) {
    if (value == null || value.trim().isEmpty) {
      return null;
    }
    final parsed = DateTime.tryParse(value.trim());
    if (parsed == null) {
      return null;
    }
    return parsed.toUtc();
  }

  static String _generateOpaqueId({String prefix = 'id'}) {
    final bytes = List<int>.generate(
      18,
      (_) => _secureRandom.nextInt(256),
      growable: false,
    );
    final token = base64UrlEncode(bytes).replaceAll('=', '');
    return '$prefix-$token';
  }

  static Future<Map<String, Object?>?> _buildScreenshotPayload(
    File file,
  ) async {
    try {
      final size = await file.length();
      if (size <= 0 || size > _maxInlineScreenshotBytes) {
        return null;
      }
      final bytes = await file.readAsBytes();
      final fileName = file.path.replaceAll('\\', '/').split('/').last;
      final digest = await _sha256.hash(bytes);
      final digestHex = _bytesToHex(digest.bytes);
      return {
        'file_name': fileName,
        'mime_type': _guessMimeType(fileName),
        'bytes_base64': base64Encode(bytes),
        'bytes_sha256_hex': digestHex,
      };
    } catch (_) {
      return null;
    }
  }

  static Future<String> _buildSupportIdempotencyKey({
    required String reporterId,
    required String title,
    required String description,
    required String screenshotDigest,
    required DateTime nowUtc,
  }) async {
    final bucketMinutes = _idempotencyBucket.inMinutes.clamp(1, 24 * 60);
    final bucketValue =
        nowUtc.millisecondsSinceEpoch ~/
        Duration(minutes: bucketMinutes).inMilliseconds;
    final canonical = [
      'support',
      reporterId.trim().toLowerCase(),
      title.trim().toLowerCase(),
      description.trim().toLowerCase(),
      screenshotDigest.trim().toLowerCase(),
      '$bucketValue',
    ].join('|');

    final digest = await _sha256.hash(utf8.encode(canonical));
    final digestHex = _bytesToHex(digest.bytes);
    return 'sup-$digestHex';
  }

  static String _bytesToHex(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static bool get _hasMailServiceEndpoint => _endpoint.trim().isNotEmpty;

  static String _guessMimeType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) {
      return 'image/png';
    }
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    if (lower.endsWith('.webp')) {
      return 'image/webp';
    }
    return 'application/octet-stream';
  }

  static Future<Map<String, Object?>> _buildDiagnosticsSnapshot() async {
    final diagnostics = <String, Object?>{};

    try {
      final eventCounts = await OperationalEventService.getEventCounts();
      if (eventCounts.isNotEmpty) {
        diagnostics['operational_event_counts'] = eventCounts;
      }
    } catch (_) {}

    try {
      final recentEvents = await OperationalEventService.getRecentEvents();
      if (recentEvents.isNotEmpty) {
        diagnostics['recent_operational_events'] = recentEvents.length > 20
            ? recentEvents.sublist(recentEvents.length - 20)
            : recentEvents;
      }
    } catch (_) {}

    try {
      final stabilityChecks = await NativeChannelService.getStabilityChecks();
      if (stabilityChecks.isNotEmpty) {
        diagnostics['stability_checks'] = stabilityChecks;
      }
    } catch (_) {}

    try {
      final monitoring = await NativeChannelService.getMonitoringDiagnostics();
      diagnostics['monitoring_diagnostics'] = {
        'loop_count': monitoring.loopCount,
        'avg_poll_delay_ms': monitoring.averagePollDelayMs,
        'lock_triggers': monitoring.lockTriggers,
        'used_heap_mb': monitoring.usedHeapMb,
        'process_pss_mb': monitoring.processPssMb,
        'battery_percent': monitoring.batteryPercent,
        'monitor_profile': monitoring.monitorProfile,
        'last_trigger_at': monitoring.lastTriggerAt?.toIso8601String(),
      };
    } catch (_) {}

    return diagnostics;
  }

  static Future<String> _getOrCreateReporterId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_reporterIdKey)?.trim();
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final next = _generateOpaqueId(prefix: 'user');
    await prefs.setString(_reporterIdKey, next);
    return next;
  }
}
