class QuizGenerationFollowUpService {
  const QuizGenerationFollowUpService._();

  static Future<void> runSteps({
    required Map<String, Future<void> Function()> steps,
    required Future<void> Function(
      String step,
      Object error,
      StackTrace stackTrace,
    )
    onStepError,
  }) async {
    for (final entry in steps.entries) {
      try {
        await entry.value();
      } catch (error, stackTrace) {
        await onStepError(entry.key, error, stackTrace);
      }
    }
  }
}
