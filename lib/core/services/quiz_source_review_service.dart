import '../models/models.dart';
import 'study_file_integrity_service.dart';

class QuizSourceReviewService {
  const QuizSourceReviewService._();

  static List<StudyFileModel> resolveLinkedFiles({
    required Iterable<StudyFileModel> availableFiles,
    required Iterable<QuestionModel> challengeQuestions,
    String? selectedSourceFile,
    Iterable<String> requestedSourceFiles = const <String>[],
    String? currentQuestionSourceFile,
  }) {
    final preferredOrder = <String>[
      if ((currentQuestionSourceFile ?? '').trim().isNotEmpty)
        currentQuestionSourceFile!.trim(),
      if ((selectedSourceFile ?? '').trim().isNotEmpty)
        selectedSourceFile!.trim(),
      ...challengeQuestions
          .map((question) => question.sourceFile?.trim() ?? '')
          .where((value) => value.isNotEmpty),
      ...requestedSourceFiles
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty),
    ];

    final filtered = StudyFileIntegrityService.filterFiles(
      availableFiles,
      preferredOrder,
    );
    if (preferredOrder.isEmpty) {
      return filtered;
    }

    final orderMap = <String, int>{};
    for (var index = 0; index < preferredOrder.length; index++) {
      orderMap.putIfAbsent(
        StudyFileIntegrityService.normalizedFileName(preferredOrder[index]),
        () => index,
      );
    }

    final ordered = List<StudyFileModel>.from(filtered);
    ordered.sort((left, right) {
      final leftOrder =
          orderMap[StudyFileIntegrityService.normalizedFileName(
            left.fileName,
          )] ??
          1 << 20;
      final rightOrder =
          orderMap[StudyFileIntegrityService.normalizedFileName(
            right.fileName,
          )] ??
          1 << 20;
      if (leftOrder != rightOrder) {
        return leftOrder.compareTo(rightOrder);
      }
      return left.fileName.toLowerCase().compareTo(
        right.fileName.toLowerCase(),
      );
    });
    return ordered;
  }

  static Set<String> buildFocusTokens({
    required String questionText,
    required String correctAnswer,
    String? sourceRaw,
    Iterable<String> expectedKeywords = const <String>[],
  }) {
    return <String>{
      ..._tokenize(questionText),
      ..._tokenize(correctAnswer),
      ..._tokenize(sourceRaw ?? ''),
      for (final keyword in expectedKeywords) ..._tokenize(keyword),
    };
  }

  static List<String> splitIntoReadableBlocks(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final rawBlocks = normalized
        .split(RegExp(r'\n\s*\n'))
        .map((block) => block.trim())
        .where((block) => block.isNotEmpty)
        .toList(growable: false);

    if (rawBlocks.isEmpty) {
      return const <String>[];
    }

    return rawBlocks
        .map(
          (block) => block
              .split('\n')
              .map((line) => line.trimRight())
              .join('\n')
              .trim(),
        )
        .where((block) => block.isNotEmpty)
        .toList(growable: false);
  }

  static List<String> extractRelevantBlocks({
    required String text,
    required Set<String> focusTokens,
    String? sourceRaw,
    int maxBlocks = 3,
  }) {
    final blocks = _candidateBlocks(text);
    if (blocks.isEmpty || maxBlocks <= 0) {
      return const <String>[];
    }

    final normalizedSourceRaw = _normalizeSearchText(sourceRaw ?? '');
    final sourceTokens = _tokenize(sourceRaw ?? '');
    final scored = <({String block, int score})>[];
    for (final block in blocks) {
      final tokens = _tokenize(block);
      final overlap = tokens.intersection(focusTokens).length;
      final sourceOverlap = tokens.intersection(sourceTokens).length;
      final exactBoost =
          focusTokens.any(
            (token) => token.length >= 4 && block.toLowerCase().contains(token),
          )
          ? 2
          : 0;
      final sourceBoost =
          normalizedSourceRaw.isNotEmpty &&
              _normalizeSearchText(block).contains(normalizedSourceRaw)
          ? 6
          : 0;
      final brevityBonus = block.length <= 220 ? 1 : 0;
      final score =
          overlap + exactBoost + (sourceOverlap * 2) + sourceBoost + brevityBonus;
      if (score > 0) {
        scored.add((block: block, score: score));
      }
    }

    scored.sort((left, right) => right.score.compareTo(left.score));
    final unique = <String>[];
    final seen = <String>{};
    for (final entry in scored) {
      if (seen.add(entry.block)) {
        unique.add(entry.block);
      }
      if (unique.length >= maxBlocks) {
        break;
      }
    }
    return unique;
  }

  static bool isHeadingLikeBlock(String block) {
    final singleLine = !block.contains('\n');
    if (!singleLine) {
      return false;
    }
    final trimmed = block.trim();
    if (trimmed.isEmpty || trimmed.length > 72) {
      return false;
    }
    if (RegExp(r'[.!?]$').hasMatch(trimmed)) {
      return false;
    }
    final wordCount = trimmed
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .length;
    return wordCount <= 10;
  }

  static Set<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((value) => value.trim())
        .where((value) => value.length >= 3)
        .toSet();
  }

  static List<String> _candidateBlocks(String text) {
    final candidates = <String>[];
    final seen = <String>{};

    void addCandidate(String block) {
      final trimmed = block.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) {
        return;
      }
      candidates.add(trimmed);
    }

    for (final block in splitIntoReadableBlocks(text)) {
      addCandidate(block);
    }

    final lines = text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      addCandidate(line);

      if (isHeadingLikeBlock(line) && index + 1 < lines.length) {
        addCandidate('$line\n${lines[index + 1]}');
      } else if (index + 1 < lines.length && line.length <= 120) {
        addCandidate('$line\n${lines[index + 1]}');
      }

      if (index > 0 && isHeadingLikeBlock(lines[index - 1])) {
        addCandidate('${lines[index - 1]}\n$line');
      }
    }

    return candidates;
  }

  static String _normalizeSearchText(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
