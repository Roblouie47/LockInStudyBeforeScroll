import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const extractedText =
      'Communication is the process of sharing information.\nNoise refers to anything that disrupts the message.';

  test('buildPostExtractionCopyAllText combines prompt and extracted text', () {
    final combined = buildPostExtractionCopyAllText(extractedText);

    expect(combined, startsWith(postExtractionHelperPrompt));
    expect(combined, contains('\n\n$extractedText'));
  });

  testWidgets(
    'post-extraction helper dialog confirms before continuing and keeps copy actions unchanged',
    (tester) async {
      tester.view.physicalSize = const Size(380, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? copiedText;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (dialogContext) {
                          return PostExtractionHelperDialog(
                            onContinue: () {
                              showPostExtractionContinueConfirmationDialog(
                                dialogContext,
                              ).then((shouldContinue) {
                                if (!shouldContinue) {
                                  return;
                                }
                                Navigator.of(dialogContext).pop();
                              });
                            },
                            onCopyPromptOnly: () {
                              copiedText = postExtractionHelperPrompt;
                            },
                            onCopyAll: () {
                              copiedText = buildPostExtractionCopyAllText(
                                extractedText,
                              );
                            },
                          );
                        },
                      );
                    },
                    child: const Text('Open helper'),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Open helper'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Improve extracted text'), findsOneWidget);
      expect(find.text(postExtractionHelperPrompt), findsOneWidget);
      expect(find.text('Suggested prompt'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Copy All'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Copy Prompt Only'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Continue'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Copy All'));
      await tester.pump();

      expect(copiedText, buildPostExtractionCopyAllText(extractedText));

      await tester.tap(
        find.widgetWithText(OutlinedButton, 'Copy Prompt Only'),
      );
      await tester.pump();

      expect(copiedText, postExtractionHelperPrompt);
      expect(
        find.text(
          'Your quiz will be more reliable and accurate if you follow the instructions for improving the extracted text by using the prompt in any AI app. Do you still want to continue?',
        ),
        findsNothing,
      );

      await tester.tap(find.widgetWithText(OutlinedButton, 'Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Improve extracted text'), findsOneWidget);
      expect(
        find.text(
          'Your quiz will be more reliable and accurate if you follow the instructions for improving the extracted text by using the prompt in any AI app. Do you still want to continue?',
        ),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextButton, 'Cancel'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, 'Continue Anyway'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Improve extracted text'), findsOneWidget);
      expect(
        find.text(
          'Your quiz will be more reliable and accurate if you follow the instructions for improving the extracted text by using the prompt in any AI app. Do you still want to continue?',
        ),
        findsNothing,
      );

      await tester.tap(find.widgetWithText(OutlinedButton, 'Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.widgetWithText(FilledButton, 'Continue Anyway'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Improve extracted text'), findsNothing);
    },
  );
}
