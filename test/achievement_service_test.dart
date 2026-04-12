import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/achievement_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'loads threshold achievements from asset names and unlocks by stats',
    () async {
      SharedPreferences.setMockInitialValues({
        'quiz_perf_by_type_v1': jsonEncode({
          'identification': {'attempts': 5, 'correct': 5},
          'evaluation': {'attempts': 5, 'correct': 5},
          'true_false': {'attempts': 5, 'correct': 5},
          'flashcard': {'attempts': 5, 'correct': 5},
          'multiple_choice': {'attempts': 5, 'correct': 5},
          'fill_in_the_blanks': {'attempts': 5, 'correct': 5},
          'matching': {'attempts': 5, 'correct': 5},
          'multiple_response': {'attempts': 5, 'correct': 5},
        }),
        'achievement_combo_best_v2': 12,
      });

      _mockDatabaseChannel(
        channel: channel,
        studyStats: [
          {
            'id': 1,
            'date_key': '2026-01-01',
            'questions_answered': 140,
            'questions_correct': 110,
            'distraction_seconds_prevented': 600,
            'streak': 3,
            'quiz_seconds_spent': 7200,
            'target_app_seconds_spent': 1200,
          },
        ],
        studyFiles: [_studyFile(1), _studyFile(2)],
        lockedApps: [_lockedApp(1)],
      );

      final service = AchievementService(
        assetPathLoader: () async => const [
          'total quiz answered/first_100_total_answered_questions.png',
          'Correct answers/100_correct_answers.png',
          'combos/10_combo_no_wrong_answer.png',
          'created quiz/first_quiz_created.png',
          'Milestone and mastery/all_quiz_types_first_milestone_completed.png',
        ],
      );

      final snapshot = await service.loadSnapshot();

      expect(snapshot.totalCount, 5);
      expect(snapshot.unlockedCount, 5);
      final byId = {
        for (final badge in snapshot.categories.expand((c) => c.badges))
          badge.id: badge,
      };
      expect(
        byId['total_quiz_answered_first_100_total_answered_questions']
            ?.unlocked,
        isTrue,
      );
      expect(byId['combos_10_combo_no_wrong_answer']?.progressCurrent, 12);
      expect(
        byId['combos_10_combo_no_wrong_answer']?.description,
        'Reach a 10-answer no-wrong combo.',
      );
      expect(
        byId['milestone_and_mastery_all_quiz_types_first_milestone_completed']
            ?.progressText,
        '8/8 types at 5+',
      );
    },
  );

  test(
    'records combo streak and keeps highest streak after a wrong answer',
    () async {
      SharedPreferences.setMockInitialValues({});
      _mockDatabaseChannel(
        channel: channel,
        studyStats: [
          {
            'id': 1,
            'date_key': '2026-01-02',
            'questions_answered': 0,
            'questions_correct': 0,
            'distraction_seconds_prevented': 0,
            'streak': 0,
            'quiz_seconds_spent': 0,
            'target_app_seconds_spent': 0,
          },
        ],
        studyFiles: const [],
        lockedApps: const [],
      );

      final service = AchievementService(
        assetPathLoader: () async => const [
          'combos/10_combo_no_wrong_answer.png',
        ],
      );

      for (var index = 0; index < 10; index += 1) {
        await service.recordAnswerAttempt(correct: true);
      }
      await service.recordAnswerAttempt(correct: false);
      await service.recordAnswerAttempt(correct: true);

      final snapshot = await service.loadSnapshot();
      final comboBadge = snapshot.categories.first.badges.first;
      expect(comboBadge.unlocked, isTrue);
      expect(comboBadge.progressCurrent, 10);
      expect(comboBadge.progressTarget, 10);
    },
  );

  test('creator achievements unlock from tracked creator events', () async {
    SharedPreferences.setMockInitialValues({});
    _mockDatabaseChannel(
      channel: channel,
      studyStats: [
        {
          'id': 1,
          'date_key': '2026-01-03',
          'questions_answered': 0,
          'questions_correct': 0,
          'distraction_seconds_prevented': 0,
          'streak': 0,
          'quiz_seconds_spent': 0,
          'target_app_seconds_spent': 0,
        },
      ],
      studyFiles: [_studyFile(1), _studyFile(2), _studyFile(3)],
      lockedApps: const [],
    );

    final service = AchievementService(
      assetPathLoader: () async => const [
        'created quiz/create_3_total_quizzes.png',
        'created quiz/first_edited_quiz_saved.png',
        'created quiz/first_regenerated_)quiz.png',
        'created quiz/first_time_finishing_the_guide_step.png',
        'created quiz/first_full_quiz_set_with_multiple_quiz_types.png',
        'created quiz/full_creator_badge_for_heavy_quiz_builder.png',
      ],
    );

    await service.recordQuizSetEditedSaved();
    await service.recordQuizSetRegenerated();
    await service.recordQuizSetCreated(selectedQuizTypeCount: 2);
    await service.markGuidedSetupCompleted();

    final snapshot = await service.loadSnapshot();

    expect(snapshot.totalCount, 6);
    expect(snapshot.unlockedCount, 6);
    final heavyBadge = snapshot.categories
        .expand((category) => category.badges)
        .firstWhere(
          (badge) =>
              badge.id ==
              'created_quiz_full_creator_badge_for_heavy_quiz_builder',
        );
    expect(heavyBadge.progressText, '5/5 creator requirements');
    expect(
      heavyBadge.description,
      'Complete all creator milestones for quiz building mastery.',
    );
  });

  test(
    'maps every existing achievement PNG asset into a badge snapshot',
    () async {
      SharedPreferences.setMockInitialValues({
        'quiz_perf_by_type_v1': jsonEncode({}),
      });
      _mockDatabaseChannel(
        channel: channel,
        studyStats: const <Map<String, Object?>>[],
        studyFiles: const <Map<String, Object?>>[],
        lockedApps: const <Map<String, Object?>>[],
      );

      const folders = <String>[
        'total quiz answered',
        'Locked apps',
        'combos',
        'time on quiz',
        'created quiz',
        'Wrong answers',
        'Milestone and mastery',
        'Correct answers',
        'Multiple response',
        'matching',
        'Flashcard',
        'Evaluation',
        'Multiple choice',
        'Fill in the blanks',
        'true or false',
        'Identification',
      ];

      final assetPaths = <String>[];
      for (final folder in folders) {
        final dir = Directory(folder);
        expect(dir.existsSync(), isTrue, reason: 'Missing folder: $folder');
        final files =
            dir
                .listSync()
                .whereType<File>()
                .where((file) => file.path.toLowerCase().endsWith('.png'))
                .toList(growable: false)
              ..sort((left, right) => left.path.compareTo(right.path));
        for (final file in files) {
          final normalized = file.path.replaceAll('\\', '/');
          final fileName = normalized.split('/').last;
          assetPaths.add('$folder/$fileName');
        }
      }

      expect(assetPaths, isNotEmpty);

      final service = AchievementService(
        assetPathLoader: () async => assetPaths,
      );
      final snapshot = await service.loadSnapshot();
      final badges = snapshot.categories
          .expand((category) => category.badges)
          .toList(growable: false);

      expect(badges.length, assetPaths.length);
      expect(
        badges.every((badge) => badge.description.trim().isNotEmpty),
        isTrue,
      );
    },
  );

  test(
    'default loader reads AssetManifest.bin when json manifest is unavailable',
    () async {
      SharedPreferences.setMockInitialValues({});
      _mockDatabaseChannel(
        channel: channel,
        studyStats: [
          {
            'id': 1,
            'date_key': '2026-01-03',
            'questions_answered': 12,
            'questions_correct': 12,
            'distraction_seconds_prevented': 0,
            'streak': 0,
            'quiz_seconds_spent': 0,
            'target_app_seconds_spent': 0,
          },
        ],
        studyFiles: const <Map<String, Object?>>[],
        lockedApps: const <Map<String, Object?>>[],
      );

      _mockAssetManifestBin(const [
        'total quiz answered/first_10_total_answered_questions.png',
        'random/ignored.png',
      ]);

      final service = AchievementService();
      final snapshot = await service.loadSnapshot();

      expect(snapshot.totalCount, 1);
      expect(snapshot.unlockedCount, 1);
      expect(
        snapshot.categories.first.badges.first.id,
        'total_quiz_answered_first_10_total_answered_questions',
      );
    },
  );

  test('keeps unlocked badges unlocked across reloads', () async {
    SharedPreferences.setMockInitialValues({});

    _mockDatabaseChannel(
      channel: channel,
      studyStats: [
        {
          'id': 1,
          'date_key': '2026-01-04',
          'questions_answered': 12,
          'questions_correct': 12,
          'distraction_seconds_prevented': 0,
          'streak': 0,
          'quiz_seconds_spent': 0,
          'target_app_seconds_spent': 0,
        },
      ],
      studyFiles: const <Map<String, Object?>>[],
      lockedApps: const <Map<String, Object?>>[],
    );

    final service = AchievementService(
      assetPathLoader: () async => const [
        'total quiz answered/first_10_total_answered_questions.png',
      ],
    );

    final firstSnapshot = await service.loadSnapshot();
    final firstBadge = firstSnapshot.categories.first.badges.first;
    expect(firstBadge.unlocked, isTrue);

    _mockDatabaseChannel(
      channel: channel,
      studyStats: [
        {
          'id': 1,
          'date_key': '2026-01-05',
          'questions_answered': 0,
          'questions_correct': 0,
          'distraction_seconds_prevented': 0,
          'streak': 0,
          'quiz_seconds_spent': 0,
          'target_app_seconds_spent': 0,
        },
      ],
      studyFiles: const <Map<String, Object?>>[],
      lockedApps: const <Map<String, Object?>>[],
    );

    final secondSnapshot = await service.loadSnapshot();
    final secondBadge = secondSnapshot.categories.first.badges.first;
    expect(secondBadge.unlocked, isTrue);
    expect(secondBadge.progressCurrent, secondBadge.progressTarget);
    expect(secondBadge.progressText, 'Unlocked');
  });

  test('checkForNewUnlocks reports newly unlocked badges once only', () async {
    SharedPreferences.setMockInitialValues({});

    _mockDatabaseChannel(
      channel: channel,
      studyStats: [
        {
          'id': 1,
          'date_key': '2026-01-06',
          'questions_answered': 12,
          'questions_correct': 10,
          'distraction_seconds_prevented': 0,
          'streak': 0,
          'quiz_seconds_spent': 0,
          'target_app_seconds_spent': 0,
        },
      ],
      studyFiles: const <Map<String, Object?>>[],
      lockedApps: const <Map<String, Object?>>[],
    );

    final service = AchievementService(
      assetPathLoader: () async => const [
        'total quiz answered/first_10_total_answered_questions.png',
      ],
    );

    final firstNewUnlocks = await service.checkForNewUnlocks();
    expect(firstNewUnlocks, hasLength(1));
    expect(
      firstNewUnlocks.first.id,
      'total_quiz_answered_first_10_total_answered_questions',
    );

    final secondNewUnlocks = await service.checkForNewUnlocks();
    expect(secondNewUnlocks, isEmpty);
  });

  test(
    'unread unlocked count is persistent and resets after marking seen',
    () async {
      SharedPreferences.setMockInitialValues({});

      _mockDatabaseChannel(
        channel: channel,
        studyStats: [
          {
            'id': 1,
            'date_key': '2026-01-06',
            'questions_answered': 12,
            'questions_correct': 10,
            'distraction_seconds_prevented': 0,
            'streak': 0,
            'quiz_seconds_spent': 0,
            'target_app_seconds_spent': 0,
          },
        ],
        studyFiles: const <Map<String, Object?>>[],
        lockedApps: const <Map<String, Object?>>[],
      );

      final service = AchievementService(
        assetPathLoader: () async => const [
          'total quiz answered/first_10_total_answered_questions.png',
        ],
      );

      final snapshot = await service.loadSnapshot();
      expect(await service.getUnreadUnlockedCount(snapshot: snapshot), 1);

      await service.markAllUnlockedAsSeen(snapshot: snapshot);
      expect(await service.getUnreadUnlockedCount(snapshot: snapshot), 0);

      final reloadedService = AchievementService(
        assetPathLoader: () async => const [
          'total quiz answered/first_10_total_answered_questions.png',
        ],
      );
      expect(await reloadedService.getUnreadUnlockedCount(), 0);
    },
  );

  test(
    'unread unlocked count appears again when a new badge unlocks later',
    () async {
      SharedPreferences.setMockInitialValues({});

      _mockDatabaseChannel(
        channel: channel,
        studyStats: [
          {
            'id': 1,
            'date_key': '2026-01-06',
            'questions_answered': 12,
            'questions_correct': 10,
            'distraction_seconds_prevented': 0,
            'streak': 0,
            'quiz_seconds_spent': 0,
            'target_app_seconds_spent': 0,
          },
        ],
        studyFiles: const <Map<String, Object?>>[],
        lockedApps: const <Map<String, Object?>>[],
      );

      final service = AchievementService(
        assetPathLoader: () async => const [
          'total quiz answered/first_10_total_answered_questions.png',
          'Correct answers/100_correct_answers.png',
        ],
      );

      final firstSnapshot = await service.loadSnapshot();
      await service.markAllUnlockedAsSeen(snapshot: firstSnapshot);
      expect(await service.getUnreadUnlockedCount(snapshot: firstSnapshot), 0);

      _mockDatabaseChannel(
        channel: channel,
        studyStats: [
          {
            'id': 2,
            'date_key': '2026-01-07',
            'questions_answered': 140,
            'questions_correct': 110,
            'distraction_seconds_prevented': 0,
            'streak': 0,
            'quiz_seconds_spent': 0,
            'target_app_seconds_spent': 0,
          },
        ],
        studyFiles: const <Map<String, Object?>>[],
        lockedApps: const <Map<String, Object?>>[],
      );

      final secondSnapshot = await service.loadSnapshot();
      expect(await service.getUnreadUnlockedCount(snapshot: secondSnapshot), 1);
    },
  );

  test('created-quiz milestones use cumulative creation events', () async {
    SharedPreferences.setMockInitialValues({});

    _mockDatabaseChannel(
      channel: channel,
      studyStats: const <Map<String, Object?>>[],
      studyFiles: const <Map<String, Object?>>[],
      lockedApps: const <Map<String, Object?>>[],
    );

    final service = AchievementService(
      assetPathLoader: () async => const [
        'created quiz/create_3_total_quizzes.png',
        'created quiz/first_full_quiz_set_with_multiple_quiz_types.png',
      ],
    );

    await service.recordQuizSetCreated(selectedQuizTypeCount: 1);
    await service.recordQuizSetCreated(selectedQuizTypeCount: 1);
    await service.recordQuizSetCreated(selectedQuizTypeCount: 2);

    final snapshot = await service.loadSnapshot();
    final byId = {
      for (final badge in snapshot.categories.expand((c) => c.badges))
        badge.id: badge,
    };

    final create3 = byId['created_quiz_create_3_total_quizzes'];
    expect(create3, isNotNull);
    expect(create3!.unlocked, isTrue);
    expect(create3.progressCurrent, 3);
    expect(create3.progressTarget, 3);

    final multiType =
        byId['created_quiz_first_full_quiz_set_with_multiple_quiz_types'];
    expect(multiType, isNotNull);
    expect(multiType!.unlocked, isTrue);
  });

  test('locked-app milestones track unique ever-locked packages', () async {
    SharedPreferences.setMockInitialValues({});

    _mockDatabaseChannel(
      channel: channel,
      studyStats: const <Map<String, Object?>>[],
      studyFiles: const <Map<String, Object?>>[],
      lockedApps: const <Map<String, Object?>>[],
    );

    final service = AchievementService(
      assetPathLoader: () async => const [
        'Locked apps/first_locked_app.png',
        'Locked apps/5_locked_app.png',
      ],
    );

    await service.recordLockedAppAdded('com.example.alpha');
    await service.recordLockedAppAdded('com.example.alpha');
    await service.recordLockedAppAdded('com.example.beta');
    await service.recordLockedAppAdded('com.example.gamma');
    await service.recordLockedAppAdded('com.example.delta');
    await service.recordLockedAppAdded('com.example.epsilon');

    final snapshot = await service.loadSnapshot();
    final byId = {
      for (final badge in snapshot.categories.expand((c) => c.badges))
        badge.id: badge,
    };

    final first = byId['locked_apps_first_locked_app'];
    expect(first, isNotNull);
    expect(first!.unlocked, isTrue);

    final five = byId['locked_apps_5_locked_app'];
    expect(five, isNotNull);
    expect(five!.unlocked, isTrue);
    expect(five.progressCurrent, 5);
    expect(five.progressTarget, 5);
  });

  test(
    'locked-app metrics ignore duplicate rows for the same package',
    () async {
      SharedPreferences.setMockInitialValues({});

      _mockDatabaseChannel(
        channel: channel,
        studyStats: const <Map<String, Object?>>[],
        studyFiles: const <Map<String, Object?>>[],
        lockedApps: const <Map<String, Object?>>[
          {
            'id': 1,
            'package_name': 'com.example.alpha',
            'app_name': 'Alpha',
            'is_locked': 1,
            'temporary_unlock_until': null,
          },
          {
            'id': 2,
            'package_name': 'com.example.alpha',
            'app_name': 'Alpha',
            'is_locked': 1,
            'temporary_unlock_until': null,
          },
          {
            'id': 3,
            'package_name': 'com.example.beta',
            'app_name': 'Beta',
            'is_locked': 1,
            'temporary_unlock_until': null,
          },
        ],
      );

      final service = AchievementService(
        assetPathLoader: () async => const [
          'Locked apps/first_locked_app.png',
          'Locked apps/5_locked_app.png',
        ],
      );

      final snapshot = await service.loadSnapshot();
      final byId = {
        for (final badge in snapshot.categories.expand((c) => c.badges))
          badge.id: badge,
      };

      final first = byId['locked_apps_first_locked_app'];
      expect(first, isNotNull);
      expect(first!.unlocked, isTrue);

      final five = byId['locked_apps_5_locked_app'];
      expect(five, isNotNull);
      expect(five!.progressCurrent, 2);
      expect(five.progressTarget, 5);
      expect(five.unlocked, isFalse);
    },
  );
}

void _mockDatabaseChannel({
  required MethodChannel channel,
  required List<Map<String, Object?>> studyStats,
  required List<Map<String, Object?>> studyFiles,
  required List<Map<String, Object?>> lockedApps,
}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getStudyStatsRange':
            return studyStats;
          case 'getStudyFiles':
            return studyFiles;
          case 'getLockedApps':
            return lockedApps;
          default:
            return null;
        }
      });
}

Map<String, Object?> _studyFile(int id) {
  return {
    'id': id,
    'file_name': 'set_$id',
    'file_type': 'manual',
    'extracted_text': 'sample text',
    'created_at': DateTime(2026, 1, id).toIso8601String(),
  };
}

Map<String, Object?> _lockedApp(int id) {
  return {
    'id': id,
    'package_name': 'pkg.$id',
    'app_name': 'App $id',
    'is_locked': 1,
    'temporary_unlock_until': null,
  };
}

void _mockAssetManifestBin(List<String> assetPaths) {
  final manifest = <String, Object?>{
    for (final path in assetPaths) path: const <Object?>[],
  };
  final encodedManifest = const StandardMessageCodec().encodeMessage(manifest)!;

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', (ByteData? message) async {
        final key = const StringCodec().decodeMessage(message);
        if (key == 'AssetManifest.bin') {
          return encodedManifest;
        }
        return null;
      });
}
