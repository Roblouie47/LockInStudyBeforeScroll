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

  static Future<void> openBatteryOptimizationSettings() async {
    await _channel.invokeMethod<void>('openBatteryOptimizationSettings');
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
    required String nonce,
    required int cloudProjectNumber,
  }) async {
    final normalizedNonce = nonce.trim();
    if (normalizedNonce.isEmpty || cloudProjectNumber <= 0) {
      return null;
    }
    final raw = await _channel.invokeMethod<dynamic>(
      'requestPlayIntegrityToken',
      {'nonce': normalizedNonce, 'cloudProjectNumber': cloudProjectNumber},
    );
    final token = (raw as String?)?.trim();
    if (token == null || token.isEmpty) {
      return null;
    }
    return token;
  }

  static Future<Map<String, dynamic>> getMonetizationRuntimeConfig() async {
    final raw = await _channel.invokeMethod<dynamic>('getMonetizationRuntimeConfig');
    return Map<String, dynamic>.from((raw as Map?) ?? <String, dynamic>{});
  }

  static Future<Map<String, dynamic>> getBillingSecurityPosture() async {
    final raw = await _channel.invokeMethod<dynamic>('getBillingSecurityPosture');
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

  static Future<String> extractTextFromFile(
    String path, {
    String? fileNameHint,
  }) async {
    final raw = await _channel.invokeMethod<String>('extractTextFromFile', {
      'path': path,
      if (fileNameHint != null && fileNameHint.trim().isNotEmpty)
        'fileNameHint': fileNameHint,
    });
    return raw ?? '';
  }

  static Future<List<ExtractedImageModel>> extractImagesFromFile(
    String path, {
    String? fileNameHint,
    String? sourceFileName,
  }) async {
    final raw = await _channel.invokeMethod<dynamic>('extractImagesFromFile', {
      'path': path,
      if (fileNameHint != null && fileNameHint.trim().isNotEmpty)
        'fileNameHint': fileNameHint,
      if (sourceFileName != null && sourceFileName.trim().isNotEmpty)
        'sourceFileName': sourceFileName,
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
    final raw = await _channel
        .invokeMethod<dynamic>('generateQuestionsFromText', {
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
