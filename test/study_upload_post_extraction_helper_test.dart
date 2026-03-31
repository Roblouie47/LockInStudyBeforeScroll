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
    'post-extraction helper dialog shows clear guidance and copies prompt with text',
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
                            onContinue: () => Navigator.of(dialogContext).pop(),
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
      expect(
        find.text(
          'Prepare the extracted study text for a quiz generator by preserving and restructuring it, not summarizing it. Your priority order is to preserve relevance first, then topic coverage, then content coverage, then term-definition accuracy, and remove only obvious noise. Do not add bold text or italic text. Keep every meaningful topic, subtopic, definition, explanation, fact, list, and example. Do not compress important content into short summaries. Do not omit repeated-looking lines if they contain different meaning. Fix OCR issues, bad spacing, broken line wraps, and split definitions. Reattach headings to the correct content below them. Reattach terms to the correct meanings. Reattach examples to the correct topic. Separate unrelated topics clearly. Preserve the structure in a quiz-friendly way. Format the output in a clear structured way by topic. Under each topic, keep the key terms and definitions, important facts, examples, lists or categories, steps or processes, and related notes. Only remove obvious garbage text, unreadable OCR fragments, exact duplicates, and irrelevant symbols or noise. Do not change the original meaning. Do not invent missing information. Do not turn it into a summary. Make the final result complete, structured, and quiz-ready. EXTRACTED TEXT:',
        ),
        findsOneWidget,
      );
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

      await tester.tap(find.widgetWithText(OutlinedButton, 'Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Improve extracted text'), findsNothing);
    },
  );
}
