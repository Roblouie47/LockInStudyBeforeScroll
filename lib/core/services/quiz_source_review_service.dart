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
  }) {
    return <String>{..._tokenize(questionText), ..._tokenize(correctAnswer)};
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
    int maxBlocks = 3,
  }) {
    final blocks = splitIntoReadableBlocks(text);
    if (blocks.isEmpty) {
      return const <String>[];
    }
    if (focusTokens.isEmpty) {
      return blocks.take(maxBlocks).toList(growable: false);
    }

    final scored = <({String block, int score})>[];
    for (final block in blocks) {
      final tokens = _tokenize(block);
      final overlap = tokens.intersection(focusTokens).length;
      final exactBoost =
          focusTokens.any(
            (token) => token.length >= 4 && block.toLowerCase().contains(token),
          )
          ? 2
          : 0;
      final score = overlap + exactBoost;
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
    if (unique.isNotEmpty) {
      return unique;
    }
    return blocks.take(maxBlocks).toList(growable: false);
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
}
