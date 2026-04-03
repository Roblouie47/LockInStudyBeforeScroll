import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/models/quiz_type.dart';
import 'package:lockin_study_before_scroll/core/services/note_to_quiz_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generator_service.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
  });

  test('accepts short structured notes and saves reliable questions', () async {
    final insertedQuestions = <Map<String, Object?>>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'insertStudyFile':
              return 1;
            case 'insertNote':
              return 101;
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'insertQuestions':
              final args = Map<String, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final questions =
                  ((args['questions'] as List?) ?? const <Object?>[])
                      .whereType<Map>()
                      .map((item) => Map<String, Object?>.from(item))
                      .toList(growable: false);
              insertedQuestions.addAll(questions);
              return null;
            default:
              return null;
          }
        });

    final service = NoteToQuizService();
    final result = await service.createQuestionsAndSaveWithConfig(
      config: const QuizGenerationConfig(
        title: 'Communication Basics',
        rawNoteText: '''
Sender - source of the message
Receiver - person who gets the message
''',
        difficulty: 'medium',
        quizTypes: {QuizType.identification},
        questionCountByType: {QuizType.identification: 2},
      ),
    );

    expect(result.questionCount, 2);
    expect(insertedQuestions.length, result.questionCount);
    expect(
      insertedQuestions.every(
        (question) =>
            (question['question_text'] as String?)?.trim().isNotEmpty ?? false,
      ),
      isTrue,
    );
  });

  test(
    'uses reviewed preview candidate overrides during final generation',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 707;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final questions =
                    ((args['questions'] as List?) ?? const <Object?>[])
                        .whereType<Map>()
                        .map((item) => Map<String, Object?>.from(item))
                        .toList(growable: false);
                insertedQuestions.addAll(questions);
                return null;
              default:
                return null;
            }
          });

      const rawText = '''
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Noise disrupts message delivery.
''';
      const editedQuestion = 'Feedback helps the speaker adjust the message.';

      final previewGenerator = QuizGeneratorService();
      final basePreview = previewGenerator.buildPreviewSync(
        noteText: rawText,
        targetCount: 4,
        quizTypes: {QuizType.trueFalse},
        difficulty: 'exact',
        preserveSourceWording: true,
      );
      final reviewedPreview = basePreview.copyWith(
        metadata: {
          ...basePreview.metadata,
          QuizGeneratorService.previewCandidateOverrideKey: [
            SmartQuizCandidate(
              id: 'edited-preview-candidate',
              question: editedQuestion,
              options: const <String>['True', 'False'],
              correctIndex: 0,
              difficulty: 'exact',
              questionTypeId: QuizType.trueFalse.id,
              confidence: 0.95,
              traceability: const QuizSourceTraceModel(
                sourceRaw: editedQuestion,
                parsedItemId: 'manual-preview-item-1',
                sourceIndex: 1,
                parserType: 'manual',
                confidenceScore: 0.95,
                metadata: <String, Object?>{'manual_preview_item': true},
              ),
              metadata: const <String, Object?>{
                'preview_edited': true,
                'manual_preview_item': true,
              },
            ).toMap(),
          ],
          'preview_reviewed': true,
        },
      );

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: QuizGenerationConfig(
          title: 'Reviewed Preview Quiz',
          rawNoteText: rawText,
          difficulty: 'exact',
          exactMode: true,
          quizTypes: const {QuizType.trueFalse},
          questionCountByType: const {QuizType.trueFalse: 1},
          preparedPreview: reviewedPreview,
        ),
      );

      expect(result.questionCount, greaterThan(0));
      expect(insertedQuestions, isNotEmpty);
      expect(
        insertedQuestions.any(
          (question) =>
              ('${question['question_text'] ?? ''}').trim() == editedQuestion,
        ),
        isTrue,
      );
    },
  );

  test(
    'replaces source questions and preserves explicit source file mapping',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];
      final insertedStudyFiles = <Map<String, Object?>>[];
      final deletedSourceFiles = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertStudyFile':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                insertedStudyFiles.add(
                  Map<String, Object?>.from(
                    args['studyFile'] as Map<Object?, Object?>,
                  ),
                );
                return 1;
              case 'insertNote':
                return 303;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'deleteQuestionsBySourceFile':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                deletedSourceFiles.add('${args['sourceFile'] ?? ''}');
                return null;
              case 'insertQuestions':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final questions =
                    ((args['questions'] as List?) ?? const <Object?>[])
                        .whereType<Map>()
                        .map((item) => Map<String, Object?>.from(item))
                        .toList(growable: false);
                insertedQuestions.addAll(questions);
                return null;
              default:
                return null;
            }
          });

      final service = NoteToQuizService();
      const sourceFileName = 'Purposive-Comm-MIDL1_choladeck.pptx';
      await service.createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Purposive Communication',
          rawNoteText: '''
Communication - process of sharing information
Noise - anything that disrupts the message
''',
          sourceFileNameOverride: sourceFileName,
          sourceFileTypeOverride: 'pptx',
          difficulty: 'medium',
          quizTypes: {QuizType.identification},
          questionCountByType: {QuizType.identification: 2},
          replaceExistingSourceQuestions: true,
        ),
      );

      expect(deletedSourceFiles, [sourceFileName]);
      expect(insertedStudyFiles, isNotEmpty);
      expect(insertedStudyFiles.single['file_name'], sourceFileName);
      expect(insertedStudyFiles.single['file_type'], 'pptx');
      expect(insertedQuestions, isNotEmpty);
      expect(
        insertedQuestions.every(
          (question) => question['source_file'] == sourceFileName,
        ),
        isTrue,
      );
    },
  );

  test(
    'accepts clean factual lesson text for multiple choice instead of rejecting it',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 404;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final questions =
                    ((args['questions'] as List?) ?? const <Object?>[])
                        .whereType<Map>()
                        .map((item) => Map<String, Object?>.from(item))
                        .toList(growable: false);
                insertedQuestions.addAll(questions);
                return null;
              default:
                return null;
            }
          });

      final service = NoteToQuizService();
      final result = await service.createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Communication Facts',
          rawNoteText: '''
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Noise disrupts message delivery.
''',
          difficulty: 'medium',
          quizTypes: {QuizType.multipleChoice},
          questionCountByType: {QuizType.multipleChoice: 2},
        ),
      );

      expect(result.questionCount, greaterThan(0));
      expect(insertedQuestions, isNotEmpty);
    },
  );

  test(
    'accepts sentence-based lesson text without relying on separator formatting',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 454;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final questions =
                    ((args['questions'] as List?) ?? const <Object?>[])
                        .whereType<Map>()
                        .map((item) => Map<String, Object?>.from(item))
                        .toList(growable: false);
                insertedQuestions.addAll(questions);
                return null;
              default:
                return null;
            }
          });

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Sentence-Based Communication Notes',
          rawNoteText: '''
Communication is the process of sharing information.
The function of feedback is to help the speaker adjust the message.
Channel is used for carrying the message from sender to receiver.
Context
The situation that surrounds the message and affects meaning.
Noise causes misunderstanding during message exchange.
''',
          difficulty: 'medium',
          quizTypes: {QuizType.identification, QuizType.flashcard},
          questionCountByType: {
            QuizType.identification: 2,
            QuizType.flashcard: 2,
          },
        ),
      );

      expect(result.questionCount, 4);
      expect(insertedQuestions.length, 4);
      expect(
        insertedQuestions.every(
          (question) =>
              (question['question_text'] as String?)?.trim().isNotEmpty ??
              false,
        ),
        isTrue,
      );
    },
  );

  test(
    'preserves exact per-type counts when reliable source content is sufficient',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 505;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final questions =
                    ((args['questions'] as List?) ?? const <Object?>[])
                        .whereType<Map>()
                        .map((item) => Map<String, Object?>.from(item))
                        .toList(growable: false);
                insertedQuestions.addAll(questions);
                return null;
              default:
                return null;
            }
          });

      const source = '''
Sender - source of the message
Receiver - person who gets the message
Message - information being communicated
Feedback - response sent back to the speaker
Noise - anything that disrupts the message
Channel - pathway used to carry the message
Encoding - process of turning ideas into symbols
Decoding - process of interpreting the message
Context - situation surrounding the message
Barrier - obstacle that blocks understanding
Clarity - quality of being easy to understand
Medium - means used to transmit the message
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Communication Set',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {
            QuizType.identification,
            QuizType.fillInTheBlanks,
            QuizType.flashcard,
          },
          questionCountByType: {
            QuizType.identification: 10,
            QuizType.fillInTheBlanks: 10,
            QuizType.flashcard: 10,
          },
        ),
      );

      expect(result.questionCount, 30);
      expect(insertedQuestions.length, 30);

      final typeCounts = <String, int>{};
      for (final question in insertedQuestions) {
        final typeId = '${question['question_type'] ?? ''}';
        typeCounts[typeId] = (typeCounts[typeId] ?? 0) + 1;
      }

      expect(typeCounts[QuizType.identification.id], 10);
      expect(typeCounts[QuizType.fillInTheBlanks.id], 10);
      expect(typeCounts[QuizType.flashcard.id], 10);
    },
  );

  test(
    'shows a specific type shortage message when source cannot meet requested counts',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 606;
              case 'getNotes':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      const source = '''
Elements of communication
Sender - source of the message
Receiver - person who gets the message
''';

      await expectLater(
        NoteToQuizService().createQuestionsAndSaveWithConfig(
          config: const QuizGenerationConfig(
            title: 'Matching Shortage',
            rawNoteText: source,
            difficulty: 'medium',
            quizTypes: {QuizType.matching},
            questionCountByType: {QuizType.matching: 10},
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Matching'),
          ),
        ),
      );
    },
  );

  test(
    'expands quiz coverage from structured preview records without raw-line top-up traces',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 707;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final questions =
                    ((args['questions'] as List?) ?? const <Object?>[])
                        .whereType<Map>()
                        .map((item) => Map<String, Object?>.from(item))
                        .toList(growable: false);
                insertedQuestions.addAll(questions);
                return null;
              default:
                return null;
            }
          });

      const source = '''
Sender - source of the message
Receiver - person who gets the message
Message - information being communicated
Feedback - response sent back to the speaker
Noise - anything that disrupts the message
Channel - pathway used to carry the message
Encoding - process of turning ideas into symbols
Decoding - process of interpreting the message
 Context - situation surrounding the message
 Barrier - obstacle that blocks understanding
 Clarity - quality of being easy to understand
 Medium - means used to transmit the message
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Structured Expansion',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {QuizType.fillInTheBlanks},
        ),
      );

      expect(result.questionCount, greaterThan(0));
      expect(insertedQuestions, isNotEmpty);

      final parserTypes = insertedQuestions
          .map((question) {
            final tracePayload = question['trace_payload'];
            if (tracePayload is! String || tracePayload.trim().isEmpty) {
              return '';
            }
            final decoded = jsonDecode(tracePayload);
            if (decoded is! Map) {
              return '';
            }
            return '${decoded['parser_type'] ?? ''}'.trim();
          })
          .where((value) => value.isNotEmpty)
          .toSet();

      expect(parserTypes, isNot(contains('topup_exact_fill')));
    },
  );
}
