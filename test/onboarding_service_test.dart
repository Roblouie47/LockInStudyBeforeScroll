import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/onboarding_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'marks setup as complete when a saved quiz set already exists',
    () async {
      SharedPreferences.setMockInitialValues({
        'onboarding_uploaded': false,
        'onboarding_generated': false,
        'onboarding_unlocked': false,
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestions':
                return <Map<String, Object?>>[
                  {
                    'id': 1,
                    'note_id': 10,
                    'question_text': 'What is communication?',
                    'option_a': 'Process of sharing information',
                    'option_b': 'A random message',
                    'option_c': 'A broken signal',
                    'option_d': 'A study timer',
                    'correct_option': 0,
                    'difficulty': 'medium',
                    'source_file': 'communication.txt',
                    'question_type': 'multiple_choice',
                  },
                ];
              default:
                return null;
            }
          });

      final progress = await OnboardingService.getProgress();

      expect(progress.uploaded, isTrue);
      expect(progress.generated, isTrue);
      expect(progress.ready, isTrue);
      expect(progress.completedSteps, 3);
      expect(progress.isComplete, isTrue);
    },
  );

  test(
    'keeps generated setup progress after restart by persisting recovered flags',
    () async {
      SharedPreferences.setMockInitialValues({
        'onboarding_uploaded': false,
        'onboarding_generated': false,
        'onboarding_unlocked': false,
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestions':
                return <Map<String, Object?>>[
                  {
                    'id': 1,
                    'note_id': 10,
                    'question_text': 'What is feedback?',
                    'option_a': 'The response to a message',
                    'option_b': 'A noise barrier',
                    'option_c': 'A file type',
                    'option_d': 'A timer',
                    'correct_option': 0,
                    'difficulty': 'medium',
                    'source_file': 'feedback.txt',
                    'question_type': 'multiple_choice',
                  },
                ];
              default:
                return null;
            }
          });

      final firstLoad = await OnboardingService.getProgress();
      expect(firstLoad.isComplete, isTrue);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);

      final secondLoad = await OnboardingService.getProgress();
      expect(secondLoad.uploaded, isTrue);
      expect(secondLoad.generated, isTrue);
      expect(secondLoad.completedSteps, 3);
      expect(secondLoad.isComplete, isTrue);
    },
  );
}
