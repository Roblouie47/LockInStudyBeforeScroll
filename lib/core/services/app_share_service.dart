import 'package:share_plus/share_plus.dart';

import '../config/app_feature_config.dart';

class AppShareService {
  AppShareService._();

  static String buildShareMessage() => AppFeatureConfig.playStoreShareMessage;

  static Future<bool> shareText({
    required String message,
    String? subject,
  }) async {
    final normalizedMessage = message.trim();
    if (normalizedMessage.isEmpty) {
      return false;
    }
    try {
      final result = await Share.share(
        normalizedMessage,
        subject: subject,
      );
      return result.status != ShareResultStatus.unavailable;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareApp() async {
    return shareText(
      message: buildShareMessage(),
      subject: 'LockIn on Google Play',
    );
  }
}
