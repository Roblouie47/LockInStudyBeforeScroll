class RewardedAdTimingRule {
  const RewardedAdTimingRule({
    required this.displayWatchDuration,
    required this.minimumWatchDurationToContinue,
    required this.requireRewardToContinue,
  });

  final Duration displayWatchDuration;
  final Duration minimumWatchDurationToContinue;
  final bool requireRewardToContinue;
}

class AppOpenAdTimingRule {
  const AppOpenAdTimingRule({
    required this.preferredWatchDuration,
    required this.maxWatchDuration,
  });

  final Duration preferredWatchDuration;
  final Duration maxWatchDuration;
}

class AdTimingPolicy {
  const AdTimingPolicy._();

  static const Duration createQuizInitialRequiredWatchDuration = Duration(
    seconds: 30,
  );
  static const Duration createQuizInitialMinimumContinueWatchDuration =
      Duration(seconds: 20);
  static const Duration createQuizStep4RequiredWatchDuration = Duration(
    seconds: 20,
  );
  static const Duration appOpenPreferredDuration = Duration(seconds: 5);
  static const Duration appOpenMaxDuration = Duration(seconds: 10);

  static const RewardedAdTimingRule createQuizInitialRewarded =
      RewardedAdTimingRule(
        displayWatchDuration: createQuizInitialRequiredWatchDuration,
        minimumWatchDurationToContinue:
            createQuizInitialMinimumContinueWatchDuration,
        requireRewardToContinue: false,
      );

  static const RewardedAdTimingRule createQuizStep4Rewarded =
      RewardedAdTimingRule(
        displayWatchDuration: createQuizStep4RequiredWatchDuration,
        minimumWatchDurationToContinue: createQuizStep4RequiredWatchDuration,
        requireRewardToContinue: false,
      );

  static const AppOpenAdTimingRule appOpen = AppOpenAdTimingRule(
    preferredWatchDuration: appOpenPreferredDuration,
    maxWatchDuration: appOpenMaxDuration,
  );
}
