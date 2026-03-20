import '../models/models.dart';

class StudyFileIntegrityService {
  const StudyFileIntegrityService._();

  static String normalizedFileName(String value) {
    return value.trim().toLowerCase();
  }

  static List<StudyFileModel> deduplicateFiles(Iterable<StudyFileModel> files) {
    final unique = <StudyFileModel>[];
    final seen = <String>{};

    for (final file in files) {
      final key = normalizedFileName(file.fileName);
      if (key.isEmpty || !seen.add(key)) {
        continue;
      }
      unique.add(file);
    }

    return unique;
  }

  static List<StudyFileModel> filterFiles(
    Iterable<StudyFileModel> files,
    Iterable<String> allowedFileNames,
  ) {
    final allowed = allowedFileNames
        .map(normalizedFileName)
        .where((value) => value.isNotEmpty)
        .toSet();

    if (allowed.isEmpty) {
      return deduplicateFiles(files);
    }

    return deduplicateFiles(
      files.where(
        (file) => allowed.contains(normalizedFileName(file.fileName)),
      ),
    );
  }

  static String? sanitizeSelectedFileName(
    String? selectedFileName, {
    required Iterable<StudyFileModel> availableFiles,
    Iterable<String> allowedFileNames = const <String>[],
  }) {
    final selectedKey = normalizedFileName(selectedFileName ?? '');
    if (selectedKey.isEmpty) {
      return null;
    }

    for (final file in filterFiles(availableFiles, allowedFileNames)) {
      if (normalizedFileName(file.fileName) == selectedKey) {
        return file.fileName;
      }
    }

    return null;
  }

  static bool hasConflictingFileName({
    required Iterable<StudyFileModel> files,
    required String nextFileName,
    int? excludingId,
  }) {
    final nextKey = normalizedFileName(nextFileName);
    if (nextKey.isEmpty) {
      return false;
    }

    for (final file in files) {
      if (excludingId != null && file.id == excludingId) {
        continue;
      }
      if (normalizedFileName(file.fileName) == nextKey) {
        return true;
      }
    }

    return false;
  }
}
