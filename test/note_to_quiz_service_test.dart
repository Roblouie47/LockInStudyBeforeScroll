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

      expect(result.questionCount, 24);
      expect(insertedQuestions.length, 24);

      final typeCounts = <String, int>{};
      for (final question in insertedQuestions) {
        final typeId = '${question['question_type'] ?? ''}';
        typeCounts[typeId] = (typeCounts[typeId] ?? 0) + 1;
      }

      expect(typeCounts[QuizType.identification.id], 6);
      expect(typeCounts[QuizType.multipleChoice.id], 6);
      expect(typeCounts[QuizType.fillInTheBlanks.id], 6);
      expect(typeCounts[QuizType.flashcard.id], 6);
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

      expect(result.questionCount, 8);
      expect(insertedQuestions.length, 8);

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
        expect(maxTopicCount, lessThan(4));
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

      expect(result.questionCount, 4);
      expect(insertedQuestions.length, 4);
      expect(
        insertedQuestions.any(
          (question) =>
              '${question['question_text'] ?? ''}'.toLowerCase().contains(
                'cell membrane',
              ),
        ),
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

      expect(result.questionCount, 6);
      expect(insertedQuestions.length, 6);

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
      expect((trueCount - falseCount).abs(), lessThanOrEqualTo(2));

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

        expect('${metadata['false_transformation'] ?? ''}'.trim(), isNotEmpty);
        expect(
          ((metadata['false_quality_score'] as num?)?.toDouble() ?? 0.0),
          greaterThanOrEqualTo(0.58),
        );
        expect(
          ((metadata['false_source_overlap_score'] as num?)?.toDouble() ?? 0.0),
          greaterThanOrEqualTo(0.34),
        );
        expect(
          ((metadata['false_changed_token_count'] as num?)?.toInt() ?? 0),
          greaterThanOrEqualTo(1),
        );
        expect(metadata['false_ambiguous'], isNot(true));
        expect(metadata['false_natural'], isTrue);
      }
    },
  );
}
