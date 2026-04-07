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
    Size surfaceSize = const Size(430, 5000),
    Future<QuizAdGateResult> Function(
      BuildContext context,
      QuizAdAction action,
    )?
    adGateOverride,
    Future<void> Function(QuizGenerationConfig config)? onRegenerateQuizSet,
  }) async {
    await tester.binding.setSurfaceSize(surfaceSize);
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

    final emptyManifest = const StandardMessageCodec().encodeMessage(
      <String, Object?>{},
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
          final key = const StringCodec().decodeMessage(message);
          if (key == 'AssetManifest.bin') {
            return emptyManifest;
          }
          if (key == 'AssetManifest.json') {
            return const StringCodec().encodeMessage('{}');
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Save Changes and Regenerate persists a valid single-question quiz set before regeneration',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      Map<String, Object?>? updatedStudyFilePayload;
      QuizGenerationConfig? regeneratedConfig;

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

      await pumpEditor(
        tester,
        file: file,
        adGateOverride: (_, __) async => const QuizAdGateResult(
          granted: true,
          usedFallback: false,
          message: 'Generate Quiz unlocked after ad completion.',
        ),
        onRegenerateQuizSet: (config) async {
          regeneratedConfig = config;
        },
      );

      await tester.scrollUntilVisible(
        find.text('Save Changes and Regenerate').last,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Save Changes and Regenerate').last);
      await tester.pumpAndSettle();

      expect(updatedStudyFilePayload, isNotNull);
      expect(updatedStudyFilePayload!['file_name'], file.fileName);
      expect(regeneratedConfig, isNotNull);
      expect(
        find.text('Quiz set updated and regenerated.'),
        findsOneWidget,
      );
      expect(
        find.text('Complete the required quiz set fields before saving.'),
        findsNothing,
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

    await tester.pump(const Duration(milliseconds: 3000));
    await tester.pumpAndSettle();
  },
  );

  testWidgets(
    'Quiz Set Manager stays overflow-free on compact widths',
    (tester) async {
      final file = buildFile(
        fileName:
            'Very long communication and source reviewer set for compact editor.txt',
      );
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final currentQuestions = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                return true;
              default:
                return null;
            }
          });

      await pumpEditor(
        tester,
        file: file,
        surfaceSize: const Size(320, 820),
        adGateOverride: (_, __) async => const QuizAdGateResult(
          granted: true,
          usedFallback: false,
          message: 'Generate Quiz unlocked after ad completion.',
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(QuizSetEditorScreen), findsOneWidget);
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
          usedFallback: false,
          message: 'Generate Quiz unlocked after ad completion.',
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

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quiz set name'),
        'communication-updated.txt',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Extracted source text'),
        '''
Communication is the process of sharing information between a sender and a receiver.
Feedback is the response sent back to the sender after a message is received.
Channel is the path used to carry the message.
''',
      );

      final regenerateButton = find.text(
        'Save Changes and Regenerate',
        skipOffstage: false,
      );
      await tester.ensureVisible(regenerateButton);
      await tester.tap(regenerateButton);
      await tester.pumpAndSettle();

      expect(updatedStudyFilePayload, isNotNull);
      expect(updatedStudyFilePayload!['file_name'], 'communication-updated.txt');
      expect(regeneratedConfig, isNotNull);
      expect(
        regeneratedConfig!.sourceFileNameOverride,
        'communication-updated.txt',
      );
      expect(
        regeneratedConfig!.rawNoteText,
        contains('Feedback is the response sent back to the sender'),
      );
      expect(regeneratedConfig!.replaceExistingSourceQuestions, isTrue);
      expect(regeneratedConfig!.questionCountByType[QuizType.trueFalse], 1);
      expect(find.text('Quiz set updated and regenerated.'), findsOneWidget);
      expect(
        find.text('Complete the required quiz set fields before saving.'),
        findsNothing,
      );
      expect(
        find.text(
          'Feedback is the response sent back to the sender after a message is received.',
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Save Changes and Regenerate is blocked when ad gate denies generation access',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final currentQuestions = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      QuizGenerationConfig? regeneratedConfig;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                return true;
              default:
                return null;
            }
          });

      await pumpEditor(
        tester,
        file: file,
        adGateOverride: (_, __) async => const QuizAdGateResult(
          granted: false,
          usedFallback: false,
          message:
              'An internet connection is required to load the ad before generating a quiz.',
        ),
        onRegenerateQuizSet: (config) async {
          regeneratedConfig = config;
        },
      );

      final regenerateButton = find.text(
        'Save Changes and Regenerate',
        skipOffstage: false,
      );
      await tester.ensureVisible(regenerateButton);
      await tester.tap(regenerateButton);
      await tester.pumpAndSettle();

      expect(regeneratedConfig, isNull);
      expect(
        find.textContaining(
          'An internet connection is required to load the ad before generating a quiz.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Save Changes and Regenerate keeps working when File type is blank and does not show false required-fields error',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      Map<String, Object?>? updatedStudyFilePayload;
      QuizGenerationConfig? regeneratedConfig;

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

      await pumpEditor(
        tester,
        file: file,
        adGateOverride: (_, __) async => const QuizAdGateResult(
          granted: true,
          usedFallback: false,
          message: 'Generate Quiz unlocked after ad completion.',
        ),
        onRegenerateQuizSet: (config) async {
          regeneratedConfig = config;
        },
      );

      final fileTypeField = find.byType(TextFormField).at(1);
      expect(fileTypeField, findsOneWidget);
      await tester.enterText(fileTypeField, '');
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Save Changes and Regenerate').last,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Save Changes and Regenerate').last);
      await tester.pumpAndSettle();

      expect(updatedStudyFilePayload, isNotNull);
      expect(updatedStudyFilePayload!['file_type'], 'text');
      expect(regeneratedConfig, isNotNull);
      expect(regeneratedConfig!.sourceFileTypeOverride, 'text');
      expect(
        find.text('Quiz set updated and regenerated.'),
        findsOneWidget,
      );
      expect(
        find.text('Complete the required quiz set fields before saving.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Save Changes and Regenerate shows an accurate required-field message when quiz set name is missing',
    (tester) async {
      final file = buildFile();
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      var updateCalled = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return questionRows;
              case 'updateStudyFileQuizSet':
                updateCalled = true;
                return true;
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: file);

      final fileNameField = find.byType(TextFormField).at(0);
      expect(fileNameField, findsOneWidget);
      await tester.enterText(fileNameField, '   ');
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Save Changes and Regenerate').last,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Save Changes and Regenerate').last);
      await tester.pumpAndSettle();

      expect(updateCalled, isFalse);
      expect(
        find.text('Required field missing: Quiz set name.'),
        findsOneWidget,
      );
      expect(find.text('Enter a quiz set name.'), findsOneWidget);
      expect(
        find.text('Complete the required quiz set fields before saving.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Save Changes and Regenerate shows an accurate required-field message when extracted source text is missing',
    (tester) async {
      final file = buildFile();
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      var updateCalled = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return questionRows;
              case 'updateStudyFileQuizSet':
                updateCalled = true;
                return true;
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: file);

      final extractedTextField = find.byType(TextFormField).at(2);
      expect(extractedTextField, findsOneWidget);
      await tester.enterText(extractedTextField, '   ');
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Save Changes and Regenerate').last,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Save Changes and Regenerate').last);
      await tester.pumpAndSettle();

      expect(updateCalled, isFalse);
      expect(
        find.text('Required field missing: Extracted source text.'),
        findsOneWidget,
      );
      expect(find.text('Enter extracted source text.'), findsOneWidget);
      expect(
        find.text('Complete the required quiz set fields before saving.'),
        findsNothing,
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

  testWidgets(
    'Save Changes and Regenerate shows clear feedback when the quiz set record is missing',
    (tester) async {
      final fileWithoutId = StudyFileModel(
        fileName: 'missing_record.txt',
        fileType: 'txt',
        extractedText: buildFile().extractedText,
        createdAt: DateTime(2026, 3, 28),
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[
                  buildQuestionRow(sourceFile: fileWithoutId.fileName),
                ];
              case 'getStudyFiles':
                fail('getStudyFiles should not run when file id is missing.');
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: fileWithoutId);

      await tester.scrollUntilVisible(
        find.text('Save Changes and Regenerate').last,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Save Changes and Regenerate').last);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'This quiz set record is missing. Reopen it from Upload and try again.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Quiz Set Manager shows only the single regenerate action button',
    (tester) async {
      final file = buildFile();
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return questionRows;
              case 'getStudyFiles':
                return <Map<String, Object?>>[file.toMap()];
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: file);

      await tester.scrollUntilVisible(
        find.text('Save Changes and Regenerate', skipOffstage: false),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final regenerateButtonFinder = find
          .widgetWithText(FilledButton, 'Save Changes and Regenerate')
          .last;

      expect(regenerateButtonFinder, findsOneWidget);
      expect(find.text('Save Set'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Save Set'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Save Set'), findsNothing);
    },
  );

  testWidgets(
    'Question type filters use count-based chips only and keep All filtering behavior',
    (tester) async {
      final file = buildFile();
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(
          id: 71,
          sourceFile: file.fileName,
          questionType: 'identification',
          question: 'Identify the receiver in communication.',
          options: const ['Receiver', 'Sender', 'Noise', 'Channel'],
          correctIndex: 0,
        ),
        buildQuestionRow(
          id: 72,
          sourceFile: file.fileName,
          questionType: 'multiple_choice',
          question: 'Which element carries the message to the receiver?',
          options: const ['Feedback', 'Context', 'Channel', 'Tone'],
          correctIndex: 2,
        ),
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return questionRows;
              case 'getStudyFiles':
                return <Map<String, Object?>>[file.toMap()];
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: file);

      await tester.scrollUntilVisible(
        find.textContaining('Questions in this quiz set'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilterChip, 'All'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'Identification'), findsNothing);
      expect(find.widgetWithText(FilterChip, 'Multiple Choice'), findsNothing);
      expect(
        find.widgetWithText(FilterChip, 'Identification: 1'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilterChip, 'Multiple Choice: 1'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilterChip, 'Identification: 1'));
      await tester.pumpAndSettle();

      expect(find.text('Showing 1 question(s)'), findsOneWidget);
      expect(
        find.text('Identify the receiver in communication.'),
        findsOneWidget,
      );
      expect(
        find.text('Which element carries the message to the receiver?'),
        findsNothing,
      );

      await tester.tap(find.widgetWithText(FilterChip, 'All'));
      await tester.pumpAndSettle();

      expect(find.text('Showing 2 question(s)'), findsOneWidget);
      expect(
        find.text('Which element carries the message to the receiver?'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Generation settings no longer show Difficulty section or Easy/Medium/Hard/Exact chips',
    (tester) async {
      final file = buildFile();
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return questionRows;
              case 'getStudyFiles':
                return <Map<String, Object?>>[file.toMap()];
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: file);

      await tester.scrollUntilVisible(
        find.text('Generation settings'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Update quiz types and target counts for this source file.'),
        findsOneWidget,
      );
      expect(find.text('Difficulty'), findsNothing);

      expect(find.widgetWithText(ChoiceChip, 'Easy'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Medium'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Hard'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Exact'), findsNothing);

      expect(find.text('Quiz types'), findsOneWidget);
      expect(
        find.text('Save Changes and Regenerate', skipOffstage: false),
        findsOneWidget,
      );
    },
  );
}
