import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/achievement_service.dart';
import 'package:lockin_study_before_scroll/core/services/achievement_unlock_feedback_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  setUp(() {
    AchievementUnlockFeedbackService.resetForTesting();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyStatsRange':
              return [
                {
                  'id': 1,
                  'date_key': '2026-01-07',
                  'questions_answered': 12,
                  'questions_correct': 10,
                  'distraction_seconds_prevented': 0,
                  'streak': 0,
                  'quiz_seconds_spent': 0,
                  'target_app_seconds_spent': 0,
                },
              ];
            case 'getStudyFiles':
              return const <Map<String, Object?>>[];
            case 'getLockedApps':
              return const <Map<String, Object?>>[];
            default:
              return null;
          }
        });
  });

  tearDown(() async {
    AchievementUnlockFeedbackService.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('shows one-time achievement unlock reward popup', (tester) async {
    late BuildContext rootContext;
    final service = AchievementService(
      assetPathLoader: () async => const [
        'total quiz answered/first_10_total_answered_questions.png',
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            rootContext = context;
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );

    final firstUnlocks = await AchievementUnlockFeedbackService.checkAndNotify(
      rootContext,
      achievementService: service,
      trigger: 'quiz_answer',
    );
    await tester.pump();

    expect(firstUnlocks, hasLength(1));
    expect(find.text('Achievement unlocked'), findsOneWidget);
    expect(find.text('First 10 Total Answered Questions'), findsOneWidget);
    expect(find.text('Answer 10 total quiz questions.'), findsOneWidget);

    final overlayFinder = find.byKey(
      AchievementUnlockFeedbackService.debugOverlayKey,
    );
    expect(overlayFinder, findsOneWidget);
    expect(find.byType(MaterialBanner), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    final bannerTop = tester.getTopLeft(overlayFinder).dy;
    final logicalScreenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(
      bannerTop,
      lessThan(logicalScreenHeight * 0.5),
      reason: 'Achievement unlock notification should be presented near top.',
    );

    final secondUnlocks = await AchievementUnlockFeedbackService.checkAndNotify(
      rootContext,
      achievementService: service,
      trigger: 'quiz_answer',
    );

    expect(secondUnlocks, isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'queues one popup per newly unlocked badge with real badge names',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyStatsRange':
                return [
                  {
                    'id': 1,
                    'date_key': '2026-01-08',
                    'questions_answered': 140,
                    'questions_correct': 110,
                    'distraction_seconds_prevented': 0,
                    'streak': 0,
                    'quiz_seconds_spent': 0,
                    'target_app_seconds_spent': 0,
                  },
                ];
              case 'getStudyFiles':
                return const <Map<String, Object?>>[];
              case 'getLockedApps':
                return const <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      late BuildContext rootContext;
      final service = AchievementService(
        assetPathLoader: () async => const [
          'total quiz answered/first_100_total_answered_questions.png',
          'Correct answers/100_correct_answers.png',
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              rootContext = context;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      );

      final unlocks = await AchievementUnlockFeedbackService.checkAndNotify(
        rootContext,
        achievementService: service,
        trigger: 'quiz_answer',
      );

      await tester.pump();
      expect(unlocks, hasLength(2));
      expect(find.text('Achievement unlocked'), findsOneWidget);
      expect(find.text('First 100 Total Answered Questions'), findsOneWidget);
      expect(find.text('Answer 100 total quiz questions.'), findsOneWidget);
      expect(find.textContaining('achievements unlocked'), findsNothing);
      expect(
        find.byKey(AchievementUnlockFeedbackService.debugOverlayKey),
        findsOneWidget,
      );
      expect(find.byType(MaterialBanner), findsNothing);

      var secondPopupVisible = false;
      for (var index = 0; index < 10; index += 1) {
        await tester.pump(const Duration(milliseconds: 500));
        if (find.text('100 Correct Answers').evaluate().isNotEmpty) {
          secondPopupVisible = true;
          break;
        }
      }
      expect(secondPopupVisible, isTrue);
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('unlock popup has no overflow on narrow screens', (tester) async {
    tester.view.physicalSize = const Size(280, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    late BuildContext rootContext;
    final service = AchievementService(
      assetPathLoader: () async => const [
        'total quiz answered/this_is_a_very_long_badge_title_for_responsive_layout_10.png',
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            rootContext = context;
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );

    await AchievementUnlockFeedbackService.checkAndNotify(
      rootContext,
      achievementService: service,
      trigger: 'quiz_answer',
    );
    await tester.pumpAndSettle();

    final exception = tester.takeException();
    if (exception != null) {
      expect(
        exception.toString(),
        isNot(contains('overflowed')),
        reason: exception.toString(),
      );
    }

    expect(
      find.byKey(AchievementUnlockFeedbackService.debugOverlayKey),
      findsOneWidget,
    );
    expect(
      find.textContaining('This Is A Very Long Badge Title'),
      findsOneWidget,
    );
  });
}
