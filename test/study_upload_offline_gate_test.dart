import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/config/app_feature_config.dart';
import 'package:lockin_study_before_scroll/core/services/app_share_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generator_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generation_mode_service.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/smart_quiz_preview_screen.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');
  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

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
    'review structure is enabled immediately on step 4 when valid source text already exists',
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

      final extractedTextEditor = tester.widget<EditableText>(
        find.byType(EditableText).last,
      );
      extractedTextEditor.controller.text =
          'Communication is the process of sharing information with a receiver.';
      await tester.pumpAndSettle();

      final reviewPreviewButtons = tester
          .widgetList<FilledButton>(
            find.widgetWithText(FilledButton, 'Review structure'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(reviewPreviewButtons, isNotEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Review structure'));
      await tester.pumpAndSettle();

      expect(find.text('Use these quiz items'), findsOneWidget);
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

  testWidgets(
    'review structure shows real preview content when opened with keyboard insets active',
    (tester) async {
      addTearDown(() {
        tester.view.resetViewInsets();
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
        'Communication Reviewer',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      final identificationTile = find.byKey(
        const ValueKey<String>('create-quiz-type-identification'),
      );
      await tester.ensureVisible(identificationTile);
      await tester.pumpAndSettle();
      await tester.tap(identificationTile);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      final extractedTextFinder = find.byType(TextField).last;
      expect(extractedTextFinder, findsOneWidget);

      await tester.ensureVisible(extractedTextFinder);
      await tester.pumpAndSettle();
      await tester.tap(extractedTextFinder, warnIfMissed: false);
      await tester.pumpAndSettle();

      final extractedEditor = tester.widget<EditableText>(
        find.byType(EditableText).last,
      );
      extractedEditor.controller.text = '''
Sender - source of the message
Receiver - person who gets the message
Feedback - response to the message
    ''';
      await tester.pumpAndSettle();

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      final reviewButtons = tester
          .widgetList<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Review structure'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(reviewButtons, isNotEmpty);
      reviewButtons.first.onPressed!.call();

      // Keep the keyboard inset active briefly; preview should not open yet.
      await tester.pump(const Duration(milliseconds: 240));
      expect(find.byType(SmartQuizPreviewScreen), findsNothing);

      // Simulate keyboard dismissal and let route transition complete.
      tester.view.viewInsets = const FakeViewPadding(bottom: 0);
      await tester.pumpAndSettle();

      final previewScreen = find.byType(SmartQuizPreviewScreen);
      expect(previewScreen, findsOneWidget);

      expect(
        find.descendant(
          of: previewScreen,
          matching: find.text('Review structure'),
        ),
        findsOneWidget,
      );
      final summaryHeader = find.descendant(
        of: previewScreen,
        matching: find.byKey(
          const ValueKey<String>('smart-preview-summary-header'),
        ),
      );
      expect(summaryHeader, findsOneWidget);
      expect(tester.getTopLeft(summaryHeader).dy, greaterThanOrEqualTo(0));
      expect(
        find.descendant(
          of: previewScreen,
          matching: find.text('Structured Records'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: previewScreen, matching: find.text('Quiz items')),
        findsOneWidget,
      );
      final firstParsedItem = find.descendant(
        of: previewScreen,
        matching: find.byKey(const ValueKey<String>('parsed-item-parsed-0')),
      );
      expect(firstParsedItem, findsOneWidget);
      await tester.ensureVisible(firstParsedItem);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(firstParsedItem).dy, greaterThanOrEqualTo(0));
      expect(
        find.descendant(
          of: previewScreen,
          matching: find.text('Use these quiz items'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'review structure does not open while keyboard inset stays active',
    (tester) async {
      addTearDown(() {
        tester.view.resetViewInsets();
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
        'Persistent Insets Reviewer',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      final identificationTile = find.byKey(
        const ValueKey<String>('create-quiz-type-identification'),
      );
      await tester.ensureVisible(identificationTile);
      await tester.pumpAndSettle();
      await tester.tap(identificationTile);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      final extractedTextFinder = find.byType(TextField).last;
      expect(extractedTextFinder, findsOneWidget);
      await tester.enterText(
        extractedTextFinder,
        'Sender - source of the message\nReceiver - person who gets the message',
      );
      await tester.pumpAndSettle();

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      final reviewButtons = tester
          .widgetList<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Review structure'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(reviewButtons, isNotEmpty);
      reviewButtons.first.onPressed!.call();

      await tester.pump(const Duration(seconds: 2));

      expect(find.byType(SmartQuizPreviewScreen), findsNothing);

      // Release insets so any pending readiness wait can complete cleanly.
      tester.view.viewInsets = const FakeViewPadding(bottom: 0);
      await tester.pumpAndSettle();

      final previewScreen = find.byType(SmartQuizPreviewScreen);
      if (previewScreen.evaluate().isNotEmpty) {
        await tester.tap(find.widgetWithText(OutlinedButton, 'Back'));
        await tester.pumpAndSettle();
      }
    },
  );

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

      await tester.tap(find.widgetWithText(FilledButton, 'Review structure'));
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

  testWidgets('reopening Create Quiz requires a fresh review structure step', (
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

    Future<void> openAndReviewOnce() async {
      await tester.tap(
        find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Study file title'),
        'Preview Reset Check',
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

      await tester.tap(find.widgetWithText(FilledButton, 'Review structure'));
      await tester.pumpAndSettle();

      expect(find.text('Use these quiz items'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Use these quiz items'),
      );
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(FilledButton, 'Watch ad to generate'),
        findsOneWidget,
      );
    }

    await openAndReviewOnce();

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

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('True/False'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(FilledButton, 'Watch ad to generate'),
      findsNothing,
    );
    expect(find.widgetWithText(FilledButton, 'Review structure'), findsWidgets);
  });

  testWidgets(
    'review structure rebuilds when a stale thin preview exists from an earlier attempt',
    (tester) async {
      final previewService = _StaleThenFreshPreviewGeneratorService();

      await tester.pumpWidget(
        MaterialApp(
          home: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async => true,
            previewGeneratorService: previewService,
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
        'Fresh Preview Recovery',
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

      await tester.enterText(
        find.byType(TextField).last,
        'Sender - source of the message\nReceiver - person who gets the message',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Review structure'));
      await tester.pumpAndSettle();

      expect(find.byType(SmartQuizPreviewScreen), findsOneWidget);
      expect(find.text('Use these quiz items'), findsOneWidget);
      final firstSyncBuildCalls = previewService.syncBuildCalls;

      await tester.tap(find.widgetWithText(OutlinedButton, 'Back'));
      await tester.pumpAndSettle();

      final reviewButtons = tester
          .widgetList<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Review structure'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(reviewButtons, isNotEmpty);
      reviewButtons.first.onPressed!.call();
      await tester.pumpAndSettle();

      expect(find.byType(SmartQuizPreviewScreen), findsOneWidget);
      expect(find.text('Parsed Content'), findsOneWidget);
      expect(find.text('Structured Records'), findsOneWidget);
      expect(find.text('Sender'), findsWidgets);
      expect(
        find.byKey(
          const ValueKey<String>('structured-record-record-sender'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(previewService.syncBuildCalls, greaterThan(firstSyncBuildCalls));
    },
  );
}

class _StaleThenFreshPreviewGeneratorService extends QuizGeneratorService {
  int syncBuildCalls = 0;
  int asyncBuildCalls = 0;

  @override
  SmartQuizPreview buildPreviewSync({
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    bool preserveSourceWording = false,
  }) {
    syncBuildCalls += 1;
    if (syncBuildCalls <= 3) {
      return SmartQuizPreview(
        fingerprint: 'thin-preview-$syncBuildCalls',
        rawText: noteText,
        normalizedText: noteText,
        items: const <ParsedContentItem>[],
        groups: const <TopicGroup>[],
        records: const <StructuredQuizRecord>[],
        estimatedQuestionCount: 0,
        averageConfidence: 0,
        metadata: {
          'difficulty': difficulty,
          'quiz_type_ids': (quizTypes ?? const <QuizType>{})
              .map((type) => type.id)
              .toList(growable: false),
        },
      );
    }
    return _richPreview(noteText, difficulty, quizTypes ?? const <QuizType>{});
  }

  @override
  Future<SmartQuizPreview> buildPreview({
    required String noteText,
    int targetCount = 12,
    Set<QuizType>? quizTypes,
    String difficulty = 'medium',
    bool preserveSourceWording = false,
    bool forceRefresh = false,
  }) async {
    asyncBuildCalls += 1;
    if (asyncBuildCalls <= 2) {
      return SmartQuizPreview(
        fingerprint: 'thin-async-preview-$asyncBuildCalls',
        rawText: noteText,
        normalizedText: noteText,
        items: const <ParsedContentItem>[],
        groups: const <TopicGroup>[],
        records: const <StructuredQuizRecord>[],
        estimatedQuestionCount: 0,
        averageConfidence: 0,
        metadata: {
          'difficulty': difficulty,
          'quiz_type_ids': (quizTypes ?? const <QuizType>{})
              .map((type) => type.id)
              .toList(growable: false),
        },
      );
    }
    return _richPreview(noteText, difficulty, quizTypes ?? const <QuizType>{});
  }

  SmartQuizPreview _richPreview(
    String noteText,
    String difficulty,
    Set<QuizType> quizTypes,
  ) {
    return SmartQuizPreview(
      fingerprint: 'rich-preview',
      rawText: noteText,
      normalizedText: noteText,
      items: const <ParsedContentItem>[
        ParsedContentItem(
          id: 'parsed-sender',
          type: ParsedContentType.termDefinition,
          title: 'Sender',
          content: 'source of the message',
          raw: 'Sender - source of the message',
          sourceIndex: 0,
          confidence: 0.94,
        ),
      ],
      groups: const <TopicGroup>[],
      records: const <StructuredQuizRecord>[
        StructuredQuizRecord(
          id: 'record-sender',
          sourceRaw: 'Sender - source of the message',
          sourceIndex: 0,
          type: StructuredRecordType.termDefinition,
          title: 'Sender',
          content: 'source of the message',
          confidence: 0.94,
          fields: {'term': 'Sender', 'definition': 'source of the message'},
          metadata: {
            'generation_safety_score': 0.91,
            'record_builder_parser_id': 'term_definition_record_parser',
          },
        ),
      ],
      estimatedQuestionCount: 1,
      averageConfidence: 0.94,
      metadata: {
        'difficulty': difficulty,
        'quiz_type_ids': quizTypes
            .map((type) => type.id)
            .toList(growable: false),
        'record_parser_counts': {'term_definition_record_parser': 1},
      },
      diagnostics: const SmartQuizDiagnostics(
        metadata: {
          'record_parser_counts': {'term_definition_record_parser': 1},
        },
      ),
    );
  }
}
