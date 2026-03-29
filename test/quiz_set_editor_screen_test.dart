import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/note_to_quiz_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/quiz_set_editor_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  StudyFileModel buildFile({String fileName = 'communication.txt'}) {
    return StudyFileModel(
      id: 1,
      fileName: fileName,
      fileType: 'txt',
      extractedText: '''
Communication is the process of sharing information between a sender and a receiver.
A sender creates a message, selects a channel, and delivers content with a clear purpose.
A receiver interprets the message, gives feedback, and confirms whether meaning was understood.
Noise is any barrier that disrupts understanding, including distraction, confusion, weak wording, delay, or poor timing.
Feedback is the response sent back to the sender after the message is received and interpreted.
Channel is the path used to carry the message, such as speech, writing, video, or digital media.
Context explains the situation, background, and environment surrounding a communication event.
Clarity improves understanding because accurate words, structure, and examples reduce misunderstanding.
Tone influences interpretation because people react differently to supportive, formal, urgent, or careless language.
Effective communication includes planning, organization, listening, response, accuracy, respect, and confirmation of meaning.
''',
      createdAt: DateTime(2026, 3, 28),
    );
  }

  Map<String, Object?> buildQuestionRow({
    int id = 11,
    String question =
        'Which term refers to the process of sharing information?',
    List<String> options = const [
      'Communication',
      'Noise',
      'Feedback',
      'Channel',
    ],
    int correctIndex = 0,
    String difficulty = 'medium',
    String sourceFile = 'communication.txt',
    String questionType = 'multiple_choice',
  }) {
    return <String, Object?>{
      'id': id,
      'note_id': 1,
      'question_text': question,
      'option_a': options[0],
      'option_b': options[1],
      'option_c': options[2],
      'option_d': options[3],
      'correct_option': correctIndex,
      'difficulty': difficulty,
      'source_file': sourceFile,
      'question_type': questionType,
      'answer_payload': null,
      'trace_payload': jsonEncode({
        'source_raw': 'Communication is the process of sharing information.',
        'source_index': 0,
        'parser_type': 'term_definition',
        'confidence_score': 0.95,
        'metadata': {},
      }),
    };
  }

  Future<void> pumpEditor(
    WidgetTester tester, {
    required StudyFileModel file,
    Future<QuizAdGateResult> Function(
      BuildContext context,
      QuizAdAction action,
    )?
    adGateOverride,
    Future<void> Function(QuizGenerationConfig config)? onRegenerateQuizSet,
  }) async {
    await tester.binding.setSurfaceSize(const Size(430, 5000));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: QuizSetEditorScreen(
          initialFile: file,
          adGateOverride: adGateOverride,
          onRegenerateQuizSet: onRegenerateQuizSet,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Save Set persists a valid single-question quiz set and shows success feedback',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      Map<String, Object?>? updatedStudyFilePayload;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return questionRows;
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                updatedStudyFilePayload = Map<String, Object?>.from(
                  ((call.arguments as Map)['studyFile'] as Map)
                      .cast<String, Object?>(),
                );
                return true;
              default:
                return null;
            }
          });

      await pumpEditor(tester, file: file);

      await tester.scrollUntilVisible(
        find.text('Save Set').last,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Save Set').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(updatedStudyFilePayload, isNotNull);
      expect(updatedStudyFilePayload!['file_name'], file.fileName);
      expect(
        find.text(
          'Quiz set settings saved. Regenerate to apply new quiz types or counts.',
        ),
        findsOneWidget,
      );

      final storedPrefs = await SharedPreferences.getInstance();
      final raw = storedPrefs.getString('source_file_quiz_set_config_v1_1');
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as Map<String, dynamic>;
      expect(decoded['difficulty'], 'medium');
      expect(decoded['quiz_types'], contains('multiple_choice'));
      final counts = Map<String, dynamic>.from(
        decoded['question_count_by_type'] as Map,
      );
      expect(counts['multiple_choice'], 1);
    },
  );

  testWidgets(
    'Save Changes and Regenerate saves the updated set and regenerates the same source file',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final currentQuestions = <Map<String, Object?>>[
        buildQuestionRow(
          sourceFile: file.fileName,
          questionType: 'true_false',
          question: 'Noise is any barrier that disrupts understanding.',
          options: const ['True', 'False', '', ''],
          correctIndex: 0,
        ),
      ];
      Map<String, Object?>? updatedStudyFilePayload;
      QuizGenerationConfig? regeneratedConfig;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                updatedStudyFilePayload = Map<String, Object?>.from(
                  ((call.arguments as Map)['studyFile'] as Map)
                      .cast<String, Object?>(),
                );
                return true;
              default:
                return null;
            }
          });

      await pumpEditor(
        tester,
        file: file,
        adGateOverride: (_, __) async => const QuizAdGateResult(
          granted: true,
          usedFallback: true,
          message:
              'Generate Quiz continued without an ad because AdMob was unavailable.',
        ),
        onRegenerateQuizSet: (config) async {
          regeneratedConfig = config;
          currentQuestions
            ..clear()
            ..add(
              buildQuestionRow(
                id: 22,
                sourceFile: config.sourceFileNameOverride ?? file.fileName,
                questionType: 'true_false',
                question:
                    'Feedback is the response sent back to the sender after a message is received.',
                options: const ['True', 'False', '', ''],
                correctIndex: 0,
                difficulty: config.exactMode ? 'exact' : config.difficulty,
              ),
            );
        },
      );

      final regenerateButton = find.text(
        'Save Changes and Regenerate',
        skipOffstage: false,
      );
      await tester.ensureVisible(regenerateButton);
      await tester.tap(regenerateButton);
      await tester.pumpAndSettle();

      expect(updatedStudyFilePayload, isNotNull);
      expect(updatedStudyFilePayload!['file_name'], file.fileName);
      expect(regeneratedConfig, isNotNull);
      expect(regeneratedConfig!.sourceFileNameOverride, file.fileName);
      expect(regeneratedConfig!.replaceExistingSourceQuestions, isTrue);
      expect(regeneratedConfig!.questionCountByType[QuizType.trueFalse], 1);
      expect(find.text('Quiz set updated and regenerated.'), findsOneWidget);
      expect(
        find.text(
          'Feedback is the response sent back to the sender after a message is received.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Edit question keeps the original difficulty and no difficulty picker is shown',
    (tester) async {
      final file = buildFile();
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(
          difficulty: 'hard',
          sourceFile: file.fileName,
          question: 'Which term refers to the path used to carry the message?',
          options: const ['Feedback', 'Sender', 'Channel', 'Receiver'],
          correctIndex: 2,
        ),
      ];
      Map<String, Object?>? updatedQuestionPayload;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return questionRows;
              case 'updateQuestion':
                updatedQuestionPayload = Map<String, Object?>.from(
                  ((call.arguments as Map)['question'] as Map)
                      .cast<String, Object?>(),
                );
                return true;
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: file);

      final editButton = find.text('Edit', skipOffstage: false).first;
      await tester.ensureVisible(editButton);
      await tester.tap(editButton);
      await tester.pumpAndSettle();

      expect(find.text('Difficulty: Easy'), findsNothing);
      expect(find.text('Difficulty: Medium'), findsNothing);
      expect(find.text('Difficulty: Hard'), findsNothing);
      expect(find.text('Difficulty: Exact'), findsNothing);
      expect(
        find.text('Difficulty stays Hard for this quiz set.'),
        findsOneWidget,
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Question text'),
        'Which term refers to the response sent back to the sender?',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(updatedQuestionPayload, isNotNull);
      expect(updatedQuestionPayload!['difficulty'], 'hard');
    },
  );
}
