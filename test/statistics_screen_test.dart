import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/features/statistics/presentation/missing_quiz_screen.dart';
import 'package:lockin_study_before_scroll/features/statistics/presentation/review_notes_screen.dart';
import 'package:lockin_study_before_scroll/features/statistics/presentation/statistics_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  Future<void> pumpStatisticsScreen(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: StatisticsScreen()));
    await tester.pumpAndSettle();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'quiz_perf_by_topic_v1': jsonEncode({
        'communication': {'attempts': 4, 'correct': 1},
      }),
      'quiz_missed_review_v1': jsonEncode({
        'communication_q1': {
          'id': 'communication_q1',
          'question': 'Which term refers to: process of sharing information?',
          'options': ['Communication', 'Noise', 'Feedback', 'Context'],
          'correct_answer': 'A. Communication',
          'question_type_id': 'multiple_choice',
          'difficulty': 'medium',
          'attempts': 3,
          'correct_attempts': 1,
          'missed_attempts': 2,
          'topics': ['communication'],
          'last_user_answer': 'B. Noise',
          'source_file': 'communication.txt',
          'last_attempt_at_ms': 1710000000000,
          'last_missed_at_ms': 1710000000000,
        },
      }),
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getTodayStats':
              return null;
            case 'getStudyStatsRange':
            case 'getDifficultyAnalytics':
            case 'getNotes':
              return <Object?>[];
            case 'getStudyFiles':
              return <Object?>[
                {
                  'id': 1,
                  'file_name': 'communication.txt',
                  'file_type': 'txt',
                  'extracted_text':
                      'Communication - process of sharing information\n'
                      'Noise - anything that disrupts the message\n'
                      'Types of Communication\n'
                      '• Verbal\n'
                      '• Nonverbal',
                  'created_at': DateTime(2024, 1, 1).toIso8601String(),
                },
              ];
            case 'getQuestionsBySourceFile':
            case 'getQuestions':
              return <Object?>[
                {
                  'id': 11,
                  'note_id': 1,
                  'question_text':
                      'Which term refers to: process of sharing information?',
                  'option_a': 'Communication',
                  'option_b': 'Noise',
                  'option_c': 'Feedback',
                  'option_d': 'Context',
                  'correct_option': 0,
                  'difficulty': 'medium',
                  'source_file': 'communication.txt',
                  'question_type': 'multiple_choice',
                  'trace_payload': jsonEncode({
                    'source_raw':
                        'Communication - process of sharing information',
                    'parsed_item_id': 'item-0',
                    'source_index': 0,
                    'parser_type': 'term_definition',
                    'confidence_score': 0.96,
                    'group_id': 'group-0',
                    'metadata': {},
                  }),
                },
              ];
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
    'Practice again opens Missing Quiz and guided quiz action is removed',
    (tester) async {
      await pumpStatisticsScreen(tester);

      expect(find.text('communication'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('communication'),
        300,
        scrollable: find.byType(Scrollable).first,
      );

      await tester.longPress(find.text('communication'));
      await tester.pumpAndSettle();

      expect(find.text('Practice again'), findsOneWidget);
      expect(find.text('Review notes'), findsOneWidget);
      expect(find.text('Take a guided quiz'), findsNothing);

      await tester.tap(find.text('Practice again'));
      await tester.pumpAndSettle();

      expect(find.byType(MissingQuizScreen), findsOneWidget);
      expect(find.text('Missing Quiz'), findsOneWidget);
      expect(
        find.text('Which term refers to: process of sharing information?'),
        findsOneWidget,
      );
      expect(find.text('A. Communication'), findsWidgets);
    },
  );

  testWidgets('Review notes opens the source-linked review screen', (
    tester,
  ) async {
    await pumpStatisticsScreen(tester);

    await tester.scrollUntilVisible(
      find.text('communication'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.longPress(find.text('communication'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Review notes'));
    await tester.pumpAndSettle();

    expect(find.byType(StatisticsReviewNotesScreen), findsOneWidget);
    expect(find.text('Review Notes'), findsWidgets);
    expect(find.text('communication.txt'), findsOneWidget);
    expect(
      find.text('Which term refers to: process of sharing information?'),
      findsOneWidget,
    );
    expect(find.text('Used in quiz'), findsWidgets);
    expect(find.textContaining('process of sharing information'), findsWidgets);
  });
}
