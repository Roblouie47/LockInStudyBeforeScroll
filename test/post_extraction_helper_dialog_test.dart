 import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'shows help icon beside Improve extracted text and opens video modal',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: TickerMode(
                enabled: false,
                child: PostExtractionHelperDialog(
                  onContinue: () {},
                  onCopyPromptOnly: () {},
                  onCopyAll: () {},
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump();

      expect(find.text('Improve extracted text'), findsOneWidget);
      expect(find.byTooltip('Watch improve-text guide video'), findsOneWidget);

      final titleRect = tester.getRect(find.text('Improve extracted text'));
      final iconRect = tester.getRect(
        find.byTooltip('Watch improve-text guide video'),
      );
      expect(iconRect.center.dx, greaterThan(titleRect.center.dx));

      await tester.tap(find.byTooltip('Watch improve-text guide video'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Improve Text Video Guide'), findsOneWidget);
      expect(
        find.textContaining('template MP4 help video'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Close help video'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      expect(find.text('Improve Text Video Guide'), findsNothing);
    },
  );

  test('uses a replaceable template MP4 source', () {
    expect(
      CreateQuizHelpVideoConfig.improveExtractedTextTemplateMp4Url
          .toLowerCase(),
      endsWith('.mp4'),
    );
  });
}
