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
  static const String referralBackendBaseUrl = String.fromEnvironment(
    'REFERRAL_BACKEND_BASE_URL',
    defaultValue: '',
  );
  static const String referralBackendTlsPins = String.fromEnvironment(
    'REFERRAL_BACKEND_TLS_PINS',
    defaultValue: '',
  );
  static const String googleSignInServerClientId = String.fromEnvironment(
    'GOOGLE_SIGN_IN_SERVER_CLIENT_ID',
    defaultValue: '',
  );
  static const String referralDeepLinkHost = String.fromEnvironment(
    'REFERRAL_DEEP_LINK_HOST',
    defaultValue: 'lockin.app',
  );
  static const String referralInvitePath = String.fromEnvironment(
    'REFERRAL_INVITE_PATH',
    defaultValue: '/invite',
  );

  static Set<String> get referralDeepLinkAllowedHosts {
    final normalizedHost = referralDeepLinkHost.trim().toLowerCase();
    if (normalizedHost.isEmpty) {
      return const <String>{'lockin.app', 'www.lockin.app'};
    }

    if (normalizedHost.startsWith('www.') && normalizedHost.length > 4) {
      return <String>{normalizedHost, normalizedHost.substring(4)};
    }

    return <String>{normalizedHost, 'www.$normalizedHost'};
  }

  static String get aiIntegrationNoticeMessage =>
      'AI Integration unlocks after 2,000 downloads. Share the app to unlock it sooner.';

  static String get playStoreShareMessage =>
      'Check out this app on Google Play: $playStoreUrl';
}
