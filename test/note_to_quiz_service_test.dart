import 'dart:convert';
import 'dart:io';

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

  int strictCanonicalCountPerType(NoteToQuizResult result) {
    final diagnosticsRaw =
        result.preview.metadata['generation_coverage_diagnostics'];
    if (diagnosticsRaw is! Map) {
      return 0;
    }
    final diagnostics = Map<String, Object?>.from(diagnosticsRaw);
    final count = diagnostics['strict_canonical_count_per_type'];
    if (count is num) {
      return count.toInt();
    }
    return 0;
  }

  Map<String, int> insertedTypeCounts(
    List<Map<String, Object?>> insertedQuestions,
  ) {
    final counts = <String, int>{};
    for (final question in insertedQuestions) {
      final typeId = '${question['question_type'] ?? ''}'.trim();
      if (typeId.isEmpty) {
        continue;
      }
      counts[typeId] = (counts[typeId] ?? 0) + 1;
    }
    return counts;
  }

  String normalizedText(String value) {
    return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  String definitionSnippet(String value) {
    final normalized = normalizedText(value);
    final tokens = normalized.split(' ');
    if (tokens.length <= 4) {
      return normalized;
    }
    return tokens.skip(tokens.length - 4).join(' ');
  }

  List<String> questionOptions(Map<String, Object?> question) {
    return <String>[
          '${question['option_a'] ?? ''}',
          '${question['option_b'] ?? ''}',
          '${question['option_c'] ?? ''}',
          '${question['option_d'] ?? ''}',
        ]
        .map((option) => option.trim())
        .where((option) => option.isNotEmpty)
        .toList(growable: false);
  }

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

    final canonicalCount = strictCanonicalCountPerType(result);
    expect(canonicalCount, greaterThan(0));
    expect(result.questionCount, canonicalCount);
    expect(insertedQuestions.length, result.questionCount);
    final typeCounts = insertedTypeCounts(insertedQuestions);
    expect(typeCounts[QuizType.identification.id], canonicalCount);
    expect(
      insertedQuestions.every(
        (question) =>
            (question['question_text'] as String?)?.trim().isNotEmpty ?? false,
      ),
      isTrue,
    );
  });

  test(
    'merged embedded-image OCR text from document extraction is persisted and used for quiz generation',
    () async {
      final insertedStudyFiles = <Map<String, Object?>>[];
      final insertedNotes = <Map<String, Object?>>[];
      final insertedQuestions = <Map<String, Object?>>[];
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_embedded_doc_ocr',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final sourceFile = File('${tempDir.path}/embedded_text.docx')
        ..writeAsBytesSync(const <int>[0x50, 0x4B, 0x03, 0x04]);

      const mergedSource = '''
Communication - process of sharing information
Feedback - response sent back to the sender
Receiver - person who gets the message
''';

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'extractTextFromFileDetailed':
                return <String, Object?>{
                  'text': mergedSource,
                  'ocr_diagnostics': <String, Object?>{
                    'stage_normal_text_extraction_used': true,
                    'stage_embedded_image_extraction_used': true,
                    'stage_ocr_on_extracted_images_used': true,
                    'stage_merge_digital_and_ocr': true,
                    'images_with_usable_ocr': 1,
                  },
                };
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
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                insertedNotes.add(
                  Map<String, Object?>.from(
                    args['note'] as Map<Object?, Object?>,
                  ),
                );
                return 901;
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
        config: QuizGenerationConfig(
          title: 'Embedded OCR Import',
          filePath: sourceFile.path,
          sourceFileNameOverride: 'embedded_text.docx',
          sourceFileTypeOverride: 'docx',
          difficulty: 'medium',
          quizTypes: const {QuizType.identification},
          questionCountByType: const {QuizType.identification: 3},
        ),
      );

      expect(result.questionCount, greaterThan(0));
      expect(insertedStudyFiles, isNotEmpty);
      expect(insertedNotes, isNotEmpty);
      expect(
        '${insertedStudyFiles.single['extracted_text'] ?? ''}',
        contains('Receiver - person who gets the message'),
      );
      expect(
        '${insertedNotes.single['content'] ?? ''}',
        contains('Receiver - person who gets the message'),
      );
      expect(
        insertedQuestions.any((question) {
          final normalizedQuestion = normalizedText(
            '${question['question_text'] ?? ''}',
          );
          final normalizedOptions = questionOptions(question)
              .map(normalizedText)
              .toList(growable: false);
          return normalizedQuestion.contains('person who gets the message') ||
              normalizedOptions.any((option) => option.contains('receiver'));
        }),
        isTrue,
      );
    },
  );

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

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount);
      expect(insertedQuestions, isNotEmpty);
      final typeCounts = insertedTypeCounts(insertedQuestions);
      expect(typeCounts[QuizType.trueFalse.id], canonicalCount);
      expect(
        insertedQuestions.every(
          (question) =>
              ('${question['question_text'] ?? ''}').trim().isNotEmpty,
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

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount * 2);
      expect(insertedQuestions.length, result.questionCount);
      final typeCounts = insertedTypeCounts(insertedQuestions);
      expect(typeCounts[QuizType.identification.id], canonicalCount);
      expect(typeCounts[QuizType.flashcard.id], canonicalCount);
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

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount * 3);
      expect(insertedQuestions.length, result.questionCount);

      final typeCounts = insertedTypeCounts(insertedQuestions);
      expect(typeCounts[QuizType.identification.id], canonicalCount);
      expect(typeCounts[QuizType.fillInTheBlanks.id], canonicalCount);
      expect(typeCounts[QuizType.flashcard.id], canonicalCount);
    },
  );

  test(
    'keeps count parity across four enabled quiz types when source support is strong',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 515;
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
Cell membrane - controls what enters and leaves the cell
Nucleus - stores DNA instructions
Mitochondria - produce ATP for the cell
Ribosome - synthesizes proteins
Cytoplasm - fluid medium where reactions happen
Golgi apparatus - modifies and packages proteins
Enzyme - biological catalyst that speeds reactions
Diffusion - movement of particles from high to low concentration
Osmosis - movement of water across a semipermeable membrane
Homeostasis - maintenance of internal balance
Neuron - specialized cell that transmits nerve signals
Synapse - junction where neurons communicate
Hormone - chemical messenger in the body
Immune response - defense reaction against pathogens
Photosynthesis - process plants use to make glucose
Respiration - process cells use to release energy
Kinetic energy - energy of motion
Potential energy - stored energy due to position
Momentum - product of mass and velocity
Acceleration - rate of change in velocity
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Four-Type Parity',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {
            QuizType.identification,
            QuizType.multipleChoice,
            QuizType.fillInTheBlanks,
            QuizType.flashcard,
          },
          questionCountByType: {
            QuizType.identification: 6,
            QuizType.multipleChoice: 6,
            QuizType.fillInTheBlanks: 6,
            QuizType.flashcard: 6,
          },
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount * 4);
      expect(insertedQuestions.length, result.questionCount);

      final typeCounts = insertedTypeCounts(insertedQuestions);
      expect(typeCounts[QuizType.identification.id], canonicalCount);
      expect(typeCounts[QuizType.multipleChoice.id], canonicalCount);
      expect(typeCounts[QuizType.fillInTheBlanks.id], canonicalCount);
      expect(typeCounts[QuizType.flashcard.id], canonicalCount);
    },
  );

  test(
    'keeps strict canonical matching count even when requested count is higher',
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

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Matching Shortage',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {QuizType.matching},
          questionCountByType: {QuizType.matching: 10},
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount);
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

  test(
    'records topic coverage tracking and avoids single-topic dominance per requested type',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 808;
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
Cell Biology
Cell membrane - controls what enters and leaves the cell
Nucleus - stores DNA instructions
Mitochondria - produce ATP for the cell
Ribosome - synthesizes proteins

Thermodynamics
First law - energy cannot be created or destroyed
Second law - entropy tends to increase
Specific heat - energy needed to raise one gram by one degree
Enthalpy - total heat content of a system

Kinematics
Velocity - displacement divided by time
Acceleration - change in velocity over time
Momentum - mass multiplied by velocity
Impulse - force multiplied by a time interval
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Topic Tracking Coverage',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {QuizType.identification, QuizType.flashcard},
          questionCountByType: {
            QuizType.identification: 4,
            QuizType.flashcard: 4,
          },
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount * 2);
      expect(insertedQuestions.length, result.questionCount);

      final trackingRaw = result.preview.metadata['topic_coverage_tracking'];
      expect(trackingRaw, isA<Map>());
      final tracking = Map<String, Object?>.from(trackingRaw as Map);
      expect((tracking['detected_topic_count'] as num).toInt(), greaterThan(0));
      expect((tracking['used_topic_count'] as num).toInt(), greaterThan(0));
      expect(
        (tracking['dominant_topic_share'] as num).toDouble(),
        inInclusiveRange(0.0, 1.0),
      );

      final byTypeRaw = tracking['coverage_by_quiz_type'];
      expect(byTypeRaw, isA<Map>());
      final byType = Map<String, Object?>.from(byTypeRaw as Map);
      expect(byType.keys, contains(QuizType.identification.id));
      expect(byType.keys, contains(QuizType.flashcard.id));

      for (final typeId in <String>[
        QuizType.identification.id,
        QuizType.flashcard.id,
      ]) {
        final typeCoverage = Map<String, Object?>.from(byType[typeId] as Map);
        final usedTopicCount = (typeCoverage['used_topic_count'] as num)
            .toInt();
        expect(usedTopicCount, greaterThan(1));
        expect(
          (typeCoverage['dominant_topic_share'] as num).toDouble(),
          inInclusiveRange(0.0, 1.0),
        );
        expect(
          (typeCoverage['dominant_topic_share'] as num).toDouble(),
          lessThan(0.8),
        );
        expect(typeCoverage['uncovered_topic_ids'], isA<List>());

        final topicCounts = Map<String, Object?>.from(
          typeCoverage['question_count_by_topic'] as Map,
        );
        var maxTopicCount = 0;
        for (final value in topicCounts.values) {
          final count = (value as num).toInt();
          if (count > maxTopicCount) {
            maxTopicCount = count;
          }
        }

        // Prevent collapse where one topic consumes every question in a type.
        expect(maxTopicCount, lessThan(canonicalCount));
      }

      final quizTypesCoveredPerTopicRaw =
          tracking['quiz_types_covered_per_topic'];
      expect(quizTypesCoveredPerTopicRaw, isA<Map>());
      final quizTypesCoveredPerTopic = Map<String, Object?>.from(
        quizTypesCoveredPerTopicRaw as Map,
      );
      expect(quizTypesCoveredPerTopic, isNotEmpty);
      for (final entry in quizTypesCoveredPerTopic.entries) {
        expect(entry.key.trim(), isNotEmpty);
        final coveredTypes = (entry.value as List?) ?? const <Object?>[];
        expect(coveredTypes, isA<List>());
      }

      final secondPassRaw =
          result.preview.metadata['topic_coverage_second_pass'];
      expect(secondPassRaw, isA<Map>());
      final secondPass = Map<String, Object?>.from(secondPassRaw as Map);
      expect(secondPass['attempted'], isA<bool>());
      expect(secondPass['improved'], isA<bool>());
      expect(secondPass['before_used_topic_count'], isA<num>());
      expect(secondPass['after_used_topic_count'], isA<num>());
      expect(secondPass['before_uncovered_topic_count'], isA<num>());
      expect(secondPass['after_uncovered_topic_count'], isA<num>());

      final diagnosticsRaw =
          result.preview.metadata['generation_coverage_diagnostics'];
      expect(diagnosticsRaw, isA<Map>());
      final diagnostics = Map<String, Object?>.from(diagnosticsRaw as Map);

      expect(diagnostics['total_detected_topics'], isA<num>());
      expect(diagnostics['total_structured_record_count'], isA<num>());
      expect(diagnostics['total_enabled_structured_record_count'], isA<num>());
      expect(diagnostics['used_structured_record_count'], isA<num>());
      expect(diagnostics['generated_count_per_quiz_type'], isA<Map>());
      expect(diagnostics['records_used_per_quiz_type'], isA<Map>());
      expect(diagnostics['uncovered_topics'], isA<List>());
      expect(diagnostics['uncovered_valid_record_ids'], isA<List>());
      expect(diagnostics['rejected_or_skipped_reason_counts'], isA<Map>());

      final generatedByType = Map<String, Object?>.from(
        diagnostics['generated_count_per_quiz_type'] as Map,
      );
      expect(generatedByType[QuizType.identification.id], isA<num>());
      expect(generatedByType[QuizType.flashcard.id], isA<num>());
    },
  );

  test(
    'suppresses repeated meaning from the same parsed source item during selection',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 878;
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
Cell membrane - controls transport of materials in and out of the cell
Nucleus - stores DNA instructions
Mitochondria - produce ATP for energy
Ribosome - synthesizes proteins
Cytoplasm - fluid where cellular reactions happen
''';

      const sharedParsedItemId = 'manual-shared-cell-membrane';
      final previewGenerator = QuizGeneratorService();
      final basePreview = previewGenerator.buildPreviewSync(
        noteText: source,
        targetCount: 6,
        quizTypes: const {QuizType.identification},
        difficulty: 'medium',
        preserveSourceWording: true,
      );
      final reviewedPreview = basePreview.copyWith(
        metadata: {
          ...basePreview.metadata,
          QuizGeneratorService.previewCandidateOverrideKey: [
            SmartQuizCandidate(
              id: 'manual-cell-1',
              question: 'Which structure controls entry and exit of materials?',
              options: const [
                'Cell membrane',
                'Nucleus',
                'Ribosome',
                'Mitochondria',
              ],
              correctIndex: 0,
              difficulty: 'medium',
              questionTypeId: QuizType.identification.id,
              confidence: 0.96,
              traceability: const QuizSourceTraceModel(
                sourceRaw:
                    'Cell membrane - controls transport of materials in and out of the cell',
                parsedItemId: sharedParsedItemId,
                sourceIndex: 0,
                parserType: 'manual',
                confidenceScore: 0.95,
                metadata: <String, Object?>{
                  'manual_preview_item': true,
                  'source_record_id': sharedParsedItemId,
                },
              ),
              metadata: const <String, Object?>{
                'preview_edited': true,
                'manual_preview_item': true,
              },
            ).toMap(),
            SmartQuizCandidate(
              id: 'manual-cell-2',
              question: 'The cell membrane mainly does which job?',
              options: const [
                'Controls what enters and leaves the cell',
                'Stores genetic material',
                'Builds proteins',
                'Produces ATP',
              ],
              correctIndex: 0,
              difficulty: 'medium',
              questionTypeId: QuizType.identification.id,
              confidence: 0.95,
              traceability: const QuizSourceTraceModel(
                sourceRaw:
                    'Cell membrane - controls transport of materials in and out of the cell',
                parsedItemId: sharedParsedItemId,
                sourceIndex: 0,
                parserType: 'manual',
                confidenceScore: 0.94,
                metadata: <String, Object?>{
                  'manual_preview_item': true,
                  'source_record_id': sharedParsedItemId,
                },
              ),
              metadata: const <String, Object?>{
                'preview_edited': true,
                'manual_preview_item': true,
              },
            ).toMap(),
            SmartQuizCandidate(
              id: 'manual-cell-3',
              question: 'Cell membrane is best described as what?',
              options: const [
                'A selective boundary',
                'A DNA storage center',
                'A protein factory',
                'An energy plant',
              ],
              correctIndex: 0,
              difficulty: 'medium',
              questionTypeId: QuizType.identification.id,
              confidence: 0.94,
              traceability: const QuizSourceTraceModel(
                sourceRaw:
                    'Cell membrane - controls transport of materials in and out of the cell',
                parsedItemId: sharedParsedItemId,
                sourceIndex: 0,
                parserType: 'manual',
                confidenceScore: 0.93,
                metadata: <String, Object?>{
                  'manual_preview_item': true,
                  'source_record_id': sharedParsedItemId,
                },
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
          title: 'Semantic Duplicate Guard',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: const {QuizType.identification},
          questionCountByType: const {QuizType.identification: 4},
          preparedPreview: reviewedPreview,
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount);
      expect(insertedQuestions.length, result.questionCount);
      expect(
        insertedQuestions.any((question) {
          final combined = [
            '${question['question_text'] ?? ''}',
            '${question['option_a'] ?? ''}',
            '${question['option_b'] ?? ''}',
            '${question['option_c'] ?? ''}',
            '${question['option_d'] ?? ''}',
          ].join(' ').toLowerCase();
          return combined.contains('cell membrane');
        }),
        isTrue,
      );

      var sharedParsedItemCount = 0;
      for (final question in insertedQuestions) {
        final tracePayload = question['trace_payload'];
        if (tracePayload is! String || tracePayload.trim().isEmpty) {
          continue;
        }
        final decoded = jsonDecode(tracePayload);
        if (decoded is! Map) {
          continue;
        }
        final parsedItemId = '${decoded['parsed_item_id'] ?? ''}'.trim();
        if (parsedItemId == sharedParsedItemId) {
          sharedParsedItemCount++;
        }
      }

      expect(sharedParsedItemCount, lessThanOrEqualTo(1));

      final diagnostics = Map<String, Object?>.from(
        result.preview.metadata['generation_coverage_diagnostics'] as Map,
      );
      final duplicateByType = Map<String, Object?>.from(
        diagnostics['strict_canonical_duplicate_per_type'] as Map,
      );
      final duplicateIds =
          (duplicateByType[QuizType.identification.id] as List?) ??
          const <Object?>[];
      expect(duplicateIds, isEmpty);
    },
  );

  test(
    'keeps true false output balanced with validated transformed false statements',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 909;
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
    Communication - process of sharing information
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
    Interaction - exchange of ideas between sender and receiver
    Understanding - shared meaning achieved through clear communication
''';

      final preparedPreview = QuizGeneratorService().buildPreviewSync(
        noteText: source,
        targetCount: 8,
        quizTypes: const {QuizType.trueFalse},
        difficulty: 'medium',
        preserveSourceWording: true,
      );

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: QuizGenerationConfig(
          title: 'True False Quality Mix',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: const {QuizType.trueFalse},
          questionCountByType: const {QuizType.trueFalse: 6},
          preparedPreview: preparedPreview,
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThan(0));
      expect(result.questionCount, canonicalCount);
      expect(insertedQuestions.length, result.questionCount);

      String resolvedAnswer(Map<String, Object?> question) {
        final index = (question['correct_option'] as num?)?.toInt() ?? -1;
        final options = <String>[
          '${question['option_a'] ?? ''}',
          '${question['option_b'] ?? ''}',
          '${question['option_c'] ?? ''}',
          '${question['option_d'] ?? ''}',
        ];
        if (index < 0 || index >= options.length) {
          return '';
        }
        return options[index].trim().toLowerCase();
      }

      final trueCount = insertedQuestions
          .where((question) => resolvedAnswer(question) == 'true')
          .length;
      final falseCount = insertedQuestions
          .where((question) => resolvedAnswer(question) == 'false')
          .length;

      expect(trueCount, greaterThan(0));
      expect(falseCount, greaterThan(0));
      final trueShare = trueCount / canonicalCount;
      final falseShare = falseCount / canonicalCount;
      expect(trueShare, inInclusiveRange(0.2, 0.8));
      expect(falseShare, inInclusiveRange(0.2, 0.8));

      final falseQuestions = insertedQuestions
          .where((question) => resolvedAnswer(question) == 'false')
          .toList(growable: false);
      for (final question in falseQuestions) {
        final tracePayload = '${question['trace_payload'] ?? ''}'.trim();
        expect(tracePayload, isNotEmpty);

        final decoded = jsonDecode(tracePayload);
        expect(decoded, isA<Map>());
        final trace = Map<String, Object?>.from(decoded as Map);
        final metadata = Map<String, Object?>.from(
          (trace['metadata'] as Map?) ?? const <Object?, Object?>{},
        );
        expect(metadata['canonical_dataset'], isTrue);
        expect('${metadata['canonical_entry_id'] ?? ''}'.trim(), isNotEmpty);
      }
    },
  );

  test(
    'strict canonical preserves distinct extracted lines with similar terms',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 1301;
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
Entropy - A measure of disorder in a system.
Entropy - A measure of randomness in a system.
Enthalpy - Total heat content of a thermodynamic system.
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Strict Canonical Similar Terms',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {QuizType.identification},
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, 3);
      expect(result.questionCount, canonicalCount);
      expect(insertedQuestions.length, canonicalCount);

      final diagnostics = Map<String, Object?>.from(
        result.preview.metadata['generation_coverage_diagnostics'] as Map,
      );
      final missingByType = Map<String, Object?>.from(
        diagnostics['strict_canonical_missing_per_type'] as Map,
      );
      final missing =
          (missingByType[QuizType.identification.id] as List?) ??
          const <Object?>[];
      expect(missing, isEmpty);
    },
  );

  test(
    'strict canonical 25-item dataset is preserved across all supported quiz types',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 1205;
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
Term 01 - Definition for concept one
Term 02 - Definition for concept two
Term 03 - Definition for concept three
Term 04 - Definition for concept four
Term 05 - Definition for concept five
Term 06 - Definition for concept six
Term 07 - Definition for concept seven
Term 08 - Definition for concept eight
Term 09 - Definition for concept nine
Term 10 - Definition for concept ten
Term 11 - Definition for concept eleven
Term 12 - Definition for concept twelve
Term 13 - Definition for concept thirteen
Term 14 - Definition for concept fourteen
Term 15 - Definition for concept fifteen
Term 16 - Definition for concept sixteen
Term 17 - Definition for concept seventeen
Term 18 - Definition for concept eighteen
Term 19 - Definition for concept nineteen
Term 20 - Definition for concept twenty
Term 21 - Definition for concept twenty one
Term 22 - Definition for concept twenty two
Term 23 - Definition for concept twenty three
Term 24 - Definition for concept twenty four
Term 25 - Definition for concept twenty five
''';

      final selectedTypes = QuizType.values.toSet();
      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: QuizGenerationConfig(
          title: 'Strict Canonical 25',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: selectedTypes,
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, 25);
      expect(result.questionCount, canonicalCount * selectedTypes.length);
      expect(insertedQuestions.length, result.questionCount);

      final typeCounts = insertedTypeCounts(insertedQuestions);
      for (final type in selectedTypes) {
        expect(typeCounts[type.id], canonicalCount);
      }

      final diagnostics = Map<String, Object?>.from(
        result.preview.metadata['generation_coverage_diagnostics'] as Map,
      );
      expect(diagnostics['strict_canonical_empty_question_count'], 0);
      expect(diagnostics['strict_canonical_empty_answer_count'], 0);
      expect(diagnostics['strict_canonical_duplicate_generated_item_count'], 0);
      expect(diagnostics['strict_canonical_validation_passed'], isTrue);

      final missingByType = Map<String, Object?>.from(
        diagnostics['strict_canonical_missing_per_type'] as Map,
      );
      final duplicateByType = Map<String, Object?>.from(
        diagnostics['strict_canonical_duplicate_per_type'] as Map,
      );
      final invalidByType = Map<String, Object?>.from(
        diagnostics['strict_canonical_invalid_per_type'] as Map,
      );
      for (final type in selectedTypes) {
        final missing = (missingByType[type.id] as List?) ?? const <Object?>[];
        final duplicate =
            (duplicateByType[type.id] as List?) ?? const <Object?>[];
        final invalid = (invalidByType[type.id] as List?) ?? const <Object?>[];
        expect(missing, isEmpty);
        expect(duplicate, isEmpty);
        expect(invalid, isEmpty);
      }
    },
  );

  test(
    'strict canonical keeps topic/subtopic labels out while preserving full reviewer coverage',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 1401;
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

      final lines = <String>[
        'Main Topic: Human Anatomy',
        'Subtopic: Skeletal System',
        for (var index = 1; index <= 15; index++)
          'Skeletal Term ${index.toString().padLeft(2, '0')} - Definition for skeletal concept $index',
        'Subtopic: Muscular System',
        for (var index = 16; index <= 30; index++)
          'Muscular Term ${index.toString().padLeft(2, '0')} - Definition for muscular concept $index',
      ];
      final source = lines.join('\n');

      final selectedTypes = QuizType.values.toSet();
      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: QuizGenerationConfig(
          title: 'Hierarchical Reviewer Coverage',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: selectedTypes,
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, 30);
      expect(result.questionCount, canonicalCount * selectedTypes.length);
      expect(insertedQuestions.length, result.questionCount);

      final typeCounts = insertedTypeCounts(insertedQuestions);
      for (final type in selectedTypes) {
        expect(typeCounts[type.id], canonicalCount);
      }
    },
  );

  test(
    'strict canonical backfills grouped list items and direct statements in organized reviewers',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 1402;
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
Main Topic: Communication
Subtopic: Core Concepts
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Elements of Communication:
- Sender
- Receiver
- Message
Noise disrupts message delivery.
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Organized Reviewer Backfill',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {QuizType.identification},
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, greaterThanOrEqualTo(6));
      expect(result.questionCount, canonicalCount);
      expect(insertedQuestions.length, canonicalCount);

      var hasBackfillTrace = false;
      var hasLineDefinitionTrace = false;
      for (final question in insertedQuestions) {
        final tracePayload = '${question['trace_payload'] ?? ''}'.trim();
        if (tracePayload.isEmpty) {
          continue;
        }

        final decoded = jsonDecode(tracePayload);
        if (decoded is! Map) {
          continue;
        }

        final trace = Map<String, Object?>.from(decoded);
        final metadata = Map<String, Object?>.from(
          (trace['metadata'] as Map?) ?? const <Object?, Object?>{},
        );
        final sourceParser = '${metadata['source_parser'] ?? ''}'.trim();
        if (sourceParser == 'line_backfill') {
          hasBackfillTrace = true;
        }
        if (sourceParser == 'line_definition') {
          hasLineDefinitionTrace = true;
        }
      }

      expect(hasBackfillTrace, isTrue);
      expect(hasLineDefinitionTrace, isTrue);
    },
  );

  test(
    'identification generation keeps definition prompt with term-only distractors and exact canonical answer mapping',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 1501;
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
Main Topic: Networking
Subtopic: Routing
Router - Device that forwards packets between different networks
Gateway - Address used to send traffic to other networks
Subnet Mask - Value that separates network and host portions of an IP address
Switch - Device that connects multiple devices within a local network

Subtopic: Security
Firewall - System that filters incoming and outgoing network traffic
Encryption - Method used to protect data by converting it into coded form
Authentication - Process that verifies the identity of a user or system
Authorization - Process that determines which resources an authenticated user can access
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Identification Canonical Mapping',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {QuizType.identification},
          questionCountByType: {QuizType.identification: 8},
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, 8);
      expect(result.questionCount, canonicalCount);
      expect(insertedQuestions.length, canonicalCount);

      const pairs = <String, String>{
        'device that forwards packets between different networks': 'router',
        'address used to send traffic to other networks': 'gateway',
        'value that separates network and host portions of an ip address':
            'subnet mask',
        'device that connects multiple devices within a local network':
            'switch',
        'system that filters incoming and outgoing network traffic': 'firewall',
        'method used to protect data by converting it into coded form':
            'encryption',
        'process that verifies the identity of a user or system':
            'authentication',
        'process that determines which resources an authenticated user can access':
            'authorization',
      };
      const topicByTerm = <String, String>{
        'router': 'routing',
        'gateway': 'routing',
        'subnet mask': 'routing',
        'switch': 'routing',
        'firewall': 'security',
        'encryption': 'security',
        'authentication': 'security',
        'authorization': 'security',
      };
      final termsByTopic = <String, Set<String>>{};
      for (final entry in topicByTerm.entries) {
        termsByTopic.putIfAbsent(entry.value, () => <String>{}).add(entry.key);
      }

      final canonicalTerms = pairs.values.map(normalizedText).toSet();
      final canonicalDefinitions = pairs.keys.map(normalizedText).toSet();

      for (final question in insertedQuestions) {
        expect(
          '${question['question_type'] ?? ''}',
          QuizType.identification.id,
        );

        final options = questionOptions(question);
        expect(options.length, greaterThanOrEqualTo(2));
        final normalizedOptions = options
            .map(normalizedText)
            .toList(growable: false);
        final correctIndex =
            (question['correct_option'] as num?)?.toInt() ?? -1;
        expect(correctIndex, inInclusiveRange(0, normalizedOptions.length - 1));
        final expectedTerm = normalizedOptions[correctIndex];
        final matchedDefinition = pairs.entries
            .firstWhere(
              (entry) => normalizedText(entry.value) == expectedTerm,
              orElse: () => const MapEntry('', ''),
            )
            .key;
        expect(matchedDefinition, isNotEmpty);
        final questionText = normalizedText(
          '${question['question_text'] ?? ''}',
        );

        expect(normalizedOptions.toSet().length, normalizedOptions.length);
        expect(
          normalizedOptions.every(canonicalTerms.contains),
          isTrue,
          reason:
              'question="$questionText" options=$normalizedOptions canonicalTerms=$canonicalTerms',
        );
        expect(
          normalizedOptions.any(canonicalDefinitions.contains),
          isFalse,
          reason:
              'question="$questionText" options=$normalizedOptions canonicalDefinitions=$canonicalDefinitions',
        );

        final expectedOccurrences = normalizedOptions
            .where((value) => value == expectedTerm)
            .length;
        expect(expectedOccurrences, 1);
        expect(questionText, contains(definitionSnippet(matchedDefinition)));
        expect(normalizedOptions[correctIndex], expectedTerm);

        final expectedTopic = topicByTerm[expectedTerm] ?? '';
        final topicTerms = termsByTopic[expectedTopic] ?? const <String>{};
        if (topicTerms.length > 1) {
          final distractors = normalizedOptions
              .where((value) => value != expectedTerm)
              .toList(growable: false);
          final hasSameTopicDistractor = distractors.any(
            (term) => topicByTerm[term] == expectedTopic,
          );
          expect(hasSameTopicDistractor, isTrue);
        }
      }
    },
  );

  test(
    'multiple choice generation keeps clue prompts with term-only distractors and exact canonical answer mapping',
    () async {
      final insertedQuestions = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'insertNote':
                return 1502;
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
Main Topic: Networking
Subtopic: Routing
Router - Device that forwards packets between different networks
Gateway - Address used to send traffic to other networks
Subnet Mask - Value that separates network and host portions of an IP address
Switch - Device that connects multiple devices within a local network

Subtopic: Security
Firewall - System that filters incoming and outgoing network traffic
Encryption - Method used to protect data by converting it into coded form
Authentication - Process that verifies the identity of a user or system
Authorization - Process that determines which resources an authenticated user can access
''';

      final result = await NoteToQuizService().createQuestionsAndSaveWithConfig(
        config: const QuizGenerationConfig(
          title: 'Multiple Choice Canonical Mapping',
          rawNoteText: source,
          difficulty: 'medium',
          quizTypes: {QuizType.multipleChoice},
          questionCountByType: {QuizType.multipleChoice: 8},
        ),
      );

      final canonicalCount = strictCanonicalCountPerType(result);
      expect(canonicalCount, 8);
      expect(result.questionCount, canonicalCount);
      expect(insertedQuestions.length, canonicalCount);

      const pairs = <String, String>{
        'device that forwards packets between different networks': 'router',
        'address used to send traffic to other networks': 'gateway',
        'value that separates network and host portions of an ip address':
            'subnet mask',
        'device that connects multiple devices within a local network':
            'switch',
        'system that filters incoming and outgoing network traffic': 'firewall',
        'method used to protect data by converting it into coded form':
            'encryption',
        'process that verifies the identity of a user or system':
            'authentication',
        'process that determines which resources an authenticated user can access':
            'authorization',
      };
      const topicByTerm = <String, String>{
        'router': 'routing',
        'gateway': 'routing',
        'subnet mask': 'routing',
        'switch': 'routing',
        'firewall': 'security',
        'encryption': 'security',
        'authentication': 'security',
        'authorization': 'security',
      };
      final termsByTopic = <String, Set<String>>{};
      for (final entry in topicByTerm.entries) {
        termsByTopic.putIfAbsent(entry.value, () => <String>{}).add(entry.key);
      }

      final canonicalTerms = pairs.values.map(normalizedText).toSet();
      final canonicalDefinitions = pairs.keys.map(normalizedText).toSet();
      final correctIndices = <int>{};

      for (final question in insertedQuestions) {
        expect(
          '${question['question_type'] ?? ''}',
          QuizType.multipleChoice.id,
        );

        final options = questionOptions(question);
        expect(options.length, 4);
        final normalizedOptions = options
            .map(normalizedText)
            .toList(growable: false);
        final correctIndex =
            (question['correct_option'] as num?)?.toInt() ?? -1;
        expect(correctIndex, inInclusiveRange(0, normalizedOptions.length - 1));
        final expectedTerm = normalizedOptions[correctIndex];
        final matchedDefinition = pairs.entries
            .firstWhere(
              (entry) => normalizedText(entry.value) == expectedTerm,
              orElse: () => const MapEntry('', ''),
            )
            .key;
        expect(matchedDefinition, isNotEmpty);
        final questionText = normalizedText(
          '${question['question_text'] ?? ''}',
        );

        expect(normalizedOptions.toSet().length, normalizedOptions.length);
        expect(
          normalizedOptions.every(canonicalTerms.contains),
          isTrue,
          reason:
              'question="$questionText" options=$normalizedOptions canonicalTerms=$canonicalTerms',
        );
        expect(
          normalizedOptions.any(canonicalDefinitions.contains),
          isFalse,
          reason:
              'question="$questionText" options=$normalizedOptions canonicalDefinitions=$canonicalDefinitions',
        );

        final expectedOccurrences = normalizedOptions
            .where((value) => value == expectedTerm)
            .length;
        expect(expectedOccurrences, 1);
        expect(questionText, contains(definitionSnippet(matchedDefinition)));
        expect(normalizedOptions[correctIndex], expectedTerm);
        correctIndices.add(correctIndex);

        final expectedTopic = topicByTerm[expectedTerm] ?? '';
        final topicTerms = termsByTopic[expectedTopic] ?? const <String>{};
        if (topicTerms.length > 1) {
          final distractors = normalizedOptions
              .where((value) => value != expectedTerm)
              .toList(growable: false);
          final hasSameTopicDistractor = distractors.any(
            (term) => topicByTerm[term] == expectedTopic,
          );
          expect(hasSameTopicDistractor, isTrue);
        }
      }

      expect(correctIndices.length, greaterThan(1));
    },
  );
}
