import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lockin_study_before_scroll/core/services/sync_queue_service.dart';
import 'package:lockin_study_before_scroll/features/notes/presentation/notes_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lockin/native');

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
}
