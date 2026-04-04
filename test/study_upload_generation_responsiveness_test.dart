import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/quiz_action_ad_service.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generation_mode_service.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/smart_quiz_preview_screen.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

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

  testWidgets('generated quiz appears in Upload immediately after generation', (
    tester,
  ) async {
    var nextStudyFileId = 1;
    var nextNoteId = 100;
    final studyFiles = <Map<String, Object?>>[];
    final requestedActions = <QuizAdAction>[];

    Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
      return {
        'id': (raw['id'] as num?)?.toInt(),
        'file_name': '${raw['file_name'] ?? ''}',
        'file_type': '${raw['file_type'] ?? 'text'}',
        'extracted_text': '${raw['extracted_text'] ?? ''}',
        'extracted_images': raw['extracted_images'] ?? const <Object?>[],
        'created_at':
            '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
      };
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              final sorted = List<Map<String, Object?>>.from(studyFiles)
                ..sort(
                  (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                    (left['id'] as int?) ?? 0,
                  ),
                );
              return sorted;
            case 'insertStudyFile':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final rawStudyFile = Map<Object?, Object?>.from(
                args['studyFile'] as Map<Object?, Object?>,
              );
              final normalized = normalizeStudyFile(rawStudyFile);
              final fileName = (normalized['file_name'] as String)
                  .trim()
                  .toLowerCase();
              final existingIndex = studyFiles.indexWhere(
                (entry) =>
                    (entry['file_name'] as String).trim().toLowerCase() ==
                    fileName,
              );
              if (existingIndex >= 0) {
                final existingId =
                    (studyFiles[existingIndex]['id'] as int?) ?? 0;
                studyFiles[existingIndex] = {
                  ...studyFiles[existingIndex],
                  ...normalized,
                  'id': existingId,
                };
                return existingId;
              }
              final assignedId = nextStudyFileId++;
              studyFiles.add({...normalized, 'id': assignedId});
              return assignedId;
            case 'insertNote':
              return nextNoteId++;
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'insertQuestions':
              return null;
            case 'getStudyStatsRange':
              return <Map<String, Object?>>[];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'getQuestions':
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async {
            requestedActions.add(action);
            return true;
          },
        ),
      ),
    );

    await tester.pumpAndSettle();

    final createButtons = tester
        .widgetList<FilledButton>(
          find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
        )
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(createButtons, isNotEmpty);
    createButtons.first.onPressed!.call();
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Study file title'),
      'Instant Upload Quiz',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('True/False'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, '''
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Noise disrupts message delivery.
''');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Review structure'));
    await tester.pumpAndSettle();

    expect(find.text('Use these quiz items'), findsOneWidget);
    final useItemsFinder = find.text('Use these quiz items').hitTestable();
    expect(useItemsFinder, findsOneWidget);
    await tester.tap(useItemsFinder);
    await tester.pumpAndSettle();

    final generateFinder = find.widgetWithText(
      FilledButton,
      'Watch ad to generate',
    );
    expect(generateFinder, findsOneWidget);
    final generateButton = tester.widget<FilledButton>(generateFinder);
    expect(generateButton.onPressed, isNotNull);
    await tester.tap(generateFinder);
    await tester.pump();
    await tester.pumpAndSettle();

    final successTitleFinder = find.text('Quiz created successfully.');
    if (successTitleFinder.evaluate().isNotEmpty) {
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
    }

    // Upload should reflect the generated quiz source immediately after generation.
    final generatedFileFinder = find.text('Instant Upload Quiz.txt');
    var appeared = generatedFileFinder.evaluate().isNotEmpty;
    for (var i = 0; i < 8 && !appeared; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      appeared = generatedFileFinder.evaluate().isNotEmpty;
    }
    expect(appeared, isTrue);
    expect(find.text('Instant Upload Quiz.txt'), findsOneWidget);
    expect(find.text('Start Quiz'), findsNothing);
    expect(
      requestedActions,
      containsAllInOrder(<QuizAdAction>[
        QuizAdAction.createQuiz,
        QuizAdAction.generateQuiz,
      ]),
    );
  });

  testWidgets(
    'generated quiz stays visible immediately even when study-file refresh is briefly stale',
    (tester) async {
      var nextStudyFileId = 1;
      var nextNoteId = 100;
      var staleStudyFileReadsRemaining = 0;
      final studyFiles = <Map<String, Object?>>[];

      Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
        return {
          'id': (raw['id'] as num?)?.toInt(),
          'file_name': '${raw['file_name'] ?? ''}',
          'file_type': '${raw['file_type'] ?? 'text'}',
          'extracted_text': '${raw['extracted_text'] ?? ''}',
          'extracted_images': raw['extracted_images'] ?? const <Object?>[],
          'created_at':
              '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
        };
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                if (staleStudyFileReadsRemaining > 0) {
                  staleStudyFileReadsRemaining -= 1;
                  return <Map<String, Object?>>[];
                }
                final sorted = List<Map<String, Object?>>.from(studyFiles)
                  ..sort(
                    (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                      (left['id'] as int?) ?? 0,
                    ),
                  );
                return sorted;
              case 'insertStudyFile':
                final args = Map<Object?, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final rawStudyFile = Map<Object?, Object?>.from(
                  args['studyFile'] as Map<Object?, Object?>,
                );
                final normalized = normalizeStudyFile(rawStudyFile);
                final fileName = (normalized['file_name'] as String)
                    .trim()
                    .toLowerCase();
                final existingIndex = studyFiles.indexWhere(
                  (entry) =>
                      (entry['file_name'] as String).trim().toLowerCase() ==
                      fileName,
                );
                if (existingIndex >= 0) {
                  final existingId =
                      (studyFiles[existingIndex]['id'] as int?) ?? 0;
                  studyFiles[existingIndex] = {
                    ...studyFiles[existingIndex],
                    ...normalized,
                    'id': existingId,
                  };
                  staleStudyFileReadsRemaining = 2;
                  return existingId;
                }
                final assignedId = nextStudyFileId++;
                studyFiles.add({...normalized, 'id': assignedId});
                staleStudyFileReadsRemaining = 2;
                return assignedId;
              case 'insertNote':
                return nextNoteId++;
              case 'getNotes':
                return <Map<String, Object?>>[];
              case 'insertQuestions':
                return null;
              case 'getStudyStatsRange':
                return <Map<String, Object?>>[];
              case 'getLockedApps':
                return <Map<String, Object?>>[];
              case 'getQuestions':
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async => true,
          ),
        ),
      );

      await tester.pumpAndSettle();

      final createButtons = tester
          .widgetList<FilledButton>(
            find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
          )
          .where((button) => button.onPressed != null)
          .toList(growable: false);
      expect(createButtons, isNotEmpty);
      createButtons.first.onPressed!.call();
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Study file title'),
        'Lag Proof Upload Quiz',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('True/False'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Next'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, '''
Communication improves teamwork.
Feedback helps the speaker adjust the message.
Noise disrupts message delivery.
''');
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Review structure'));
      await tester.pumpAndSettle();

      expect(find.text('Use these quiz items'), findsOneWidget);
      final staleUseItemsFinder = find.text(
        'Use these quiz items',
      ).hitTestable();
      expect(staleUseItemsFinder, findsOneWidget);
      await tester.tap(staleUseItemsFinder);
      await tester.pumpAndSettle();

      final generateFinder = find.widgetWithText(
        FilledButton,
        'Watch ad to generate',
      );
      expect(generateFinder, findsOneWidget);
      await tester.tap(generateFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      final successTitleFinder = find.text('Quiz created successfully.');
      if (successTitleFinder.evaluate().isNotEmpty) {
        await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
        await tester.pumpAndSettle();
      }

      expect(find.text('Lag Proof Upload Quiz.txt'), findsOneWidget);
    },
  );

  testWidgets('edited Review Preview draft persists when reopened', (
    tester,
  ) async {
    var nextStudyFileId = 1;
    var nextNoteId = 100;
    final studyFiles = <Map<String, Object?>>[];
    const editedQuestion = 'Who receives the message in communication?';

    Map<String, Object?> normalizeStudyFile(Map<Object?, Object?> raw) {
      return {
        'id': (raw['id'] as num?)?.toInt(),
        'file_name': '${raw['file_name'] ?? ''}',
        'file_type': '${raw['file_type'] ?? 'text'}',
        'extracted_text': '${raw['extracted_text'] ?? ''}',
        'extracted_images': raw['extracted_images'] ?? const <Object?>[],
        'created_at':
            '${raw['created_at'] ?? DateTime.now().toIso8601String()}',
      };
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              final sorted = List<Map<String, Object?>>.from(studyFiles)
                ..sort(
                  (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                    (left['id'] as int?) ?? 0,
                  ),
                );
              return sorted;
            case 'insertStudyFile':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final rawStudyFile = Map<Object?, Object?>.from(
                args['studyFile'] as Map<Object?, Object?>,
              );
              final normalized = normalizeStudyFile(rawStudyFile);
              final fileName = (normalized['file_name'] as String)
                  .trim()
                  .toLowerCase();
              final existingIndex = studyFiles.indexWhere(
                (entry) =>
                    (entry['file_name'] as String).trim().toLowerCase() ==
                    fileName,
              );
              if (existingIndex >= 0) {
                final existingId =
                    (studyFiles[existingIndex]['id'] as int?) ?? 0;
                studyFiles[existingIndex] = {
                  ...studyFiles[existingIndex],
                  ...normalized,
                  'id': existingId,
                };
                return existingId;
              }
              final assignedId = nextStudyFileId++;
              studyFiles.add({...normalized, 'id': assignedId});
              return assignedId;
            case 'insertNote':
              return nextNoteId++;
            case 'getNotes':
              return <Map<String, Object?>>[];
            case 'insertQuestions':
              return null;
            case 'getStudyStatsRange':
              return <Map<String, Object?>>[];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'getQuestions':
            case 'getQuestionsBySourceFile':
              return <Map<String, Object?>>[];
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      MaterialApp(
        home: StudyUploadScreen(
          internetCheckOverride: () async => const QuizInternetConnectionStatus(
            isOnline: true,
            checkFailed: false,
          ),
          quizActionAccessOverride: (action) async => true,
        ),
      ),
    );

    await tester.pumpAndSettle();

    final createButtons = tester
        .widgetList<FilledButton>(
          find.widgetWithText(FilledButton, 'Watch Ad to Create Quiz'),
        )
        .where((button) => button.onPressed != null)
        .toList(growable: false);
    expect(createButtons, isNotEmpty);
    createButtons.first.onPressed!.call();
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Study file title'),
      'Edited Review Quiz',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Identification'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, '''
  Sender - source of the message
  Receiver - person who gets the message
  Feedback - response to the message
''');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Review structure'));
    await tester.pumpAndSettle();

    final editButtons = tester
        .widgetList<IconButton>(find.byType(IconButton))
        .where(
          (button) =>
              button.tooltip == 'Edit quiz item' && button.onPressed != null,
        )
        .toList(growable: false);
    expect(editButtons, isNotEmpty);
    editButtons.first.onPressed!.call();
    await tester.pumpAndSettle();

    final editSheetFinder = find.byType(BottomSheet);
    expect(editSheetFinder, findsOneWidget);

    final questionField = find.descendant(
      of: editSheetFinder,
      matching: find.widgetWithText(TextField, 'Question'),
    );
    final statementField = find.descendant(
      of: editSheetFinder,
      matching: find.widgetWithText(TextField, 'Statement'),
    );
    if (questionField.evaluate().isNotEmpty) {
      await tester.enterText(questionField, editedQuestion);
    } else if (statementField.evaluate().isNotEmpty) {
      await tester.enterText(statementField, editedQuestion);
    }

    final acceptedAnswersField = find.descendant(
      of: editSheetFinder,
      matching: find.widgetWithText(TextField, 'Accepted answers'),
    );
    if (acceptedAnswersField.evaluate().isNotEmpty) {
      if (questionField.evaluate().isNotEmpty) {
        await tester.enterText(questionField, '$editedQuestion _____');
      }
      await tester.enterText(acceptedAnswersField, 'receiver');
    }

    final referenceAnswerField = find.descendant(
      of: editSheetFinder,
      matching: find.widgetWithText(TextField, 'Reference answer'),
    );
    if (referenceAnswerField.evaluate().isNotEmpty) {
      await tester.enterText(
        referenceAnswerField,
        'The receiver gets the message from the sender.',
      );
    }

    final frontField = find.descendant(
      of: editSheetFinder,
      matching: find.widgetWithText(TextField, 'Front'),
    );
    if (frontField.evaluate().isNotEmpty) {
      await tester.enterText(frontField, editedQuestion);
    }

    final backField = find.descendant(
      of: editSheetFinder,
      matching: find.widgetWithText(TextField, 'Back'),
    );
    if (backField.evaluate().isNotEmpty) {
      await tester.enterText(backField, 'Receiver');
    }

    for (final entry in <String, String>{
      'Choice A': 'Sender',
      'Choice B': 'Receiver',
      'Choice C': 'Message',
      'Choice D': 'Feedback',
    }.entries) {
      final choiceField = find.descendant(
        of: editSheetFinder,
        matching: find.widgetWithText(TextField, entry.key),
      );
      if (choiceField.evaluate().isNotEmpty) {
        await tester.enterText(choiceField, entry.value);
      }
    }

    for (var pairIndex = 1; pairIndex <= 3; pairIndex++) {
      final leftField = find.descendant(
        of: editSheetFinder,
        matching: find.widgetWithText(TextField, 'Left $pairIndex'),
      );
      final rightField = find.descendant(
        of: editSheetFinder,
        matching: find.widgetWithText(TextField, 'Right $pairIndex'),
      );
      if (leftField.evaluate().isNotEmpty) {
        await tester.enterText(leftField, 'Left $pairIndex');
      }
      if (rightField.evaluate().isNotEmpty) {
        await tester.enterText(rightField, 'Right $pairIndex');
      }
    }

    final checkboxFinders = find.descendant(
      of: editSheetFinder,
      matching: find.byType(Checkbox),
    );
    if (checkboxFinders.evaluate().isNotEmpty) {
      var selectedCount = 0;
      final checkboxCount = checkboxFinders.evaluate().length;
      for (var index = 0; index < checkboxCount; index++) {
        final checkbox = tester.widget<Checkbox>(checkboxFinders.at(index));
        if (checkbox.value == true) {
          selectedCount += 1;
        }
      }
      for (var index = 0; index < checkboxCount && selectedCount < 2; index++) {
        final checkbox = tester.widget<Checkbox>(checkboxFinders.at(index));
        if (checkbox.value == true) {
          continue;
        }
        await tester.tap(checkboxFinders.at(index));
        await tester.pumpAndSettle();
        selectedCount += 1;
      }
    }

    final dialogTextFields = find.descendant(
      of: editSheetFinder,
      matching: find.byType(TextField),
    );
    final dialogFieldCount = dialogTextFields.evaluate().length;
    for (var index = 0; index < dialogFieldCount; index++) {
      final fieldFinder = dialogTextFields.at(index);
      final field = tester.widget<TextField>(fieldFinder);
      final currentValue = field.controller?.text.trim() ?? '';
      if (currentValue.isNotEmpty) {
        continue;
      }
      await tester.enterText(fieldFinder, 'Edited value ${index + 1}');
    }

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final saveChangesFinder = find.descendant(
      of: editSheetFinder,
      matching: find.widgetWithText(FilledButton, 'Save changes'),
    );
    expect(saveChangesFinder, findsOneWidget);
    await tester.ensureVisible(saveChangesFinder);
    await tester.tap(saveChangesFinder);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Save changes'), findsNothing);

    expect(find.byType(SmartQuizPreviewScreen), findsOneWidget);
    final firstUseItemsIconFinder = find
        .byIcon(Icons.check_circle_outline_rounded)
        .hitTestable();
    expect(firstUseItemsIconFinder, findsOneWidget);
    await tester.tap(firstUseItemsIconFinder);
    await tester.pumpAndSettle();

    final reviewAgainFinder = find.widgetWithText(
      OutlinedButton,
      'Review structure again',
    );
    expect(reviewAgainFinder, findsOneWidget);
    final reviewAgainButton = tester.widget<OutlinedButton>(reviewAgainFinder);
    expect(reviewAgainButton.onPressed, isNotNull);
    reviewAgainButton.onPressed!.call();
    await tester.pumpAndSettle();

    expect(find.textContaining('Who receives the message'), findsWidgets);

    expect(find.byType(SmartQuizPreviewScreen), findsOneWidget);
    final secondUseItemsIconFinder = find
        .byIcon(Icons.check_circle_outline_rounded)
        .hitTestable();
    expect(secondUseItemsIconFinder, findsOneWidget);
    await tester.tap(secondUseItemsIconFinder);
    await tester.pumpAndSettle();

    final generateFinder = find.widgetWithText(
      FilledButton,
      'Watch ad to generate',
    );
    expect(generateFinder, findsOneWidget);
    final generateButton = tester.widget<FilledButton>(generateFinder);
    expect(generateButton.onPressed, isNotNull);
  });

  testWidgets(
    'Source file quiz sets search filters in real time and keeps actions visible',
    (tester) async {
      final studyFiles = <Map<String, Object?>>[
        {
          'id': 3,
          'file_name': 'Biology_Chapter_1.pdf',
          'file_type': 'pdf',
          'extracted_text': 'Cells are the basic unit of life.',
          'extracted_images': const <Object?>[],
          'created_at': DateTime(2026, 3, 20).toIso8601String(),
        },
        {
          'id': 2,
          'file_name': 'Communication_Basics.txt',
          'file_type': 'txt',
          'extracted_text': 'Sender and receiver are key communication roles.',
          'extracted_images': const <Object?>[],
          'created_at': DateTime(2026, 3, 19).toIso8601String(),
        },
        {
          'id': 1,
          'file_name': 'Chemistry Notes.docx',
          'file_type': 'docx',
          'extracted_text': 'Atoms and molecules define matter.',
          'extracted_images': const <Object?>[],
          'created_at': DateTime(2026, 3, 18).toIso8601String(),
        },
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                final sorted = List<Map<String, Object?>>.from(studyFiles)
                  ..sort(
                    (left, right) => ((right['id'] as int?) ?? 0).compareTo(
                      (left['id'] as int?) ?? 0,
                    ),
                  );
                return sorted;
              case 'getNotes':
              case 'getStudyStatsRange':
              case 'getLockedApps':
              case 'getQuestions':
              case 'getQuestionsBySourceFile':
                return <Map<String, Object?>>[];
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: StudyUploadScreen(
            internetCheckOverride: () async =>
                const QuizInternetConnectionStatus(
                  isOnline: true,
                  checkFailed: false,
                ),
            quizActionAccessOverride: (action) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final searchField = find.byKey(
        const ValueKey<String>('source-file-search-input'),
      );
      expect(searchField, findsOneWidget);

      expect(find.text('Biology_Chapter_1.pdf'), findsOneWidget);
      expect(find.textContaining('Showing 3 quiz sets'), findsOneWidget);

      await tester.enterText(searchField, 'biology');
      await tester.pumpAndSettle();

      expect(find.text('Showing 1 of 3 quiz sets'), findsOneWidget);
      expect(find.text('Biology_Chapter_1.pdf'), findsOneWidget);
      expect(find.text('Communication_Basics.txt'), findsNothing);

      await tester.enterText(searchField, 'communication basics');
      await tester.pumpAndSettle();

      expect(find.text('Showing 1 of 3 quiz sets'), findsOneWidget);
      expect(find.text('Communication_Basics.txt'), findsOneWidget);
      expect(find.text('Biology_Chapter_1.pdf'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      expect(find.text('Showing 3 quiz sets'), findsOneWidget);
      expect(find.text('Biology_Chapter_1.pdf'), findsOneWidget);
      expect(find.text('Communication_Basics.txt'), findsOneWidget);

      expect(find.widgetWithText(OutlinedButton, 'Manage'), findsWidgets);
      expect(find.byTooltip('Remove source quiz set'), findsWidgets);
    },
  );
}
