import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/sync_queue_service.dart';
import 'package:lockin_study_before_scroll/features/notes/presentation/notes_screen.dart';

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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SyncQueueService.instance.setTestingHooks(
      debounceWindow: const Duration(milliseconds: 1),
      onlineProbe: () async => false,
    );
    await SyncQueueService.instance.clearQueueForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await SyncQueueService.instance.clearQueueForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'editing a note saves correctly, updates the list, and survives reopening',
    (tester) async {
      final createdAt = DateTime(2026, 3, 20, 9, 30).toIso8601String();
      final notes = <Map<String, Object?>>[
        {
          'id': 1,
          'title': 'Original note',
          'content': 'Original note content',
          'source_type': 'manual',
          'created_at': createdAt,
        },
      ];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getNotes':
                return notes;
              case 'updateNote':
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final note = Map<String, Object?>.from(
                  args['note'] as Map<Object?, Object?>,
                );
                notes[0] = {
                  'id': note['id'] as int,
                  'title': note['title'] as String,
                  'content': note['content'] as String,
                  'source_type': note['source_type'] as String,
                  'created_at': note['created_at'] as String,
                };
                return true;
              case 'insertNote':
                return 2;
              case 'deleteNote':
                return true;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: NotesScreen())),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Original note'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final noteCard = find.byKey(const ValueKey<int?>(1));
      await tester.ensureVisible(noteCard);
      expect(find.text('Original note'), findsOneWidget);
      final popupMenu = find.byWidgetPredicate(
        (widget) => widget is PopupMenuButton<String>,
      );
      expect(popupMenu, findsOneWidget);
      final popupState =
          tester.state(popupMenu) as PopupMenuButtonState<String>;
      popupState.showButtonMenu();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Edit').last, warnIfMissed: false);
      await tester.pumpAndSettle();

      final titleField = find
          .byWidgetPredicate(
            (widget) =>
                widget is TextField && widget.decoration?.labelText == 'Title',
          )
          .last;
      final contentField = find
          .byWidgetPredicate(
            (widget) =>
                widget is TextField &&
                widget.decoration?.labelText == 'Write your study note',
          )
          .last;

      await tester.enterText(titleField, 'Updated note');
      await tester.enterText(contentField, 'Updated note content');
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 10));

      expect(find.text('Something went wrong'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Updated note'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Updated note'), findsOneWidget);
      expect(find.text('Updated note content'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: NotesScreen())),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Updated note'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Updated note'), findsOneWidget);
      expect(find.text('Updated note content'), findsOneWidget);
    },
  );

  testWidgets(
    'creating a note still works and appears in the list',
    (tester) async {
      final notes = <Map<String, Object?>>[];
      var insertNoteCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getNotes':
                return notes;
              case 'insertNote':
                insertNoteCalls += 1;
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final note = Map<String, Object?>.from(
                  args['note'] as Map<Object?, Object?>,
                );
                notes.add({
                  'id': 21,
                  'title': note['title'] as String,
                  'content': note['content'] as String,
                  'source_type': note['source_type'] as String,
                  'created_at': note['created_at'] as String,
                });
                return 21;
              case 'updateNote':
                return true;
              case 'deleteNote':
                return true;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: NotesScreen())),
      );
      await tester.pumpAndSettle();

      final titleField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Title',
      );
      final contentField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Write your study note',
      );

      await tester.enterText(titleField.first, 'Fresh note');
      await tester.enterText(contentField.first, 'Fresh note content');
      await tester.pump();

      final saveNoteButton = find.widgetWithText(
        FilledButton,
        'Save note',
      ).first;
      await tester.ensureVisible(saveNoteButton);
      await tester.pumpAndSettle();
      await tester.tap(saveNoteButton);
      await tester.pumpAndSettle();

      expect(insertNoteCalls, 1);
      expect(find.text('Fresh note'), findsOneWidget);
      expect(find.text('Fresh note content'), findsOneWidget);
      expect(find.text('Something went wrong'), findsNothing);
    },
  );

  testWidgets(
    'deleting a note removes only that note and does not call quiz-set deletion methods',
    (tester) async {
      final createdAt = DateTime(2026, 3, 20, 9, 30).toIso8601String();
      final notes = <Map<String, Object?>>[
        {
          'id': 11,
          'title': 'Delete me',
          'content': 'This note should be deleted only.',
          'source_type': 'manual',
          'created_at': createdAt,
        },
        {
          'id': 12,
          'title': 'Keep me',
          'content': 'This note should remain.',
          'source_type': 'manual',
          'created_at': createdAt,
        },
      ];

      var deleteNoteCalls = 0;
      var deleteQuestionsBySourceFileCalls = 0;
      var deleteSourceFileQuizSetCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getNotes':
                return notes;
              case 'deleteNote':
                deleteNoteCalls += 1;
                final args = Map<String, Object?>.from(
                  call.arguments as Map<Object?, Object?>,
                );
                final id = (args['id'] as num?)?.toInt();
                notes.removeWhere(
                  (note) => (note['id'] as num?)?.toInt() == id,
                );
                return true;
              case 'deleteQuestionsBySourceFile':
                deleteQuestionsBySourceFileCalls += 1;
                return true;
              case 'deleteSourceFileQuizSet':
                deleteSourceFileQuizSetCalls += 1;
                return true;
              case 'insertNote':
                return 0;
              case 'updateNote':
                return true;
              default:
                return null;
            }
          });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: NotesScreen())),
      );
      await tester.pumpAndSettle();

      final deleteNoteCard = find.byKey(const ValueKey<int?>(11));
      await tester.scrollUntilVisible(
        deleteNoteCard,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(deleteNoteCard, findsOneWidget);

      final popupMenu = find.descendant(
        of: deleteNoteCard,
        matching: find.byWidgetPredicate(
          (widget) => widget is PopupMenuButton<String>,
        ),
      );
      expect(popupMenu, findsOneWidget);
      final popupState =
          tester.state(popupMenu) as PopupMenuButtonState<String>;
      popupState.showButtonMenu();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Delete').last, warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(deleteNoteCalls, 1);
      expect(deleteQuestionsBySourceFileCalls, 0);
      expect(deleteSourceFileQuizSetCalls, 0);

      expect(find.byKey(const ValueKey<int?>(11)), findsNothing);
      expect(find.byKey(const ValueKey<int?>(12)), findsOneWidget);
    },
  );

  testWidgets('Notes screen stays overflow-free on compact layouts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final createdAt = DateTime(2026, 3, 20, 9, 30).toIso8601String();
    final notes = <Map<String, Object?>>[
      {
        'id': 31,
        'title':
            'A very long imported note title for compact note layout verification',
        'content':
            'This imported note content checks that the card, chips, and form remain visible without clipping on compact devices.',
        'source_type':
            'Very long imported biology reviewer source file name for notes.txt',
        'created_at': createdAt,
      },
    ];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getNotes':
              return notes;
            case 'insertNote':
            case 'updateNote':
            case 'deleteNote':
              return true;
            default:
              return null;
          }
        });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: NotesScreen())),
    );
    await tester.pumpAndSettle();
    await expectNoOverflow(tester);

    tester.view.physicalSize = const Size(640, 320);
    await tester.pump();
    await tester.pumpAndSettle();
    await expectNoOverflow(tester);
  });
}
