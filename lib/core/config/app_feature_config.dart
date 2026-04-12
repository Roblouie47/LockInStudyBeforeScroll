class AppFeatureConfig {
  AppFeatureConfig._();

  static const int aiIntegrationRequiredDownloads = 2000;
  static const int maxQuizSourceTextChars = 160000;
  static const int maxQuizQuestionGenerationCount = 40;
  static const int maxNativeMethodPathChars = 4096;
  static const String playStorePackageId = 'com.lockin.study';
  static const String playStoreUrl =
      'https://play.google.com/store/apps/details?id=$playStorePackageId';
  static const bool aiIntegrationUnlocked = bool.fromEnvironment(
    'LOCKIN_AI_INTEGRATION_UNLOCKED',
    defaultValue: false,
  );
  static const String localAiEndpoint = String.fromEnvironment(
    'LOCKIN_LOCAL_AI_ENDPOINT',
    defaultValue: 'http://127.0.0.1:4891/v1/chat/completions',
  );
  static const bool allowLocalAiLoopbackInProduction = bool.fromEnvironment(
    'LOCKIN_ALLOW_LOCAL_AI_LOOPBACK_IN_PROD',
    defaultValue: false,
  );
  static const String localAiTrustToken = String.fromEnvironment(
    'LOCKIN_LOCAL_AI_TRUST_TOKEN',
    defaultValue: '',
  );

  static String get aiIntegrationNoticeMessage =>
      'AI Integration unlocks after 2,000 downloads. Share the app to unlock it sooner.';

  static String get playStoreShareMessage =>
      'Check out this app on Google Play: $playStoreUrl';
}
