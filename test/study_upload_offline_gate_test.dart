import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/config/app_feature_config.dart';
import 'package:lockin_study_before_scroll/core/services/app_share_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generation_mode_service.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');
  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

  Future<void> expectNoOverflow(WidgetTester tester) async {
    await tester.pump();
    final exception = tester.takeException();
    if (exception == null) {
      return;
    }
    expect(
      exception.toString(),
      isNot(contains('overflowed')),
      reason: exception.toString(),
    );
  }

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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
          return '';
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null);
    SharedPreferences.setMockInitialValues({});
  });

  test('rewarded ad messaging consistently uses the 10-second duration', () {
    expect(QuizActionAdService.rewardedAdDuration, const Duration(seconds: 10));
    expect(
      QuizAdAction.createQuiz.helperMessage,
      contains('10-second rewarded ad'),
    );
    expect(
      QuizAdAction.generateQuiz.helperMessage,
      contains('10-second rewarded ad'),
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
    final createActionButtons = tester
        .widgetList<FilledButton>(
          find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
        )
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(createActionButtons, isNotEmpty);
    createActionButtons.first.onPressed!.call();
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
      expect(find.text('Share App'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      expect(
        find.text(AppFeatureConfig.aiIntegrationNoticeMessage),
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

      await tester.tap(find.widgetWithText(TextButton, 'Not now'));
      await tester.pumpAndSettle();
    }

    expect(find.text('AI Integration'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('Step 3 of 4: Quiz Type'), findsOneWidget);
  });

  testWidgets(
    'step 3 quiz type cards stay fully visible with complete borders on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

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
        'Step 3 Visibility Check',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 3 of 4: Quiz Type'), findsOneWidget);

      final nextBeforeSelection = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Next'),
      );
      expect(nextBeforeSelection.onPressed, isNull);

      final screenWidth =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final screenHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;

      for (final type in studyQuizTypes()) {
        final tileFinder = find.byKey(
          ValueKey<String>('create-quiz-type-${type.id}'),
        );
        expect(tileFinder, findsOneWidget);

        await tester.ensureVisible(tileFinder);
        await tester.pumpAndSettle();

        final tileRect = tester.getRect(tileFinder);
        expect(tileRect.left, greaterThanOrEqualTo(0));
        expect(tileRect.top, greaterThanOrEqualTo(0));
        expect(tileRect.right, lessThanOrEqualTo(screenWidth));
        expect(tileRect.bottom, lessThanOrEqualTo(screenHeight));

        final exception = tester.takeException();
        if (exception != null) {
          expect(
            exception.toString(),
            isNot(contains('overflowed')),
            reason: exception.toString(),
          );
        }
      }

      final identificationTile = find.byKey(
        const ValueKey<String>('create-quiz-type-identification'),
      );
      await tester.ensureVisible(identificationTile);
      await tester.pumpAndSettle();
      await tester.tap(identificationTile);
      await tester.pumpAndSettle();

      final nextAfterSelection = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Next'),
      );
      expect(nextAfterSelection.onPressed, isNotNull);
    },
  );

  testWidgets(
    'Create Quiz flow stays overflow-free on compact portrait and landscape screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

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
      await expectNoOverflow(tester);

      await tester.tap(
        find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Study file title'),
        'Compact Flow Review',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );

  testWidgets(
    'locked difficulty dialog share action opens share sheet with app link',
    (tester) async {
      String? shareMethod;
      Map<String, dynamic>? shareArgs;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(shareChannel, (call) async {
            shareMethod = call.method;
            shareArgs = Map<String, dynamic>.from(call.arguments as Map);
            return '';
          });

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
        'Reliable Notes',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Easy'));
      await tester.pumpAndSettle();

      expect(find.text('AI Integration locked'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Share App'));
      await tester.pumpAndSettle();

      expect(shareMethod, 'share');
      expect(shareArgs, isNotNull);
      expect(shareArgs!['text'], AppShareService.buildShareMessage());
      expect('${shareArgs!['text']}', contains(AppFeatureConfig.playStoreUrl));
      expect(shareArgs!['subject'], 'LockIn on Google Play');
      expect(find.text('AI Integration locked'), findsNothing);
    },
  );

  testWidgets(
    'step 4 enables direct generate when source text is valid',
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
        'Communication Reviewer',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Identification'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      final generateFinder = find.widgetWithText(
        FilledButton,
        'Watch ad to generate',
      );
      expect(generateFinder, findsOneWidget);
      var generateButton = tester.widget<FilledButton>(generateFinder);
      expect(generateButton.onPressed, isNull);

      await tester.enterText(
        find.byType(TextField).last,
        'Communication is the process of sharing information with a receiver.',
      );
      await tester.pumpAndSettle();

      generateButton = tester.widget<FilledButton>(generateFinder);
      expect(generateButton.onPressed, isNotNull);
      expect(find.widgetWithText(FilledButton, 'Review structure'), findsNothing);
    },
  );

  testWidgets('step 4 keeps extracted text box visible when keyboard opens', (
    tester,
  ) async {
    addTearDown(tester.view.resetViewInsets);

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
      'Communication Reviewer',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Identification'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    final extractedTextFinder = find.widgetWithText(
      TextField,
      'Exact extracted text for offline quiz building',
    );
    expect(extractedTextFinder, findsOneWidget);

    await tester.ensureVisible(extractedTextFinder);
    await tester.pumpAndSettle();

    await tester.tap(extractedTextFinder);
    await tester.pumpAndSettle();

    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();

    expect(find.text('Step 4 of 4: Extract and Build'), findsNothing);

    final fieldRect = tester.getRect(extractedTextFinder);
    final logicalScreenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final keyboardTop =
        logicalScreenHeight -
        (tester.view.viewInsets.bottom / tester.view.devicePixelRatio);

    expect(fieldRect.top, greaterThanOrEqualTo(0));
    expect(fieldRect.bottom, lessThanOrEqualTo(keyboardTop));

    await tester.enterText(
      extractedTextFinder,
      'Communication is the process of sharing information.',
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Communication is the process of sharing information.'),
      findsOneWidget,
    );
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

  testWidgets('reopening Create Quiz keeps direct generate flow on step 4', (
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

    Future<void> openToStep4(String title) async {
      await tester.tap(
        find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Study file title'),
        title,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('True/False'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).last,
        'Communication supports learning retention and review.',
      );
      await tester.pumpAndSettle();

      final generateFinder = find.widgetWithText(
        FilledButton,
        'Watch ad to generate',
      );
      expect(generateFinder, findsOneWidget);
      final generateButton = tester.widget<FilledButton>(generateFinder);
      expect(generateButton.onPressed, isNotNull);
      expect(find.widgetWithText(FilledButton, 'Review structure'), findsNothing);
    }

    await openToStep4('Direct Flow Check');

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
      findsOneWidget,
    );

    await tester.tap(
      find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Study file title'),
      'Direct Flow Check Reopen',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('True/False'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    final reopenedGenerateFinder = find.widgetWithText(
      FilledButton,
      'Watch ad to generate',
    );
    expect(reopenedGenerateFinder, findsOneWidget);

    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();

    final reopenedButton = tester.widget<FilledButton>(reopenedGenerateFinder);
    expect(reopenedButton.onPressed, isNull);
    expect(find.widgetWithText(FilledButton, 'Review structure'), findsNothing);
  });
}
