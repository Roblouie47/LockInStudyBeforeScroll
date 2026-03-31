import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockin_study_before_scroll/core/config/app_feature_config.dart';
import 'package:lockin_study_before_scroll/core/services/app_share_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generation_mode_service.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
  });

  test('rewarded ad messaging consistently uses the 30-second duration', () {
    expect(QuizActionAdService.rewardedAdDuration, const Duration(seconds: 30));
    expect(
      QuizAdAction.createQuiz.helperMessage,
      contains('30-second rewarded ad'),
    );
    expect(
      QuizAdAction.generateQuiz.helperMessage,
      contains('30-second rewarded ad'),
    );
  });

  testWidgets('offline users see a clear create-quiz internet notice', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: false,
            checkFailed: false,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Internet required'), findsOneWidget);
    expect(
      find.text(
        'Internet connection is required to create a new quiz. You can still review your saved quizzes and notes offline.',
      ),
      findsOneWidget,
    );
    expect(find.text('Create a Quiz'), findsNothing);
  });

  testWidgets('online users can continue into the create quiz wizard', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async {
            expect(action, QuizAdAction.createQuiz);
            return true;
          },
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Create a Quiz'), findsWidgets);
    expect(find.text('Step 1 of 4: Title'), findsOneWidget);
  });

  testWidgets('AI difficulty modes stay locked and Exact stays available', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async => true,
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Study file title'),
      'Reliable Notes',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('AI Integration'), findsNothing);


    for (final difficulty in const ['Easy', 'Medium', 'Hard']) {
      await tester.tap(find.text(difficulty));
      await tester.pumpAndSettle();

      expect(find.text('AI Integration locked'), findsOneWidget);
      expect(
        find.text(
          AppFeatureConfig.aiIntegrationNoticeMessage,
        ),
        findsOneWidget,
      );

      // Inline config string test for AI integration notice
      expect(
        AppFeatureConfig.aiIntegrationNoticeMessage,
        'AI Integration unlocks after 2,000 downloads. Share the app to unlock it sooner.',
      );

      // Inline config string test for Play Store link and share message
      expect(
        AppFeatureConfig.playStoreUrl,
        'https://play.google.com/store/apps/details?id=com.lockin.app',
      );
      expect(
        AppShareService.buildShareMessage(),
        'Check out this app on Google Play: ${AppFeatureConfig.playStoreUrl}',
      );

      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
    }

    expect(find.text('AI Integration'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('Step 3 of 4: Quiz Type'), findsOneWidget);
  });

  testWidgets('weak-topic regeneration action is no longer shown', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async => true,
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Regenerate weak-topic questions'), findsNothing);

    await tester.tap(
      find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Regenerate weak-topic questions'), findsNothing);
  });

  testWidgets(
    'preview review no longer shows the old available-item count picker',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async => true,
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Study file title'),
        'Communication Notes',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 3 of 4: Quiz Type'), findsOneWidget);
      expect(find.text('Questions per quiz type (max 100 each)'), findsNothing);

      await tester.tap(find.text('Identification'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('True/False'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Step 4 of 4:'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '''
Communication - process of sharing information
Noise - anything that disrupts the message
Feedback - response sent back to the speaker
Channel - pathway used to carry the message
Sender - source of the message
Receiver - person who gets the message
Message - information being communicated
Encoding - process of turning ideas into symbols
Decoding - process of interpreting the message
Context - situation surrounding the message
Barrier - obstacle that blocks understanding
Clarity - quality of being easy to understand
''');
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Review Preview'));
      await tester.pumpAndSettle();

      expect(find.text('Use these quiz items'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Use these quiz items'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Available quiz items'), findsNothing);
      expect(
        find.widgetWithText(FilledButton, 'Watch ad to generate'),
        findsOneWidget,
      );
    },
  );
}
