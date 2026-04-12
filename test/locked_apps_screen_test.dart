import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/db/database_helper.dart';
import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/services/locked_app_quiz_service.dart';
import 'package:lockin_study_before_scroll/core/services/sync_queue_service.dart';
import 'package:lockin_study_before_scroll/features/locked_apps/presentation/locked_apps_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

  Future<void> expectNoOverflow(WidgetTester tester) async {
    await tester.pump();
    final exception = tester.takeException();
    if (exception == null) {
      return;
    }
    expect(
      exception.toString(),
      isNot(contains('overflowed')),
      reason: exception.toString(),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await SyncQueueService.instance.clearQueueForTesting();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('Locked Apps screen removes the header reload button', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
              ];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'syncLockedApps':
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Locked apps manager'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.byTooltip('Refresh installed apps'), findsNothing);
  });

  testWidgets('Locked Apps supports pull-to-refresh and reloads app data', (
    tester,
  ) async {
    var launchableAppsCalls = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              launchableAppsCalls += 1;
              if (launchableAppsCalls > 1) {
                await Future<void>.delayed(const Duration(milliseconds: 120));
              }
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
              ];
            case 'getLockedApps':
              return <Map<String, Object?>>[];
            case 'syncLockedApps':
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    expect(launchableAppsCalls, 1);
    expect(find.text('Alpha'), findsOneWidget);

    final listFinder = find.byType(ListView).first;
    await tester.fling(listFinder, const Offset(0, 450), 1200);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(launchableAppsCalls, greaterThanOrEqualTo(2));
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('Locked and Available filters are clickable and accurate', (
    tester,
  ) async {
    final lockedRows = <Map<String, Object?>>[
      <String, Object?>{
        'id': 1,
        'package_name': 'com.example.alpha',
        'app_name': 'Alpha',
        'is_locked': 1,
        'temporary_unlock_until': null,
      },
    ];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
                <String, Object?>{
                  'package_name': 'com.example.beta',
                  'app_name': 'Beta',
                },
                <String, Object?>{
                  'package_name': 'com.example.gamma',
                  'app_name': 'Gamma',
                },
              ];
            case 'getLockedApps':
              return List<Map<String, Object?>>.from(lockedRows);
            case 'syncLockedApps':
              return null;
            case 'upsertLockedApp':
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final lockedApp = Map<Object?, Object?>.from(
                args['lockedApp'] as Map<Object?, Object?>,
              );
              final packageName = '${lockedApp['package_name'] ?? ''}';
              final appName = '${lockedApp['app_name'] ?? packageName}';
              final isLocked =
                  ((lockedApp['is_locked'] as num?)?.toInt() ?? 0) == 1;

              lockedRows.removeWhere(
                (row) => '${row['package_name'] ?? ''}' == packageName,
              );
              if (isLocked) {
                lockedRows.add(<String, Object?>{
                  'id': lockedRows.length + 1,
                  'package_name': packageName,
                  'app_name': appName,
                  'is_locked': 1,
                  'temporary_unlock_until': null,
                });
              }
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    final allFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-all'),
    );
    final lockedFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-locked'),
    );
    final availableFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-available'),
    );

    expect(allFilter, findsOneWidget);
    expect(lockedFilter, findsOneWidget);
    expect(availableFilter, findsOneWidget);
    expect(find.text('All (3)'), findsOneWidget);
    expect(find.text('Locked (1)'), findsOneWidget);
    expect(find.text('Available (2)'), findsOneWidget);

    ChoiceChip chipFromFilter(Finder filterFinder) {
      final chipFinder = find.descendant(
        of: filterFinder,
        matching: find.byType(ChoiceChip),
      );
      return tester.widget<ChoiceChip>(chipFinder);
    }

    expect(chipFromFilter(allFilter).selected, isTrue);
    expect(chipFromFilter(lockedFilter).selected, isFalse);
    expect(chipFromFilter(availableFilter).selected, isFalse);

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await tester.tap(lockedFilter);
    await tester.pump();

    expect(chipFromFilter(lockedFilter).selected, isTrue);
    expect(chipFromFilter(availableFilter).selected, isFalse);

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    expect(find.text('Gamma'), findsNothing);

    await tester.tap(availableFilter);
    await tester.pump();

    expect(chipFromFilter(availableFilter).selected, isTrue);
    expect(chipFromFilter(lockedFilter).selected, isFalse);

    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);

    await SyncQueueService.instance.clearQueueForTesting();
  });

  testWidgets('locking still works while Available filter is active', (
    tester,
  ) async {
    final lockedRows = <Map<String, Object?>>[
      <String, Object?>{
        'id': 1,
        'package_name': 'com.example.alpha',
        'app_name': 'Alpha',
        'is_locked': 1,
        'temporary_unlock_until': null,
      },
    ];
    var upsertCalls = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getStudyFiles':
              return <Map<String, Object?>>[];
            case 'getLaunchableApps':
              return <Map<String, Object?>>[
                <String, Object?>{
                  'package_name': 'com.example.alpha',
                  'app_name': 'Alpha',
                },
                <String, Object?>{
                  'package_name': 'com.example.beta',
                  'app_name': 'Beta',
                },
              ];
            case 'getLockedApps':
              return List<Map<String, Object?>>.from(lockedRows);
            case 'syncLockedApps':
              return null;
            case 'upsertLockedApp':
              upsertCalls += 1;
              final args = Map<Object?, Object?>.from(
                call.arguments as Map<Object?, Object?>,
              );
              final lockedApp = Map<Object?, Object?>.from(
                args['lockedApp'] as Map<Object?, Object?>,
              );
              final packageName = '${lockedApp['package_name'] ?? ''}';
              final appName = '${lockedApp['app_name'] ?? packageName}';
              final isLocked =
                  ((lockedApp['is_locked'] as num?)?.toInt() ?? 0) == 1;

              lockedRows.removeWhere(
                (row) => '${row['package_name'] ?? ''}' == packageName,
              );
              if (isLocked) {
                lockedRows.add(<String, Object?>{
                  'id': lockedRows.length + 1,
                  'package_name': packageName,
                  'app_name': appName,
                  'is_locked': 1,
                  'temporary_unlock_until': null,
                });
              }
              return null;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
    );
    await tester.pumpAndSettle();

    final availableFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-available'),
    );
    await tester.tap(availableFilter);
    await tester.pumpAndSettle();

    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);

    final betaSwitch = find.byType(Switch);
    expect(betaSwitch, findsOneWidget);

    await tester.tap(betaSwitch);
    await tester.pumpAndSettle();

    expect(upsertCalls, 1);
    expect(find.text('Beta'), findsNothing);

    final lockedFilter = find.byKey(
      const ValueKey<String>('locked-apps-filter-locked'),
    );
    await tester.tap(lockedFilter);
    await tester.pumpAndSettle();

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await SyncQueueService.instance.clearQueueForTesting();
  });

  testWidgets(
    'Locked Quiz Settings quantity buttons support tap and hold stepping',
    (tester) async {
      const sourceFileName = 'locked-quiz-settings-quantity-test.txt';
      final questionRows = <Map<String, Object?>>[
        <String, Object?>{
          'id': 1,
          'note_id': 1,
          'question_text': 'True or False: The cell is the basic unit of life.',
          'option_a': 'True',
          'option_b': 'False',
          'option_c': '',
          'option_d': '',
          'correct_option': 0,
          'difficulty': 'medium',
          'source_file': sourceFileName,
          'trace_payload': null,
          'question_type': 'true_false',
          'answer_payload': null,
        },
        <String, Object?>{
          'id': 2,
          'note_id': 1,
          'question_text': 'True or False: Mitochondria produce ATP.',
          'option_a': 'True',
          'option_b': 'False',
          'option_c': '',
          'option_d': '',
          'correct_option': 0,
          'difficulty': 'medium',
          'source_file': sourceFileName,
          'trace_payload': null,
          'question_type': 'true_false',
          'answer_payload': null,
        },
        <String, Object?>{
          'id': 3,
          'note_id': 1,
          'question_text': 'True or False: Ribosomes store DNA.',
          'option_a': 'True',
          'option_b': 'False',
          'option_c': '',
          'option_d': '',
          'correct_option': 1,
          'difficulty': 'medium',
          'source_file': sourceFileName,
          'trace_payload': null,
          'question_type': 'true_false',
          'answer_payload': null,
        },
        <String, Object?>{
          'id': 4,
          'note_id': 1,
          'question_text':
              'True or False: The nucleus contains genetic material.',
          'option_a': 'True',
          'option_b': 'False',
          'option_c': '',
          'option_d': '',
          'correct_option': 0,
          'difficulty': 'medium',
          'source_file': sourceFileName,
          'trace_payload': null,
          'question_type': 'true_false',
          'answer_payload': null,
        },
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'file_name': sourceFileName,
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                ];
              case 'getLaunchableApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                  },
                ];
              case 'getLockedApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                    'is_locked': 1,
                    'temporary_unlock_until': null,
                  },
                ];
              case 'getQuestionsBySourceFile':
                final args = Map<Object?, Object?>.from(
                  (call.arguments as Map<Object?, Object?>?) ??
                      <Object?, Object?>{},
                );
                final requestedSource = '${args['sourceFile'] ?? ''}';
                if (requestedSource == sourceFileName) {
                  return questionRows;
                }
                return <Map<String, Object?>>[];
              case 'syncLockedApps':
              case 'upsertLockedApp':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
      );
      await tester.pumpAndSettle();

      final editButton = find.widgetWithText(OutlinedButton, 'Edit');
      await tester.ensureVisible(editButton);
      await tester.tap(editButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      final increaseButton = find.widgetWithIcon(IconButton, Icons.add_rounded);
      final decreaseButton = find.widgetWithIcon(
        IconButton,
        Icons.remove_rounded,
      );

      Future<void> pumpHeldLongPress() async {
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(increaseButton, findsOneWidget);
      expect(decreaseButton, findsOneWidget);
      expect(find.text('1 of 4 items'), findsOneWidget);

      await tester.tap(increaseButton);
      await tester.pumpAndSettle();
      expect(find.text('2 of 4 items'), findsOneWidget);

      await tester.tap(decreaseButton);
      await tester.pumpAndSettle();
      expect(find.text('1 of 4 items'), findsOneWidget);

      final increaseGesture = await tester.startGesture(
        tester.getCenter(increaseButton),
      );
      await pumpHeldLongPress();
      expect(find.text('4 of 4 items'), findsOneWidget);

      await increaseGesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('4 of 4 items'), findsOneWidget);

      final decreaseGesture = await tester.startGesture(
        tester.getCenter(decreaseButton),
      );
      await pumpHeldLongPress();
      expect(find.text('1 of 4 items'), findsOneWidget);

      await decreaseGesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('1 of 4 items'), findsOneWidget);
    },
  );

  testWidgets(
    'Lock Quiz Settings refreshes source file quiz sets when a new quiz is created while the sheet is open',
    (tester) async {
      final studyFiles = <Map<String, Object?>>[];
      final questionRowsBySource = <String, List<Map<String, Object?>>>{};

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return List<Map<String, Object?>>.from(studyFiles);
              case 'insertStudyFile':
                final args = Map<Object?, Object?>.from(
                  (call.arguments as Map<Object?, Object?>?) ??
                      <Object?, Object?>{},
                );
                final rawStudyFile = Map<Object?, Object?>.from(
                  (args['studyFile'] as Map<Object?, Object?>?) ??
                      <Object?, Object?>{},
                );
                final normalizedStudyFile = <String, Object?>{
                  for (final entry in rawStudyFile.entries)
                    '${entry.key}': entry.value,
                };
                final fileName = '${normalizedStudyFile['file_name'] ?? ''}';
                final existingIndex = studyFiles.indexWhere(
                  (row) => '${row['file_name'] ?? ''}' == fileName,
                );
                final assignedId = existingIndex >= 0
                    ? ((studyFiles[existingIndex]['id'] as num?)?.toInt() ?? 0)
                    : (studyFiles.length + 1);
                final stored = <String, Object?>{
                  ...normalizedStudyFile,
                  'id': assignedId,
                  'created_at':
                      normalizedStudyFile['created_at'] ??
                      DateTime(2026, 1, 1).toIso8601String(),
                };
                if (existingIndex >= 0) {
                  studyFiles[existingIndex] = stored;
                } else {
                  studyFiles.add(stored);
                }
                return assignedId;
              case 'insertQuestions':
                final args = Map<Object?, Object?>.from(
                  (call.arguments as Map<Object?, Object?>?) ??
                      <Object?, Object?>{},
                );
                final rawQuestions =
                    (args['questions'] as List<dynamic>? ?? const <dynamic>[])
                        .whereType<Map>()
                        .map(
                          (question) => <String, Object?>{
                            for (final entry in question.entries)
                              '${entry.key}': entry.value,
                          },
                        );
                for (final question in rawQuestions) {
                  final sourceFile = '${question['source_file'] ?? ''}'.trim();
                  if (sourceFile.isEmpty) {
                    continue;
                  }
                  questionRowsBySource
                      .putIfAbsent(sourceFile, () => <Map<String, Object?>>[])
                      .add(question);
                }
                return null;
              case 'getQuestionsBySourceFile':
                final args = Map<Object?, Object?>.from(
                  (call.arguments as Map<Object?, Object?>?) ??
                      <Object?, Object?>{},
                );
                final sourceFile = '${args['sourceFile'] ?? ''}'.trim();
                return List<Map<String, Object?>>.from(
                  questionRowsBySource[sourceFile] ??
                      const <Map<String, Object?>>[],
                );
              case 'getLaunchableApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                  },
                ];
              case 'getLockedApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                    'is_locked': 1,
                    'temporary_unlock_until': null,
                  },
                ];
              case 'syncLockedApps':
              case 'upsertLockedApp':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
      );
      await tester.pumpAndSettle();

      final editButton = find.widgetWithText(OutlinedButton, 'Edit');
      await tester.ensureVisible(editButton);
      await tester.tap(editButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'No source file quiz sets are available yet. Create a quiz set in Upload first.',
        ),
        findsOneWidget,
      );

      const sourceFileName = 'biology quiz set.txt';
      await DatabaseHelper.instance.insertStudyFile(
        StudyFileModel(
          fileName: sourceFileName,
          fileType: 'txt',
          extractedText: 'Biology reviewer',
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await DatabaseHelper.instance.insertQuestions(<QuestionModel>[
        QuestionModel(
          noteId: 1,
          question: 'What is the powerhouse of the cell?',
          options: const <String>[
            'Mitochondria',
            'Nucleus',
            'Ribosome',
            'Golgi apparatus',
          ],
          correctIndex: 0,
          difficulty: 'medium',
          sourceFile: sourceFileName,
          questionTypeId: 'multiple_choice',
        ),
      ]);

      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text(sourceFileName), findsOneWidget);
      expect(
        find.text(
          'No source file quiz sets are available yet. Create a quiz set in Upload first.',
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Lock Quiz Settings shows, saves, restores, and hides multi-source order mode as source selection changes',
    (tester) async {
      const sourceFileA = 'Lesson A';
      const sourceFileB = 'Lesson B';
      const sourceFileC = 'Lesson C';
      final questionRowsBySource = <String, List<Map<String, Object?>>>{
        sourceFileA: <Map<String, Object?>>[
          <String, Object?>{
            'id': 1,
            'note_id': 1,
            'question_text': 'Question A1',
            'option_a': 'True',
            'option_b': 'False',
            'option_c': '',
            'option_d': '',
            'correct_option': 0,
            'difficulty': 'medium',
            'source_file': sourceFileA,
            'trace_payload': null,
            'question_type': 'true_false',
            'answer_payload': null,
          },
        ],
        sourceFileB: <Map<String, Object?>>[
          <String, Object?>{
            'id': 2,
            'note_id': 1,
            'question_text': 'Question B1',
            'option_a': 'True',
            'option_b': 'False',
            'option_c': '',
            'option_d': '',
            'correct_option': 0,
            'difficulty': 'medium',
            'source_file': sourceFileB,
            'trace_payload': null,
            'question_type': 'true_false',
            'answer_payload': null,
          },
        ],
        sourceFileC: <Map<String, Object?>>[
          <String, Object?>{
            'id': 3,
            'note_id': 1,
            'question_text': 'Question C1',
            'option_a': 'True',
            'option_b': 'False',
            'option_c': '',
            'option_d': '',
            'correct_option': 0,
            'difficulty': 'medium',
            'source_file': sourceFileC,
            'trace_payload': null,
            'question_type': 'true_false',
            'answer_payload': null,
          },
        ],
      };

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'file_name': sourceFileA,
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                  <String, Object?>{
                    'id': 2,
                    'file_name': sourceFileB,
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                  <String, Object?>{
                    'id': 3,
                    'file_name': sourceFileC,
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                ];
              case 'getQuestionsBySourceFile':
                final args = Map<Object?, Object?>.from(
                  (call.arguments as Map<Object?, Object?>?) ??
                      <Object?, Object?>{},
                );
                final sourceFile = '${args['sourceFile'] ?? ''}'.trim();
                return List<Map<String, Object?>>.from(
                  questionRowsBySource[sourceFile] ??
                      const <Map<String, Object?>>[],
                );
              case 'getLaunchableApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                  },
                ];
              case 'getLockedApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                    'is_locked': 1,
                    'temporary_unlock_until': null,
                  },
                ];
              case 'syncLockedApps':
              case 'upsertLockedApp':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
      );
      await tester.pumpAndSettle();

      final editButton = find.widgetWithText(OutlinedButton, 'Edit');
      await tester.ensureVisible(editButton);
      await tester.tap(editButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('Selected quiz set order'), findsNothing);

      await tester.tap(find.widgetWithText(FilterChip, sourceFileA));
      await tester.pumpAndSettle();
      expect(find.text('Selected quiz set order'), findsNothing);

      await tester.tap(find.widgetWithText(FilterChip, sourceFileB));
      await tester.pumpAndSettle();

      expect(find.text('Selected quiz set order'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'In Order'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Randomize'), findsOneWidget);
      expect(
        find.widgetWithText(
          ChoiceChip,
          'Switch 1 Quiz Every Quiz Button',
        ),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(ChoiceChip, 'Randomize'));
      await tester.pumpAndSettle();
      final saveButton = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      final savedRandomizedConfig = await LockedAppQuizService.loadConfig(
        'com.example.alpha',
      );
      expect(
        savedRandomizedConfig.sourceFileNames,
        const <String>[sourceFileA, sourceFileB],
      );
      expect(
        savedRandomizedConfig.sourceMode,
        LockedAppQuizSourceMode.randomized,
      );

      await tester.tap(editButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('Selected quiz set order'), findsOneWidget);
      final randomizeChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Randomize'),
      );
      expect(randomizeChip.selected, isTrue);

      await tester.tap(find.widgetWithText(FilterChip, sourceFileB));
      await tester.pumpAndSettle();

      expect(find.text('Selected quiz set order'), findsNothing);

      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      final savedSingleSourceConfig = await LockedAppQuizService.loadConfig(
        'com.example.alpha',
      );
      expect(savedSingleSourceConfig.sourceFileNames, const <String>[sourceFileA]);
      expect(
        savedSingleSourceConfig.sourceMode,
        LockedAppQuizSourceMode.randomized,
      );
      expect(
        savedSingleSourceConfig.effectiveSourceMode,
        LockedAppQuizSourceMode.single,
      );

      await tester.tap(editButton, warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, sourceFileB));
      await tester.pumpAndSettle();

      final restoredRandomizeChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Randomize'),
      );
      expect(restoredRandomizeChip.selected, isTrue);
    },
  );

  testWidgets(
    'Locked Apps stays overflow-free on compact screens and in the rule editor',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'file_name':
                        'Very long communication lecture reviewer set for locked app practice.txt',
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                  <String, Object?>{
                    'id': 2,
                    'file_name':
                        'Extended biology process and classification reviewer source set.txt',
                    'file_type': 'txt',
                    'extracted_text': 'content',
                    'created_at': DateTime(2026, 1, 1).toIso8601String(),
                  },
                ];
              case 'getLaunchableApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'package_name': 'com.example.extremely.long.package',
                    'app_name':
                        'A Very Long Example App Name For Compact Locked Screens',
                  },
                ];
              case 'getLockedApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 1,
                    'package_name': 'com.example.extremely.long.package',
                    'app_name':
                        'A Very Long Example App Name For Compact Locked Screens',
                    'is_locked': 1,
                    'temporary_unlock_until': null,
                  },
                ];
              case 'syncLockedApps':
              case 'upsertLockedApp':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final editButton = find.widgetWithText(OutlinedButton, 'Edit');
      await tester.ensureVisible(editButton);
      await tester.pumpAndSettle();
      await tester.tap(editButton, warnIfMissed: false);
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final saveButton = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton, warnIfMissed: false);
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);
    },
  );

  testWidgets(
    'Locked Apps search stays usable and overflow-free when keyboard opens',
    (tester) async {
      tester.view.physicalSize = const Size(430, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getStudyFiles':
                return <Map<String, Object?>>[];
              case 'getLaunchableApps':
                return <Map<String, Object?>>[
                  <String, Object?>{
                    'package_name': 'com.example.alpha',
                    'app_name': 'Alpha',
                  },
                  <String, Object?>{
                    'package_name': 'com.example.beta',
                    'app_name': 'Beta',
                  },
                ];
              case 'getLockedApps':
                return <Map<String, Object?>>[];
              case 'syncLockedApps':
              case 'upsertLockedApp':
                return null;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LockedAppsScreen())),
      );
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      final searchField = find.byType(TextField).first;
      expect(searchField, findsOneWidget);

      await tester.tap(searchField);
      await tester.pump();

      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      await expectNoOverflow(tester);

      await tester.enterText(searchField, 'beta');
      await tester.pumpAndSettle();
      await expectNoOverflow(tester);

      await tester.ensureVisible(searchField);
      await tester.pump();

      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing);
    },
  );
}
