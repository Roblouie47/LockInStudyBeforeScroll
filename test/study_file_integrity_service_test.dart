import 'package:flutter_test/flutter_test.dart';
import 'package:lockin_study_before_scroll/core/models/models.dart';
import 'package:lockin_study_before_scroll/core/services/study_file_integrity_service.dart';

void main() {
  StudyFileModel buildFile({required int id, required String fileName}) {
    return StudyFileModel(
      id: id,
      fileName: fileName,
      fileType: 'pptx',
      extractedText: 'Sample',
      createdAt: DateTime(2026, 3, 20),
    );
  }

  test('deduplicateFiles keeps the newest visible file name once', () {
    final files = [
      buildFile(id: 4, fileName: 'Purposive-Comm-MIDL1_choladeck.pptx'),
      buildFile(id: 3, fileName: 'purposive-comm-midl1_choladeck.pptx'),
      buildFile(id: 2, fileName: 'Biology Reviewer.docx'),
    ];

    final result = StudyFileIntegrityService.deduplicateFiles(files);

    expect(result.map((file) => file.id), [4, 2]);
    expect(result.map((file) => file.fileName), [
      'Purposive-Comm-MIDL1_choladeck.pptx',
      'Biology Reviewer.docx',
    ]);
  });

  test(
    'sanitizeSelectedFileName returns only a valid unique dropdown value',
    () {
      final files = [
        buildFile(id: 5, fileName: 'Purposive-Comm-MIDL1_choladeck.pptx'),
        buildFile(id: 1, fileName: 'purposive-comm-midl1_choladeck.pptx'),
        buildFile(id: 2, fileName: 'History Notes.pdf'),
      ];

      final result = StudyFileIntegrityService.sanitizeSelectedFileName(
        'purposive-comm-midl1_choladeck.pptx',
        availableFiles: files,
      );

      expect(result, 'Purposive-Comm-MIDL1_choladeck.pptx');
    },
  );

  test(
    'hasConflictingFileName ignores the current file id but catches real duplicates',
    () {
      final files = [
        buildFile(id: 7, fileName: 'Chemistry Slides.pptx'),
        buildFile(id: 3, fileName: 'Physics Notes.docx'),
      ];

      expect(
        StudyFileIntegrityService.hasConflictingFileName(
          files: files,
          nextFileName: ' chemistry slides.pptx ',
          excludingId: 7,
        ),
        isFalse,
      );

      expect(
        StudyFileIntegrityService.hasConflictingFileName(
          files: files,
          nextFileName: 'physics notes.docx',
          excludingId: 7,
        ),
        isTrue,
      );
    },
  );
}
