import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/available_quiz_set_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('lockin/native');
  const sourceFile = 'lesson_a.pdf';

  List<Map<String, Object?>> buildRawQuestions() {
    final questions = <Map<String, Object?>>[];
    var id = 1;
    for (final type in QuizType.values) {
      for (var i = 0; i < 94; i++) {
        questions.add(<String, Object?>{
          'id': id++,
          'note_id': 1,
          'question_text': '${type.id} question $i',
          'option_a': 'A',
          'option_b': 'B',
          'option_c': 'C',
          'option_d': 'D',
          'correct_option': 0,
          'difficulty': 'medium',
          'source_file': sourceFile,
          'question_type': type.id,
        });
      }
    }
    return questions;
  }

  setUp(() {
    final rawQuestions = buildRawQuestions();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'id': 1,
                  'file_name': sourceFile,
                  'file_type': 'pdf',
                  'extracted_text': 'sample text',
                  'created_at': DateTime(2026, 4, 7).toIso8601String(),
                },
              ];
            case 'getQuestionsBySourceFile':
              return rawQuestions;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('retains full per-type totals without applying a legacy cap', () async {
    final sets = await AvailableQuizSetService().loadSourceFileQuizSets();

    expect(sets, hasLength(1));
    final set = sets.single;

    expect(set.questionCount, 752);
    expect(
      set.questionCount,
      set.questionCountByType.values.fold<int>(0, (sum, value) => sum + value),
    );

    for (final type in QuizType.values) {
      expect(set.countForType(type), 94);
    }
  });
}
