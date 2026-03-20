class AppFeatureConfig {
  AppFeatureConfig._();

  static const int aiIntegrationRequiredDownloads = 2000;
  static const String playStorePackageId = 'com.lockin.app';
  static const String playStoreUrl =
      'https://play.google.com/store/apps/details?id=$playStorePackageId';
  static const bool aiIntegrationUnlocked = bool.fromEnvironment(
    'LOCKIN_AI_INTEGRATION_UNLOCKED',
    defaultValue: false,
  );

  static String get aiIntegrationNoticeMessage =>
      'AI Integration unlocks after 2,000 downloads. Share the app to unlock it sooner.';

  static String get playStoreShareMessage =>
      'Check out this app on Google Play: $playStoreUrl';
}
