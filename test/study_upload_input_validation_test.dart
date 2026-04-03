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

  test('study file title suggestion normalizes selected file names', () {
    expect(
      suggestedStudyFileTitle(r'C:\reviewers\Communication_Basics-Reviewer.pdf'),
      'Communication Basics Reviewer',
    );
    expect(
      suggestedStudyFileTitle('chapter-one-notes.docx'),
      'chapter one notes',
    );
  });

  test('study file title suggestion falls back to file name when needed', () {
    expect(suggestedStudyFileTitle('12345.pdf'), 'Study Notes 12345');
    expect(suggestedStudyFileTitle('   '), '');
    expect(suggestedStudyFileTitle('....pdf'), 'Study Notes');
  });

  test('study file title suggestion remains valid for create quiz flow', () {
    final suggested = suggestedStudyFileTitle('12345.pdf');
    expect(hasValidQuizTitleInput(suggested), isTrue);
  });

  test('source selection preserves an intended custom study title', () {
    final resolved = resolveStudyTitleAfterSourceSelection(
      currentTitle: 'My Custom Reviewer',
      suggestedTitle: 'Communication Basics Reviewer',
      previousAutoSuggestedTitle: 'Old Auto Title',
    );

    expect(resolved, 'My Custom Reviewer');
  });

  test('source selection updates title when current value is previous auto-title', () {
    final resolved = resolveStudyTitleAfterSourceSelection(
      currentTitle: 'Communication Basics Reviewer',
      suggestedTitle: 'Purposive Communication Notes',
      previousAutoSuggestedTitle: 'Communication Basics Reviewer',
    );

    expect(resolved, 'Purposive Communication Notes');
  });

  test('source selection uses suggested title when title is blank', () {
    final resolved = resolveStudyTitleAfterSourceSelection(
      currentTitle: '   ',
      suggestedTitle: 'Chapter One Notes',
      previousAutoSuggestedTitle: null,
    );

    expect(resolved, 'Chapter One Notes');
  });

  test('generated source file name is derived from quiz title', () {
    final generated = resolveGeneratedStudyFileName(
      title: 'Cell Signaling Basics',
      existingFileNames: const <String>['old_upload.pdf'],
    );

    expect(generated, 'Cell Signaling Basics.txt');
  });

  test('generated source file name appends numeric suffix when needed', () {
    final generated = resolveGeneratedStudyFileName(
      title: 'Module 1 Review',
      existingFileNames: const <String>[
        'Module 1 Review.txt',
        'module 1 review (2).txt',
      ],
    );

    expect(generated, 'Module 1 Review (3).txt');
  });

  test('unique file name builder preserves custom extension', () {
    final generated = buildUniqueStudyFileName(
      preferredFileName: 'topic_notes.md',
      existingFileNames: const <String>['Topic_Notes.md'],
    );

    expect(generated, 'topic_notes (2).md');
  });
}
