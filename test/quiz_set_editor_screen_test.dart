import 'dart:async';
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

  Future<Future<bool?>> pumpEditorRoute(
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
    final result = Completer<bool?>();
    await tester.binding.setSurfaceSize(surfaceSize);
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    final value = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => QuizSetEditorScreen(
                          initialFile: file,
                          adGateOverride: adGateOverride,
                          onRegenerateQuizSet: onRegenerateQuizSet,
                        ),
                      ),
                    );
                    if (!result.isCompleted) {
                      result.complete(value);
                    }
                  },
                  child: const Text('Open Quiz Set Manager'),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Open Quiz Set Manager'));
    await tester.pumpAndSettle();
    return result.future;
  }

  Future<FilledButton> scrollToRegenerateActionButton(
    WidgetTester tester,
  ) async {
    await tester.scrollUntilVisible(
      find.text('Save Changes and Regenerate', skipOffstage: false),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    return tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save Changes and Regenerate'),
    );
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

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Extracted source text'),
        '${file.extractedText}\nSender chooses the best channel for the message.',
      );
      await tester.pumpAndSettle();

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
      expect(find.text('Quiz set updated and regenerated.'), findsOneWidget);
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
    'Save Changes and Regenerate stays disabled until the quiz set is dirty and resets after success',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      var adCalls = 0;
      var saveCalls = 0;
      QuizGenerationConfig? regeneratedConfig;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(questionRows);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                saveCalls++;
                return true;
              default:
                return null;
            }
          });

      await pumpEditor(
        tester,
        file: file,
        adGateOverride: (_, __) async {
          adCalls++;
          return const QuizAdGateResult(
            granted: true,
            usedFallback: false,
            message: 'Generate Quiz unlocked after ad completion.',
          );
        },
        onRegenerateQuizSet: (config) async {
          regeneratedConfig = config;
        },
      );

      var regenerateButton = await scrollToRegenerateActionButton(tester);
      expect(regenerateButton.onPressed, isNull);

      await tester.tap(
        find.text('Save Changes and Regenerate', skipOffstage: false),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();

      expect(adCalls, 0);
      expect(saveCalls, 0);
      expect(regeneratedConfig, isNull);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quiz set name'),
        'communication-revised.txt',
      );
      await tester.pumpAndSettle();

      regenerateButton = await scrollToRegenerateActionButton(tester);
      expect(regenerateButton.onPressed, isNotNull);

      await tester.tap(find.text('Save Changes and Regenerate', skipOffstage: false));
      await tester.pumpAndSettle();

      expect(adCalls, 1);
      expect(saveCalls, 1);
      expect(regeneratedConfig, isNotNull);

      regenerateButton = await scrollToRegenerateActionButton(tester);
      expect(regenerateButton.onPressed, isNull);
    },
  );

  testWidgets('Quiz Set Manager stays overflow-free on compact widths', (
    tester,
  ) async {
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
  });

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
      expect(
        updatedStudyFilePayload!['file_name'],
        'communication-updated.txt',
      );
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
      var saveAttempts = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                saveAttempts++;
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

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quiz set name'),
        'communication-restricted.txt',
      );
      await tester.pumpAndSettle();

      final regenerateButton = find.text(
        'Save Changes and Regenerate',
        skipOffstage: false,
      );
      await tester.ensureVisible(regenerateButton);
      await tester.tap(regenerateButton);
      await tester.pumpAndSettle();

      expect(regeneratedConfig, isNull);
      expect(saveAttempts, 0);
      expect(
        find.textContaining(
          'An internet connection is required to load the ad before generating a quiz.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Save Changes and Regenerate shows loading immediately, waits for the ad, and blocks duplicate taps',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final currentQuestions = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      final adCompleter = Completer<QuizAdGateResult>();
      final callOrder = <String>[];
      var adCalls = 0;
      var saveCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                saveCalls++;
                callOrder.add('save');
                return true;
              default:
                return null;
            }
          });

      await pumpEditor(
        tester,
        file: file,
        adGateOverride: (_, __) {
          adCalls++;
          callOrder.add('ad');
          return adCompleter.future;
        },
        onRegenerateQuizSet: (config) async {
          callOrder.add('regenerate');
        },
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quiz set name'),
        'communication-loading.txt',
      );
      await tester.pumpAndSettle();

      final regenerateButton = find.text(
        'Save Changes and Regenerate',
        skipOffstage: false,
      );
      await tester.ensureVisible(regenerateButton);
      await tester.tap(regenerateButton);
      await tester.pump();

      expect(adCalls, 1);
      expect(saveCalls, 0);
      expect(
        find.widgetWithText(FilledButton, 'Saving changes...'),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, 'Saving changes...'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(adCalls, 1);

      adCompleter.complete(
        const QuizAdGateResult(
          granted: true,
          usedFallback: false,
          message: 'Generate Quiz unlocked after ad completion.',
        ),
      );
      await tester.pumpAndSettle();

      expect(callOrder, containsAllInOrder(['ad', 'save', 'regenerate']));
      expect(saveCalls, 1);
      expect(find.text('Quiz set updated and regenerated.'), findsOneWidget);
    },
  );

  testWidgets('back exits without confirmation when nothing changed', (
    tester,
  ) async {
    final file = buildFile();
    final questionRows = <Map<String, Object?>>[
      buildQuestionRow(sourceFile: file.fileName),
    ];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getQuestionsBySourceFile':
              return List<Map<String, Object?>>.from(questionRows);
            default:
              return <Object?>[];
          }
        });

    final resultFuture = await pumpEditorRoute(tester, file: file);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Unsaved changes'), findsNothing);
    expect(find.byType(QuizSetEditorScreen), findsNothing);
    expect(await resultFuture, isFalse);
  });

  testWidgets(
    'back with unsaved changes offers Save and Regenerate and exits after the ad-backed flow succeeds',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      var adCalls = 0;
      var saveCalls = 0;
      QuizGenerationConfig? regeneratedConfig;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(questionRows);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                saveCalls++;
                return true;
              default:
                return null;
            }
          });

      final resultFuture = await pumpEditorRoute(
        tester,
        file: file,
        adGateOverride: (_, __) async {
          adCalls++;
          return const QuizAdGateResult(
            granted: true,
            usedFallback: false,
            message: 'Generate Quiz unlocked after ad completion.',
          );
        },
        onRegenerateQuizSet: (config) async {
          regeneratedConfig = config;
        },
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quiz set name'),
        'communication-revised.txt',
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Unsaved changes'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Save and Regenerate'),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(FilledButton, 'Save and Regenerate'),
      );
      await tester.pumpAndSettle();

      expect(adCalls, 1);
      expect(saveCalls, 1);
      expect(regeneratedConfig, isNotNull);
      expect(find.byType(QuizSetEditorScreen), findsNothing);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(await resultFuture, isTrue);
    },
  );

  testWidgets('Discard restores added quiz changes before leaving the screen', (
    tester,
  ) async {
    final file = buildFile();
    final studyFiles = <Map<String, Object?>>[file.toMap()];
    final currentQuestions = <Map<String, Object?>>[
      buildQuestionRow(
        id: 81,
        sourceFile: file.fileName,
        question: 'Existing question in set.',
      ),
    ];
    var nextQuestionId = 900;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getQuestionsBySourceFile':
              return List<Map<String, Object?>>.from(currentQuestions);
            case 'getStudyFiles':
              return studyFiles;
            case 'updateStudyFileQuizSet':
              return true;
            case 'insertQuestions':
              final args = (call.arguments as Map).cast<String, Object?>();
              final inserted = (args['questions'] as List)
                  .whereType<Map>()
                  .map((item) => Map<String, Object?>.from(item))
                  .toList(growable: false);
              for (final question in inserted) {
                currentQuestions.add({
                  ...question,
                  'id': nextQuestionId++,
                  'note_id': question['note_id'] ?? 1,
                });
              }
              return null;
            case 'deleteQuestionById':
              final args = (call.arguments as Map).cast<String, Object?>();
              final id = (args['id'] as num?)?.toInt();
              currentQuestions.removeWhere(
                (row) => (row['id'] as num?)?.toInt() == id,
              );
              return true;
            default:
              return null;
          }
        });

    final resultFuture = await pumpEditorRoute(tester, file: file);

    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Add Quiz'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ListTile, 'True/False').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(
      currentQuestions
          .where(
            (row) => row['question_text'] == 'New true or false statement.',
          )
          .length,
      1,
    );

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Discard'));
    await tester.pumpAndSettle();

    expect(find.byType(QuizSetEditorScreen), findsNothing);
    expect(await resultFuture, isFalse);
    expect(
      currentQuestions
          .where((row) => row['question_text'] == 'Existing question in set.')
          .length,
      1,
    );
    expect(
      currentQuestions
          .where(
            (row) => row['question_text'] == 'New true or false statement.',
          )
          .length,
      0,
    );
  });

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
      expect(find.text('Quiz set updated and regenerated.'), findsOneWidget);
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
    'Edit question save is a no-op when nothing changed and does not mark the quiz set dirty',
    (tester) async {
      final file = buildFile();
      final questionRows = <Map<String, Object?>>[
        buildQuestionRow(sourceFile: file.fileName),
      ];
      var updateQuestionCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(questionRows);
              case 'updateQuestion':
                updateQuestionCalls++;
                return true;
              default:
                return <Object?>[];
            }
          });

      await pumpEditor(tester, file: file);

      await tester.tap(find.widgetWithText(TextButton, 'Edit').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(updateQuestionCalls, 0);

      final regenerateButton = await scrollToRegenerateActionButton(tester);
      expect(regenerateButton.onPressed, isNull);
      expect(find.text('Unsaved changes'), findsNothing);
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

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quiz set name'),
        'missing_record_revised.txt',
      );
      await tester.pumpAndSettle();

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
    'Quiz Set Manager shows Add Quiz and Save Changes and Regenerate action buttons',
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
      final addQuizButtonFinder = find.widgetWithText(FilledButton, 'Add Quiz');

      expect(regenerateButtonFinder, findsOneWidget);
      expect(addQuizButtonFinder, findsOneWidget);
      expect(
        tester.widget<FilledButton>(regenerateButtonFinder).onPressed,
        isNull,
      );
      expect(find.text('Save Set'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Save Set'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Save Set'), findsNothing);
    },
  );

  testWidgets('Add Quiz shows the correct icon for every quiz type', (
    tester,
  ) async {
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
      find.widgetWithText(FilledButton, 'Add Quiz'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz'));
    await tester.pumpAndSettle();

    const expectedIcons = <String, IconData>{
      'Identification': Icons.badge_rounded,
      'Evaluation': Icons.rate_review_rounded,
      'True/False': Icons.toggle_on_rounded,
      'Flashcard': Icons.style_rounded,
      'Multiple Choice': Icons.radio_button_checked_rounded,
      'Fill-in-the-Blanks': Icons.edit_note_rounded,
      'Matching': Icons.link_rounded,
      'Multiple Response': Icons.checklist_rounded,
    };

    for (final entry in expectedIcons.entries) {
      final tileFinder = find.widgetWithText(ListTile, entry.key);
      expect(tileFinder, findsOneWidget);
      final iconFinder = find.descendant(
        of: tileFinder,
        matching: find.byType(Icon),
      );
      expect(iconFinder, findsOneWidget);
      expect(tester.widget<Icon>(iconFinder).icon, entry.value);
    }

    expect(find.byIcon(Icons.question_mark), findsNothing);
    expect(find.byIcon(Icons.quiz_outlined), findsNothing);
  });

  testWidgets(
    'Add Quiz lets the user choose a quiz type, load template, and save into the current quiz set',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final currentQuestions = <Map<String, Object?>>[
        buildQuestionRow(
          id: 81,
          sourceFile: file.fileName,
          question: 'Existing question in set.',
        ),
      ];
      Map<String, Object?>? insertedQuestion;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'insertQuestions':
                final args = (call.arguments as Map).cast<String, Object?>();
                final list = (args['questions'] as List)
                    .whereType<Map>()
                    .map((item) => Map<String, Object?>.from(item))
                    .toList(growable: false);
                expect(list, isNotEmpty);
                insertedQuestion = list.first;
                currentQuestions.add({
                  ...insertedQuestion!,
                  'id': 999,
                  'note_id': insertedQuestion!['note_id'] ?? 1,
                });
                return null;
              default:
                return null;
            }
          });

      await pumpEditor(tester, file: file);

      await tester.scrollUntilVisible(
        find.widgetWithText(FilledButton, 'Add Quiz'),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ListTile, 'True/False').first);
      await tester.pumpAndSettle();

      expect(find.text('Add Quiz'), findsWidgets);
      expect(find.widgetWithText(TextField, 'Question text'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Save and Regenerate'),
        findsNothing,
      );
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(insertedQuestion, isNotNull);
      expect(insertedQuestion!['question_type'], QuizType.trueFalse.id);
      expect(insertedQuestion!['source_file'], file.fileName);
      expect(find.text('New true or false statement.'), findsOneWidget);
    },
  );

  testWidgets('added quiz items stay saved after Save Changes and Regenerate', (
    tester,
  ) async {
    final file = buildFile();
    final studyFiles = <Map<String, Object?>>[file.toMap()];
    final currentQuestions = <Map<String, Object?>>[
      buildQuestionRow(
        id: 181,
        sourceFile: file.fileName,
        question: 'Existing question in set.',
      ),
    ];
    var nextQuestionId = 500;
    bool? replaceExistingSourceQuestions;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getQuestionsBySourceFile':
              return List<Map<String, Object?>>.from(currentQuestions);
            case 'getStudyFiles':
              return studyFiles;
            case 'updateStudyFileQuizSet':
              return true;
            case 'insertQuestions':
              final args = (call.arguments as Map).cast<String, Object?>();
              final inserted = (args['questions'] as List)
                  .whereType<Map>()
                  .map((item) => Map<String, Object?>.from(item))
                  .toList(growable: false);
              for (final question in inserted) {
                currentQuestions.add({
                  ...question,
                  'id': nextQuestionId++,
                  'note_id': question['note_id'] ?? 1,
                });
              }
              return null;
            case 'deleteQuestionById':
              final args = (call.arguments as Map).cast<String, Object?>();
              final id = (args['id'] as num?)?.toInt();
              currentQuestions.removeWhere(
                (row) => (row['id'] as num?)?.toInt() == id,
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
        replaceExistingSourceQuestions = config.replaceExistingSourceQuestions;
        currentQuestions.add(
          buildQuestionRow(
            id: nextQuestionId++,
            sourceFile: config.sourceFileNameOverride ?? file.fileName,
            question: 'Existing question in set.',
          ),
        );
      },
    );

    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Add Quiz'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add Quiz'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ListTile, 'True/False').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    final regenerateButton = find.text(
      'Save Changes and Regenerate',
      skipOffstage: false,
    );
    await tester.ensureVisible(regenerateButton);
    await tester.tap(regenerateButton);
    await tester.pumpAndSettle();

    expect(replaceExistingSourceQuestions, isFalse);
    expect(find.text('Existing question in set.'), findsOneWidget);
    expect(find.text('New true or false statement.'), findsOneWidget);
    expect(
      currentQuestions
          .where((row) => row['question_text'] == 'Existing question in set.')
          .length,
      1,
    );
    expect(
      currentQuestions
          .where(
            (row) => row['question_text'] == 'New true or false statement.',
          )
          .length,
      1,
    );
  });

  testWidgets(
    'edited quiz items stay edited after Save Changes and Regenerate',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final currentQuestions = <Map<String, Object?>>[
        buildQuestionRow(
          id: 201,
          sourceFile: file.fileName,
          question: 'Original generated question.',
        ),
      ];
      const updatedQuestion = 'Edited question stays saved.';
      var nextQuestionId = 700;
      bool? replaceExistingSourceQuestions;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                return true;
              case 'updateQuestion':
                final args = (call.arguments as Map).cast<String, Object?>();
                final question = (args['question'] as Map)
                    .cast<String, Object?>();
                final id = (question['id'] as num?)?.toInt();
                final index = currentQuestions.indexWhere(
                  (row) => (row['id'] as num?)?.toInt() == id,
                );
                if (index >= 0) {
                  currentQuestions[index] = {
                    ...currentQuestions[index],
                    ...question,
                    'id': id,
                    'note_id': question['note_id'] ?? 1,
                  };
                  return true;
                }
                return false;
              case 'deleteQuestionById':
                final args = (call.arguments as Map).cast<String, Object?>();
                final id = (args['id'] as num?)?.toInt();
                currentQuestions.removeWhere(
                  (row) => (row['id'] as num?)?.toInt() == id,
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
          replaceExistingSourceQuestions =
              config.replaceExistingSourceQuestions;
          currentQuestions.add(
            buildQuestionRow(
              id: nextQuestionId++,
              sourceFile: config.sourceFileNameOverride ?? file.fileName,
              question: 'Original generated question.',
            ),
          );
        },
      );

      await tester.tap(find.widgetWithText(TextButton, 'Edit').first);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Question text'),
        updatedQuestion,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      final regenerateButton = find.text(
        'Save Changes and Regenerate',
        skipOffstage: false,
      );
      await tester.ensureVisible(regenerateButton);
      await tester.tap(regenerateButton);
      await tester.pumpAndSettle();

      expect(replaceExistingSourceQuestions, isFalse);
      expect(find.text(updatedQuestion), findsOneWidget);
      expect(find.text('Original generated question.'), findsNothing);
      expect(
        currentQuestions
            .where((row) => row['question_text'] == updatedQuestion)
            .length,
        1,
      );
      expect(
        currentQuestions
            .where(
              (row) => row['question_text'] == 'Original generated question.',
            )
            .length,
        0,
      );
    },
  );

  testWidgets(
    'deleted quiz items stay deleted after Save Changes and Regenerate',
    (tester) async {
      final file = buildFile();
      final studyFiles = <Map<String, Object?>>[file.toMap()];
      final currentQuestions = <Map<String, Object?>>[
        buildQuestionRow(
          id: 221,
          sourceFile: file.fileName,
          question: 'Question to remove.',
        ),
        buildQuestionRow(
          id: 222,
          sourceFile: file.fileName,
          question: 'Question to keep.',
        ),
      ];
      var nextQuestionId = 900;
      bool? replaceExistingSourceQuestions;
      Map<QuizType, int>? regeneratedTypeCounts;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getQuestionsBySourceFile':
                return List<Map<String, Object?>>.from(currentQuestions);
              case 'getStudyFiles':
                return studyFiles;
              case 'updateStudyFileQuizSet':
                return true;
              case 'deleteQuestionById':
                final args = (call.arguments as Map).cast<String, Object?>();
                final id = (args['id'] as num?)?.toInt();
                currentQuestions.removeWhere(
                  (row) => (row['id'] as num?)?.toInt() == id,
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
          replaceExistingSourceQuestions =
              config.replaceExistingSourceQuestions;
          regeneratedTypeCounts = Map<QuizType, int>.from(
            config.questionCountByType,
          );
          currentQuestions.add(
            buildQuestionRow(
              id: nextQuestionId++,
              sourceFile: config.sourceFileNameOverride ?? file.fileName,
              question: 'Question to remove.',
            ),
          );
        },
      );

      final removeQuestionCard = find.ancestor(
        of: find.text('Question to remove.'),
        matching: find.byType(Card),
      );
      await tester.tap(
        find.descendant(
          of: removeQuestionCard,
          matching: find.widgetWithText(TextButton, 'Delete Quiz'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete Quiz'));
      await tester.pumpAndSettle();

      final regenerateButton = find.text(
        'Save Changes and Regenerate',
        skipOffstage: false,
      );
      await tester.ensureVisible(regenerateButton);
      await tester.tap(regenerateButton);
      await tester.pumpAndSettle();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(replaceExistingSourceQuestions, isFalse);
      expect(regeneratedTypeCounts?[QuizType.multipleChoice], 1);
      expect(
        currentQuestions
            .where((row) => row['question_text'] == 'Question to remove.')
            .length,
        0,
      );
      expect(
        currentQuestions
            .where((row) => row['question_text'] == 'Question to keep.')
            .length,
        1,
      );
      expect(find.text('Question to remove.'), findsNothing);
      expect(find.text('Question to keep.'), findsOneWidget);
    },
  );

  testWidgets('Delete Quiz removes only the selected quiz after confirmation', (
    tester,
  ) async {
    final file = buildFile();
    final studyFiles = <Map<String, Object?>>[file.toMap()];
    final currentQuestions = <Map<String, Object?>>[
      buildQuestionRow(
        id: 91,
        sourceFile: file.fileName,
        question: 'Alpha question to delete.',
      ),
      buildQuestionRow(
        id: 92,
        sourceFile: file.fileName,
        question: 'Beta question to keep.',
      ),
    ];
    int? deletedId;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getQuestionsBySourceFile':
              return List<Map<String, Object?>>.from(currentQuestions);
            case 'getStudyFiles':
              return studyFiles;
            case 'deleteQuestionById':
              final args = (call.arguments as Map).cast<String, Object?>();
              deletedId = (args['id'] as num?)?.toInt();
              currentQuestions.removeWhere(
                (row) => (row['id'] as num?)?.toInt() == deletedId,
              );
              return true;
            default:
              return null;
          }
        });

    await pumpEditor(tester, file: file);

    expect(find.text('Alpha question to delete.'), findsOneWidget);
    expect(find.text('Beta question to keep.'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Delete Quiz').first);
    await tester.pumpAndSettle();

    expect(
      find.text('Delete this quiz from the current quiz set?'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Delete Quiz'));
    await tester.pumpAndSettle();

    expect(deletedId, equals(91));
    expect(find.text('Alpha question to delete.'), findsNothing);
    expect(find.text('Beta question to keep.'), findsOneWidget);
  });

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
        find.text('Update quiz types for this source file.'),
        findsOneWidget,
      );
      expect(find.text('Difficulty'), findsNothing);
      expect(find.text('Target question counts'), findsNothing);
      expect(find.textContaining('Current:'), findsNothing);
      expect(find.byTooltip('Decrease target count'), findsNothing);
      expect(find.byTooltip('Increase target count'), findsNothing);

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
