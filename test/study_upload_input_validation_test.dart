import 'package:flutter_test/flutter_test.dart';
import 'package:lockin_study_before_scroll/features/upload/presentation/study_upload_screen.dart';

void main() {
  test('quiz title validity updates from actual letter input', () {
    expect(hasValidQuizTitleInput(''), isFalse);
    expect(hasValidQuizTitleInput('   '), isFalse);
    expect(hasValidQuizTitleInput('12345'), isFalse);
    expect(hasValidQuizTitleInput('Quiz 1'), isTrue);
    expect(hasValidQuizTitleInput('A'), isTrue);
  });

  test('quiz source text requires usable extracted or typed content', () {
    expect(hasUsableQuizSourceText(''), isFalse);
    expect(hasUsableQuizSourceText('   \n  '), isFalse);
    expect(hasUsableQuizSourceText('Definition - meaning'), isTrue);
    expect(
      hasUsableQuizSourceText(
        'Photosynthesis is the process plants use to make food.',
      ),
      isTrue,
    );
  });
}
