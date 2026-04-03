import 'package:share_plus/share_plus.dart';

import '../config/app_feature_config.dart';

class AppShareService {
  AppShareService._();

  static String buildShareMessage() => AppFeatureConfig.playStoreShareMessage;

  static Future<bool> shareApp() async {
    try {
      final result = await Share.share(
        buildShareMessage(),
        subject: 'LockIn on Google Play',
      );

      return result.status != ShareResultStatus.unavailable;
    } catch (_) {
      return false;
    }
  }
}
