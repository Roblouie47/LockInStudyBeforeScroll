import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/features/quiz/presentation/quiz_unlock_screen.dart';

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
            case 'getQuestions':
              return <Map<String, Object?>>[_matchingQuestionRow()];
            case 'recordQuizSessionDuration':
              return null;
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
    'matching supports drag with auto-scroll and keeps accurate drop targets',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: QuizUnlockScreen(
            packageName: 'manual.practice.matching',
            practiceMode: true,
            shuffleQuestions: false,
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Answer bank'), findsOneWidget);

      final dynamic screenState = tester.state(find.byType(QuizUnlockScreen));
      final initialOffset =
          (screenState.debugMatchingScrollOffset as double?) ?? 0.0;
      final viewHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      final viewportBottomY = viewHeight - 12;

      screenState.debugActivateMatchingDragAt(Offset(220, viewportBottomY));
      for (var index = 0; index < 40; index += 1) {
        await tester.pump(const Duration(milliseconds: 50));
        final currentOffset =
            (screenState.debugMatchingScrollOffset as double?) ?? 0.0;
        if (currentOffset > initialOffset + 100) {
          break;
        }
      }
      final offsetAfterEdgeHold =
          (screenState.debugMatchingScrollOffset as double?) ?? 0.0;
      expect(offsetAfterEdgeHold, greaterThan(initialOffset + 80));
      screenState.debugDeactivateMatchingDrag();

      final bankOptionFinder =
          find.byKey(const ValueKey<String>('matching-bank-option-0'));
      final topTargetFinder =
          find.byKey(const ValueKey<String>('matching-target-0'));
      final bankOptionLabelFinder = find.descendant(
        of: bankOptionFinder,
        matching: find.text('Right 0'),
      );

      await tester.ensureVisible(bankOptionFinder);
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        tester.getCenter(bankOptionLabelFinder),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(screenState.debugMatchingDragActive, isFalse);
      await tester.pump(const Duration(milliseconds: 700));
      expect(screenState.debugMatchingDragActive, isTrue);
      await gesture.moveTo(tester.getCenter(topTargetFinder));
      await tester.pump(const Duration(milliseconds: 70));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(screenState.debugMatchingDragActive, isFalse);

      expect(
        find.descendant(of: topTargetFinder, matching: find.text('Right 0')),
        findsOneWidget,
      );

      expect(find.text('Submit matches'), findsOneWidget);
    },
  );
}

Map<String, Object?> _matchingQuestionRow() {
  return {
    'id': 1,
    'note_id': 1,
    'question_text': 'Match each left item with the correct right item.',
    'option_a': '',
    'option_b': '',
    'option_c': '',
    'option_d': '',
    'correct_option': 0,
    'difficulty': 'medium',
    'source_file': 'matching_source.txt',
    'question_type': 'matching',
    'answer_payload': <String, Object?>{
      'matching_pairs': List<Map<String, String>>.generate(
        18,
        (index) => <String, String>{
          'left': 'Left $index',
          'right': 'Right $index',
        },
      ),
    },
  };
}
