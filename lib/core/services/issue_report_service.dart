import 'dart:convert';
import 'dart:io';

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

class IssueReportService {
  IssueReportService._();

  static const String targetEmail = 'support@lockinapp.dev';
  static const _reporterIdKey = 'support_reporter_user_id_v1';
  static const _endpoint = String.fromEnvironment(
    'ISSUE_REPORT_ENDPOINT',
    defaultValue: '',
  );
  static const _authToken = String.fromEnvironment(
    'ISSUE_REPORT_AUTH_TOKEN',
    defaultValue: '',
  );
  static const _tlsPins = String.fromEnvironment(
    'ISSUE_REPORT_TLS_PINS',
    defaultValue: '',
  );
  static const _requestTimeout = Duration(seconds: 18);
  static const _maxInlineScreenshotBytes = 2 * 1024 * 1024;
  static const _rateLimitHistoryKey =
      'support_issue_report_attempt_history_ms_v1';
  static const _rateLimitBlockedUntilMsKey =
      'support_issue_report_blocked_until_ms_v1';
  static const _rateLimitLastAttemptAtMsKey =
      'support_issue_report_last_attempt_at_ms_v1';
  static const _tapCooldown = Duration(seconds: 4);
  static const _rateLimitWindow = Duration(minutes: 15);
  static const _maxRequestsPerWindow = 4;
  static const _temporaryBlockDuration = Duration(minutes: 20);
  static DateTime Function()? _debugNowOverride;

  static DateTime _now() => _debugNowOverride?.call() ?? DateTime.now();

  static void debugSetNowOverride(DateTime Function()? value) {
    _debugNowOverride = value;
  }

  static Future<void> debugResetRateLimitForTesting() async {
    _debugNowOverride = null;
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
    final cleanTitle = title.trim();
    final cleanDescription = description.trim();
    if (cleanTitle.isEmpty || cleanDescription.isEmpty) {
      throw StateError('ISSUE_REPORT_INVALID_INPUT');
    }

    await _enforceRateLimit();

    final now = _now().toUtc();
    final reporterId = await _getOrCreateReporterId();
    final attachmentPaths = <String>[];
    Map<String, Object?>? screenshotPayload;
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

    final body = _buildCleanIssueEmailBody(
      title: cleanTitle,
      description: cleanDescription,
      hasAttachment: attachmentPaths.isNotEmpty,
    );

    final reportPayload = <String, Object?>{
      'user_id': reporterId,
      'timestamp_utc': now.toIso8601String(),
      'platform': Platform.operatingSystem,
      'title': cleanTitle,
      'description': cleanDescription,
      'target_email': targetEmail,
      'attachment_included': attachmentPaths.isNotEmpty,
      'include_debug_report': includeDebugReport,
      if (shouldCollectDiagnostics && diagnostics.isNotEmpty)
        'diagnostics': diagnostics,
      if (screenshotPayload != null) 'screenshot': screenshotPayload,
    };

    if (_endpoint.trim().isNotEmpty) {
      final delivered = await _submitToMailService(reportPayload);
      if (delivered) {
        return;
      }
    }

    final email = Email(
      recipients: const [targetEmail],
      subject: '[LockIn Issue Report] $cleanTitle',
      body: body,
      attachmentPaths: attachmentPaths,
      isHTML: false,
    );

    await FlutterEmailSender.send(email);
  }

  static Future<void> _enforceRateLimit() async {
    final prefs = await SharedPreferences.getInstance();
    final now = _now();
    final nowMs = now.millisecondsSinceEpoch;

    final blockedUntilMs = prefs.getInt(_rateLimitBlockedUntilMsKey) ?? 0;
    if (blockedUntilMs > nowMs) {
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

  static Future<bool> _submitToMailService(Map<String, Object?> payload) async {
    final endpoint = _endpoint.trim();
    if (endpoint.isEmpty) {
      return false;
    }

    final uri = Uri.parse(endpoint);
    if (uri.scheme.toLowerCase() != 'https') {
      await OperationalEventService.logEvent(
        'issue_report_insecure_endpoint_blocked',
      );
      return false;
    }

    final hasBearerToken = _authToken.trim().isNotEmpty;
    final pins = PinnedHttpClient.parseSha256Pins(_tlsPins);
    if (hasBearerToken && pins.isEmpty) {
      await OperationalEventService.logEvent(
        'issue_report_transport_pins_missing',
      );
      return false;
    }

    final usePinnedTransport = hasBearerToken || pins.isNotEmpty;
    final client = usePinnedTransport
        ? PinnedHttpClient(
            allowedHosts: <String>{uri.host.toLowerCase()},
            sha256Pins: pins,
            connectTimeout: _requestTimeout,
          )
        : http.Client();

    try {
      final response = await client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              if (_authToken.trim().isNotEmpty)
                'Authorization': 'Bearer ${_authToken.trim()}',
            },
            body: jsonEncode(payload),
          )
          .timeout(_requestTimeout);

      return response.statusCode >= 200 && response.statusCode < 300;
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
      return {
        'file_name': fileName,
        'mime_type': _guessMimeType(fileName),
        'bytes_base64': base64Encode(bytes),
      };
    } catch (_) {
      return null;
    }
  }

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

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final next = 'user-$stamp';
    await prefs.setString(_reporterIdKey, next);
    return next;
  }
}
