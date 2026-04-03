import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/achievement_service.dart';
import 'package:lockin_study_before_scroll/features/statistics/presentation/achievements_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  Future<void> expectNoLayoutOverflow(WidgetTester tester) async {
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
            case 'getStudyStatsRange':
              return [
                {
                  'id': 1,
                  'date_key': '2026-01-01',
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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Achievements page groups badge PNGs by folder and shows progress, names, explanations, and lock state',
    (tester) async {
      final service = AchievementService(
        assetPathLoader: () async => const [
          'total quiz answered/first_100_total_answered_questions.png',
          'Wrong answers/first_5_wrong_answers.png',
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: AchievementsScreen(achievementService: service)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Total Quiz Answered'), findsWidgets);
      expect(find.text('Wrong Answers'), findsWidgets);

      expect(find.text('First 100 Total Answered Questions'), findsOneWidget);
      expect(find.text('First 5 Wrong Answers'), findsOneWidget);

      expect(find.text('12/100'), findsOneWidget);
      expect(find.text('2/5'), findsOneWidget);

      expect(find.text('Answer 100 total quiz questions.'), findsOneWidget);
      expect(find.text('Reach 5 wrong answers.'), findsOneWidget);

      expect(find.text('Locked'), findsWidgets);
      expect(find.byType(Image), findsWidgets);
    },
  );

  testWidgets('opening Achievements marks unlocked badges as seen', (
    tester,
  ) async {
    final service = AchievementService(
      assetPathLoader: () async => const [
        'total quiz answered/first_10_total_answered_questions.png',
      ],
    );

    final snapshot = await service.loadSnapshot();
    expect(await service.getUnreadUnlockedCount(snapshot: snapshot), 1);

    await tester.pumpWidget(
      MaterialApp(home: AchievementsScreen(achievementService: service)),
    );
    await tester.pumpAndSettle();

    expect(await service.getUnreadUnlockedCount(), 0);
  });

  testWidgets(
    'Achievements page has no overflow on narrow portrait including badge details sheet',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = AchievementService(
        assetPathLoader: () async => const [
          'Milestone and mastery/full_quiz_type_mastery_completed.png',
          'Milestone and mastery/all_multiple_response_milestones_completed.png',
          'total quiz answered/first_100_total_answered_questions.png',
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: AchievementsScreen(achievementService: service)),
      );
      await tester.pumpAndSettle();
      await expectNoLayoutOverflow(tester);

      final longBadgeTitle = find.text('Full Quiz Type Mastery Completed');
      expect(longBadgeTitle, findsOneWidget);

      await tester.scrollUntilVisible(
        longBadgeTitle,
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(longBadgeTitle);
      await tester.pumpAndSettle();
      await expectNoLayoutOverflow(tester);

      expect(find.textContaining('Complete all major'), findsWidgets);
      expect(find.textContaining('Progress:'), findsOneWidget);
    },
  );

  testWidgets('Achievements page has no overflow on landscape layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final service = AchievementService(
      assetPathLoader: () async => const [
        'total quiz answered/first_100_total_answered_questions.png',
        'Wrong answers/first_5_wrong_answers.png',
        'Milestone and mastery/all_true_or_false_milestones_completed.png',
        'Milestone and mastery/all_identification_milestones_completed.png',
      ],
    );

    await tester.pumpWidget(
      MaterialApp(home: AchievementsScreen(achievementService: service)),
    );
    await tester.pumpAndSettle();
    await expectNoLayoutOverflow(tester);

    expect(find.text('Achievements'), findsOneWidget);
    expect(find.text('Total Quiz Answered'), findsWidgets);
    expect(find.text('Wrong Answers'), findsWidgets);
  });
}
