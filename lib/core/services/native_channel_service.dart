import 'package:flutter/services.dart';

import '../config/app_feature_config.dart';
import '../models/models.dart';

class NativeChannelService {
  NativeChannelService._();

  static const MethodChannel _channel = MethodChannel('lockin/native');
  static const int _maxPathLength = AppFeatureConfig.maxNativeMethodPathChars;
  static const int _maxNoteTextChars = AppFeatureConfig.maxQuizSourceTextChars;
  static const int _maxTargetQuestionCount =
      AppFeatureConfig.maxQuizQuestionGenerationCount;

  static String _normalizePath(String path) {
    final normalized = path.trim();
    if (normalized.isEmpty || normalized.length > _maxPathLength) {
      return '';
    }
    return normalized;
  }

  static String? _normalizeOptionalText(String? value, {int maxLength = 255}) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    if (normalized.length <= maxLength) {
      return normalized;
    }
    return normalized.substring(0, maxLength);
  }

  static String _normalizeDifficulty(String difficulty) {
    switch (difficulty.trim().toLowerCase()) {
      case 'easy':
      case 'medium':
      case 'hard':
      case 'exact':
        return difficulty.trim().toLowerCase();
      default:
        return 'medium';
    }
  }

  static int _normalizeTargetCount(int targetCount) {
    return targetCount.clamp(1, _maxTargetQuestionCount).toInt();
  }

  static Future<Map<String, dynamic>> checkPermissions() async {
    final raw = await _channel.invokeMethod<dynamic>('checkPermissions');
    return Map<String, dynamic>.from(raw as Map);
  }

  static Future<bool> openHttpsUrl(Uri uri) async {
    return await _channel.invokeMethod<bool>('openHttpsUrl', uri.toString()) ??
        false;
  }

  static Future<void> openUsageAccessSettings() async {
    await _channel.invokeMethod<void>('openUsageAccessSettings');
  }

  static Future<void> openOverlaySettings() async {
    await _channel.invokeMethod<void>('openOverlaySettings');
  }

  static Future<void> openAccessibilitySettings() async {
    await _channel.invokeMethod<void>('openAccessibilitySettings');
  }

  static Future<void> openBatteryOptimizationSettings() async {
    await _channel.invokeMethod<void>('openBatteryOptimizationSettings');
  }

  static Future<void> launchIssueReportEmail({
    required List<String> recipients,
    required String subject,
    required String body,
    List<String> attachmentPaths = const <String>[],
    bool isHtml = false,
  }) async {
    final normalizedRecipients = recipients
        .map((entry) => _normalizeOptionalText(entry))
        .whereType<String>()
        .toList(growable: false);
    final normalizedSubject =
        _normalizeOptionalText(subject, maxLength: 500) ?? '';
    final normalizedBody = _normalizeOptionalText(body, maxLength: 10000) ?? '';
    final normalizedAttachmentPaths = attachmentPaths
        .map(_normalizePath)
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);

    await _channel.invokeMethod<void>('launchIssueReportEmail', {
      'recipients': normalizedRecipients,
      'subject': normalizedSubject,
      'body': normalizedBody,
      'attachmentPaths': normalizedAttachmentPaths,
      'isHtml': isHtml,
    });
  }

  static void setProtectionStoppedHandler(void Function()? handler) {
    _channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              if (call.method == 'protectionStopped') {
                handler();
              }
            },
    );
  }

  static Future<void> startMonitoring() async {
    await _channel.invokeMethod<void>('startMonitoring');
  }

  static Future<void> stopMonitoring() async {
    await _channel.invokeMethod<void>('stopMonitoring');
  }

  static Future<List<Map<String, dynamic>>> getLaunchableApps() async {
    final raw = await _channel.invokeMethod<dynamic>('getLaunchableApps');
    return (raw as List<dynamic>? ?? <dynamic>[])
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList(growable: false);
  }

  static Future<Uint8List?> getAppIcon(String packageName) async {
    final normalized = packageName.trim();
    if (normalized.isEmpty) {
      return null;
    }
    final raw = await _channel.invokeMethod<dynamic>('getAppIcon', {
      'packageName': normalized,
    });
    if (raw is Uint8List) {
      return raw;
    }
    if (raw is List<int>) {
      return Uint8List.fromList(raw);
    }
    return null;
  }

  static Future<bool> launchAppByPackage(String packageName) async {
    final raw = await _channel.invokeMethod<dynamic>('launchAppByPackage', {
      'packageName': packageName,
    });
    return raw == true;
  }

  static Future<bool> moveTaskToBack() async {
    final raw = await _channel.invokeMethod<dynamic>('moveTaskToBack');
    return raw == true;
  }

  static Future<MonitoringDiagnosticsModel> getMonitoringDiagnostics() async {
    final raw = await _channel.invokeMethod<dynamic>(
      'getMonitoringDiagnostics',
    );
    final map = Map<String, Object?>.from((raw as Map?) ?? <String, Object?>{});
    return MonitoringDiagnosticsModel.fromMap(map);
  }

  static Future<MonitoringHealthModel> getMonitoringHealth() async {
    final raw = await _channel.invokeMethod<dynamic>('getMonitoringHealth');
    final map = Map<String, Object?>.from((raw as Map?) ?? <String, Object?>{});
    return MonitoringHealthModel.fromMap(map);
  }

  static Future<Map<String, dynamic>> getStabilityChecks() async {
    final raw = await _channel.invokeMethod<dynamic>('getStabilityChecks');
    return Map<String, dynamic>.from((raw as Map?) ?? <String, dynamic>{});
  }

  static Future<String?> requestPlayIntegrityToken({
    String? nonce,
    String? requestHash,
    required int cloudProjectNumber,
  }) async {
    final normalizedNonce = nonce?.trim() ?? '';
    final normalizedRequestHash = requestHash?.trim() ?? '';
    if ((normalizedNonce.isEmpty && normalizedRequestHash.isEmpty) ||
        cloudProjectNumber <= 0) {
      return null;
    }
    final raw = await _channel
        .invokeMethod<dynamic>('requestPlayIntegrityToken', {
          if (normalizedNonce.isNotEmpty) 'nonce': normalizedNonce,
          if (normalizedRequestHash.isNotEmpty)
            'requestHash': normalizedRequestHash,
          'cloudProjectNumber': cloudProjectNumber,
        });
    final token = (raw as String?)?.trim();
    if (token == null || token.isEmpty) {
      return null;
    }
    return token;
  }

  static Future<Map<String, dynamic>> getMonetizationRuntimeConfig() async {
    final raw = await _channel.invokeMethod<dynamic>(
      'getMonetizationRuntimeConfig',
    );
    return Map<String, dynamic>.from((raw as Map?) ?? <String, dynamic>{});
  }

  static Future<Map<String, dynamic>> getBillingSecurityPosture() async {
    final raw = await _channel.invokeMethod<dynamic>(
      'getBillingSecurityPosture',
    );
    return Map<String, dynamic>.from((raw as Map?) ?? <String, dynamic>{});
  }

  static Future<void> syncLockedApps(
    List<String> packageNames, {
    Map<String, Map<String, dynamic>>? configs,
  }) async {
    await _channel.invokeMethod<void>('syncLockedApps', {
      'packageNames': packageNames,
      if (configs != null) 'configs': configs,
    });
  }

  static Future<Map<String, dynamic>?> consumePendingLockRequest() async {
    final raw = await _channel.invokeMethod<dynamic>(
      'consumePendingLockRequest',
    );
    if (raw == null) {
      return null;
    }
    return Map<String, dynamic>.from(raw as Map);
  }

  static Future<void> reportLockOverlayLaunchEvent({
    required String event,
    String? packageName,
    String? requestToken,
    String? detail,
  }) async {
    final normalizedEvent = event.trim();
    if (normalizedEvent.isEmpty) {
      return;
    }

    try {
      await _channel.invokeMethod<void>('reportLockOverlayLaunchEvent', {
        'event': normalizedEvent,
        if (packageName != null && packageName.trim().isNotEmpty)
          'packageName': packageName.trim(),
        if (requestToken != null && requestToken.trim().isNotEmpty)
          'requestToken': requestToken.trim(),
        if (detail != null && detail.trim().isNotEmpty) 'detail': detail.trim(),
      });
    } on MissingPluginException {
      // Ignore in widget tests and non-Android environments.
    } on PlatformException {
      // Keep the lock flow resilient even if native diagnostics are unavailable.
    }
  }

  static Future<String> extractTextFromFile(
    String path, {
    String? fileNameHint,
  }) async {
    final normalizedPath = _normalizePath(path);
    if (normalizedPath.isEmpty) {
      return '';
    }
    final normalizedFileNameHint = _normalizeOptionalText(fileNameHint);
    final raw = await _channel.invokeMethod<String>('extractTextFromFile', {
      'path': normalizedPath,
      if (normalizedFileNameHint != null)
        'fileNameHint': normalizedFileNameHint,
    });
    return raw ?? '';
  }

  static Future<Map<String, dynamic>> extractTextFromFileDetailed(
    String path, {
    String? fileNameHint,
  }) async {
    final normalizedPath = _normalizePath(path);
    if (normalizedPath.isEmpty) {
      return <String, dynamic>{};
    }
    final normalizedFileNameHint = _normalizeOptionalText(fileNameHint);
    final raw = await _channel
        .invokeMethod<dynamic>('extractTextFromFileDetailed', {
          'path': normalizedPath,
          if (normalizedFileNameHint != null)
            'fileNameHint': normalizedFileNameHint,
        });
    return Map<String, dynamic>.from((raw as Map?) ?? <String, dynamic>{});
  }

  static Future<List<ExtractedImageModel>> extractImagesFromFile(
    String path, {
    String? fileNameHint,
    String? sourceFileName,
  }) async {
    final normalizedPath = _normalizePath(path);
    if (normalizedPath.isEmpty) {
      return const <ExtractedImageModel>[];
    }
    final normalizedFileNameHint = _normalizeOptionalText(fileNameHint);
    final normalizedSourceFileName = _normalizeOptionalText(sourceFileName);
    final raw = await _channel.invokeMethod<dynamic>('extractImagesFromFile', {
      'path': normalizedPath,
      if (normalizedFileNameHint != null)
        'fileNameHint': normalizedFileNameHint,
      if (normalizedSourceFileName != null)
        'sourceFileName': normalizedSourceFileName,
    });

    return (raw as List<dynamic>? ?? <dynamic>[])
        .whereType<Map>()
        .map((entry) => Map<String, Object?>.from(entry))
        .map(ExtractedImageModel.fromMap)
        .where((image) => image.path.trim().isNotEmpty)
        .toList(growable: false);
  }

  static Future<List<Map<String, dynamic>>> generateQuestionsFromText({
    required int noteId,
    required String noteText,
    int targetCount = 12,
    String difficulty = 'medium',
    String? sourceFile,
    bool exactMode = false,
  }) async {
    final normalizedNoteText = noteText.trim();
    if (normalizedNoteText.isEmpty) {
      return const <Map<String, dynamic>>[];
    }
    final boundedNoteText = normalizedNoteText.length <= _maxNoteTextChars
        ? normalizedNoteText
        : normalizedNoteText.substring(0, _maxNoteTextChars);
    final normalizedTargetCount = _normalizeTargetCount(targetCount);
    final normalizedDifficulty = _normalizeDifficulty(difficulty);
    final normalizedSourceFile = _normalizeOptionalText(sourceFile);
    final normalizedNoteId = noteId < 0 ? 0 : noteId;

    final raw = await _channel
        .invokeMethod<dynamic>('generateQuestionsFromText', {
          'noteId': normalizedNoteId,
          'noteText': boundedNoteText,
          'targetCount': normalizedTargetCount,
          'difficulty': normalizedDifficulty,
          if (normalizedSourceFile != null) 'sourceFile': normalizedSourceFile,
          'exactMode': exactMode,
        });

    final rows = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return rows;
  }
}
