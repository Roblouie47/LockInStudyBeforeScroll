import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'local_ai_quiz_service.dart';

enum QuizGenerationMode { aiAssisted, offlineExtraction }

class QuizInternetConnectionStatus {
  const QuizInternetConnectionStatus({
    required this.isOnline,
    required this.checkFailed,
  });

  final bool isOnline;
  final bool checkFailed;
}

class QuizGenerationAvailability {
  const QuizGenerationAvailability({
    required this.isOnline,
    required this.aiAvailable,
    required this.mode,
    required this.statusLabel,
    required this.statusMessage,
    required this.usesOfflineExtraction,
  });

  final bool isOnline;
  final bool aiAvailable;
  final QuizGenerationMode mode;
  final String statusLabel;
  final String statusMessage;
  final bool usesOfflineExtraction;
}

class QuizGenerationModeService {
  const QuizGenerationModeService._();

  static Future<QuizGenerationAvailability> resolve({
    LocalAiQuizService? localAi,
  }) async {
    final aiService = localAi ?? const LocalAiQuizService();
    final connectionStatus = await checkInternetConnection();
    final isOnline = connectionStatus.isOnline;
    final aiAvailable = await aiService.isAvailable();

    if (!isOnline) {
      return const QuizGenerationAvailability(
        isOnline: false,
        aiAvailable: false,
        mode: QuizGenerationMode.offlineExtraction,
        statusLabel: 'Smart offline engine',
        statusMessage:
            'Offline mode is on. LockIn builds questions from your exact source text.',
        usesOfflineExtraction: true,
      );
    }

    if (!aiAvailable) {
      return const QuizGenerationAvailability(
        isOnline: true,
        aiAvailable: false,
        mode: QuizGenerationMode.offlineExtraction,
        statusLabel: 'Smart offline engine',
        statusMessage:
            'Offline mode is active. Quiz generation stays local and source-based.',
        usesOfflineExtraction: true,
      );
    }

    return const QuizGenerationAvailability(
      isOnline: true,
      aiAvailable: true,
      mode: QuizGenerationMode.offlineExtraction,
      statusLabel: 'Smart offline engine + AI assist ready',
      statusMessage:
          'Offline mode stays in control. Local AI assist is ready if needed.',
      usesOfflineExtraction: true,
    );
  }

  static Future<QuizInternetConnectionStatus> checkInternetConnection() async {
    if (!(Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isWindows ||
        Platform.isLinux ||
        Platform.isMacOS)) {
      return const QuizInternetConnectionStatus(
        isOnline: false,
        checkFailed: false,
      );
    }
    try {
      final results = await Connectivity().checkConnectivity();
      return QuizInternetConnectionStatus(
        isOnline: !results.contains(ConnectivityResult.none),
        checkFailed: false,
      );
    } catch (_) {
      return const QuizInternetConnectionStatus(
        isOnline: false,
        checkFailed: true,
      );
    }
  }

  static Future<bool> hasInternetConnection() async {
    final status = await checkInternetConnection();
    return status.isOnline;
  }
}
