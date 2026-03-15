import 'package:flutter/services.dart';

import '../models/models.dart';

class NativeChannelService {
  NativeChannelService._();

  static const MethodChannel _channel = MethodChannel('lockin/native');

  static Future<Map<String, dynamic>> checkPermissions() async {
    final raw = await _channel.invokeMethod<dynamic>('checkPermissions');
    return Map<String, dynamic>.from(raw as Map);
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

  static Future<void> startMonitoring() async {
    await _channel.invokeMethod<void>('startMonitoring');
  }

  static Future<void> stopMonitoring() async {
    await _channel.invokeMethod<void>('stopMonitoring');
  }

  static Future<MonitoringDiagnosticsModel> getMonitoringDiagnostics() async {
    final raw = await _channel.invokeMethod<dynamic>('getMonitoringDiagnostics');
    final map = Map<String, Object?>.from((raw as Map?) ?? <String, Object?>{});
    return MonitoringDiagnosticsModel.fromMap(map);
  }

  static Future<Map<String, dynamic>> getStabilityChecks() async {
    final raw = await _channel.invokeMethod<dynamic>('getStabilityChecks');
    return Map<String, dynamic>.from((raw as Map?) ?? <String, dynamic>{});
  }

  static Future<void> syncLockedApps(List<String> packageNames) async {
    await _channel.invokeMethod<void>('syncLockedApps', {
      'packageNames': packageNames,
    });
  }

  static Future<Map<String, dynamic>?> consumePendingLockRequest() async {
    final raw = await _channel.invokeMethod<dynamic>('consumePendingLockRequest');
    if (raw == null) {
      return null;
    }
    return Map<String, dynamic>.from(raw as Map);
  }

  static Future<String> extractTextFromFile(String path) async {
    final raw = await _channel.invokeMethod<String>('extractTextFromFile', {
      'path': path,
    });
    return raw ?? '';
  }

  static Future<List<Map<String, dynamic>>> generateQuestionsFromText({
    required int noteId,
    required String noteText,
    int targetCount = 12,
    String difficulty = 'medium',
    String? sourceFile,
    bool exactMode = false,
  }) async {
    final raw = await _channel.invokeMethod<dynamic>('generateQuestionsFromText', {
      'noteId': noteId,
      'noteText': noteText,
      'targetCount': targetCount,
      'difficulty': difficulty,
      'sourceFile': sourceFile,
      'exactMode': exactMode,
    });

    final rows = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return rows;
  }
}
