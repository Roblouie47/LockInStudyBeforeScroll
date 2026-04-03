import 'dart:convert';
import 'dart:io';

import 'package:flutter_email_sender/flutter_email_sender.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'native_channel_service.dart';
import 'operational_event_service.dart';

class IssueReportService {
  IssueReportService._();

  static const String targetEmail = 'roblouie670@gmail.com';
  static const _reporterIdKey = 'support_reporter_user_id_v1';
  static const _endpoint = String.fromEnvironment(
    'ISSUE_REPORT_ENDPOINT',
    defaultValue: '',
  );
  static const _authToken = String.fromEnvironment(
    'ISSUE_REPORT_AUTH_TOKEN',
    defaultValue: '',
  );
  static const _requestTimeout = Duration(seconds: 18);
  static const _maxInlineScreenshotBytes = 2 * 1024 * 1024;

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

    final now = DateTime.now().toUtc();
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
    try {
      final uri = Uri.parse(_endpoint.trim());
      final response = await http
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
    } catch (_) {
      return false;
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
