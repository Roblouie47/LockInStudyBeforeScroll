import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/available_quiz_set_service.dart';
import 'package:lockin_study_before_scroll/core/widgets/app_surfaces.dart';
import 'package:lockin_study_before_scroll/features/quiz/presentation/take_quiz_setup_screen.dart';

void main() {
  Future<void> pumpAtSize(
    WidgetTester tester, {
    required Size size,
    required Widget child,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(child);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  AvailableQuizSet buildSet() {
    return AvailableQuizSet(
      file: StudyFileModel(
        id: 1,
        fileName: 'Lesson 1.pdf',
        fileType: 'pdf',
        extractedText: 'Sample extracted text',
        createdAt: DateTime(2026, 1, 1),
      ),
      questionCount: 8,
      quizTypes: {
        QuizType.identification,
        QuizType.multipleChoice,
        QuizType.flashcard,
      },
      questionCountByType: const {
        QuizType.identification: 4,
        QuizType.multipleChoice: 3,
        QuizType.flashcard: 1,
      },
      difficulty: 'exact',
    );
  }

  testWidgets(
    'shared surfaces stay stable on compact portrait and landscape sizes',
    (tester) async {
      final widget = MaterialApp(
        home: Scaffold(
          body: ListView(
            children: const [
              AppPageFrame(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppHeroPanel(
                      title: 'LockIn',
                      subtitle:
                          'Keep study sessions clean, calm, and focused across every device size.',
                      icon: Icons.lock_rounded,
                      metrics: [
                        AppHeroMetric(label: 'Setup', value: '2/3'),
                        AppHeroMetric(label: 'Protection', value: 'On'),
                        AppHeroMetric(label: 'Access', value: 'Ready'),
                      ],
                      badges: [
                        Chip(label: Text('Protected')),
                        Chip(label: Text('Setup 2/3')),
                      ],
                      primaryAction: FilledButton(
                        onPressed: null,
                        child: Text('Start protection'),
                      ),
                      secondaryAction: Text('Stay focused with fewer taps.'),
                    ),
                    SizedBox(height: 16),
                    AppInfoBanner(
                      icon: Icons.info_outline_rounded,
                      title: 'Helpful source',
                      message:
                          'Only the current question source should appear here, even on compact layouts.',
                      action: FilledButton(
                        onPressed: null,
                        child: Text('Open'),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          AppMetricPill(label: 'Correct', value: '12'),
                          AppMetricPill(label: 'Wrong attempts', value: '3'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

      await pumpAtSize(tester, size: const Size(320, 568), child: widget);
      await pumpAtSize(tester, size: const Size(568, 320), child: widget);
    },
  );

  testWidgets(
    'take a quiz setup stays overflow-free on compact portrait and landscape sizes',
    (tester) async {
      final widget = MaterialApp(
        home: TakeQuizSetupScreen(
          quizSetLoader: () async => <AvailableQuizSet>[buildSet()],
          onStartQuiz:
              (
                context,
                quizSet,
                selectedQuestionCountByType,
                orderMode,
                itemCount,
              ) async {},
        ),
      );

      await pumpAtSize(tester, size: const Size(320, 568), child: widget);
      await tester.scrollUntilVisible(find.text('Start Quiz'), 200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await pumpAtSize(tester, size: const Size(568, 320), child: widget);
      await tester.scrollUntilVisible(find.text('Start Quiz'), 200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
