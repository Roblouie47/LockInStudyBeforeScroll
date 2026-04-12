import 'package:flutter_test/flutter_test.dart';
import 'package:lockin_study_before_scroll/core/config/app_feature_config.dart';
import 'package:lockin_study_before_scroll/core/services/app_share_service.dart';

void main() {
  test('AI integration notice uses the required English copy', () {
    expect(
      AppFeatureConfig.aiIntegrationNoticeMessage,
      'AI Integration unlocks after 2,000 downloads. Share the app to unlock it sooner.',
    );
  });

  test('share message uses the centralized Play Store link', () {
    expect(
      AppFeatureConfig.playStoreUrl,
      'https://play.google.com/store/apps/details?id=com.lockin.study',
    );
    expect(
      AppShareService.buildShareMessage(),
      'Check out this app on Google Play: ${AppFeatureConfig.playStoreUrl}',
    );
  });
}
