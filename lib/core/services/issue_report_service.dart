import 'dart:convert';
import 'dart:io';

import 'package:flutter_email_sender/flutter_email_sender.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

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

    if (screenshotPath != null && screenshotPath.trim().isNotEmpty) {
      final file = File(screenshotPath.trim());
      if (await file.exists()) {
        attachmentPaths.add(file.path);
        screenshotPayload = await _buildScreenshotPayload(file);
      }
    }

    final body = '''
Issue report (Contact Support -> Report Issue)

User ID: $reporterId
Timestamp (UTC): ${now.toIso8601String()}
Platform: ${Platform.operatingSystem}

Title:
$cleanTitle

Description:
$cleanDescription

Attachment included: ${attachmentPaths.isNotEmpty ? 'yes' : 'no'}
''';

    final reportPayload = <String, Object?>{
      'user_id': reporterId,
      'timestamp_utc': now.toIso8601String(),
      'platform': Platform.operatingSystem,
      'title': cleanTitle,
      'description': cleanDescription,
      'target_email': targetEmail,
      'attachment_included': attachmentPaths.isNotEmpty,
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

  static Future<bool> _submitToMailService(
    Map<String, Object?> payload,
  ) async {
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

  static Future<Map<String, Object?>?> _buildScreenshotPayload(File file) async {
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
