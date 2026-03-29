class EvaluationAnswerScore {
  const EvaluationAnswerScore({
    required this.isCorrect,
    required this.matchedKeywords,
  });

  final bool isCorrect;
  final List<String> matchedKeywords;
}

class EvaluationAnswerService {
  const EvaluationAnswerService._();

  static String normalizeTypedValue(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String stripLeadingArticle(String input) {
    return input.replaceFirst(RegExp(r'^(a|an|the)\s+'), '').trim();
  }

  static bool matchesTypedAnswer(String input, List<String> acceptableAnswers) {
    final normalizedInput = normalizeTypedValue(input);
    if (normalizedInput.isEmpty) {
      return false;
    }
    final inputVariants = <String>{
      normalizedInput,
      stripLeadingArticle(normalizedInput),
    }..removeWhere((value) => value.isEmpty);
    for (final answer in acceptableAnswers) {
      final normalizedAnswer = normalizeTypedValue(answer);
      if (normalizedAnswer.isEmpty) {
        continue;
      }
      final answerVariants = <String>{
        normalizedAnswer,
        stripLeadingArticle(normalizedAnswer),
      }..removeWhere((value) => value.isEmpty);
      if (inputVariants.any(answerVariants.contains)) {
        return true;
      }
    }
    return false;
  }

  static List<String> keywordListFromText(String input) {
    const stopWords = <String>{
      'about',
      'after',
      'again',
      'also',
      'and',
      'are',
      'because',
      'being',
      'between',
      'could',
      'does',
      'from',
      'have',
      'into',
      'just',
      'more',
      'that',
      'their',
      'there',
      'these',
      'they',
      'this',
      'through',
      'under',
      'what',
      'when',
      'which',
      'with',
      'your',
    };
    return normalizeTypedValue(input)
        .split(' ')
        .where((token) => token.length >= 4 && !stopWords.contains(token))
        .toSet()
        .toList(growable: false);
  }

  static EvaluationAnswerScore scoreEvaluationAnswer({
    required String response,
    required String referenceAnswer,
    required List<String> expectedKeywords,
  }) {
    final normalizedResponse = normalizeTypedValue(response);
    if (normalizedResponse.isEmpty) {
      return const EvaluationAnswerScore(
        isCorrect: false,
        matchedKeywords: <String>[],
      );
    }

    final keywords = expectedKeywords.isNotEmpty
        ? expectedKeywords
        : keywordListFromText(referenceAnswer);
    final normalizedKeywords = keywords
        .map(normalizeTypedValue)
        .where((keyword) => keyword.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final responseTokens = _meaningfulTokens(normalizedResponse);
    final reference = normalizeTypedValue(referenceAnswer);
    final referenceTokens = _meaningfulTokens(reference);

    final matchedKeywords = normalizedKeywords
        .where(
          (keyword) => _matchesKeywordOrPhrase(
            keyword,
            responseTokens: responseTokens,
            normalizedResponse: normalizedResponse,
          ),
        )
        .toList(growable: false);
    final matchedReferenceTokens = referenceTokens
        .where(
          (token) => responseTokens.any(
            (responseToken) => _looselyMatchesToken(responseToken, token),
          ),
        )
        .toSet()
        .toList(growable: false);

    final hasEnoughDetail =
        responseTokens.length >= 4 || normalizedResponse.length >= 20;
    final referencePhraseMatch =
        reference.isNotEmpty &&
        normalizedResponse.length >= 18 &&
        (normalizedResponse.contains(reference) ||
            reference.contains(normalizedResponse));
    final keywordThreshold = normalizedKeywords.isEmpty
        ? 0
        : normalizedKeywords.length <= 2
        ? 1
        : normalizedKeywords.length <= 5
        ? 2
        : 3;
    final referenceThreshold = referenceTokens.isEmpty
        ? 0
        : referenceTokens.length <= 3
        ? 1
        : referenceTokens.length <= 6
        ? 2
        : ((referenceTokens.length * 0.35).ceil()).clamp(2, 4);

    final keywordCoverageEnough =
        keywordThreshold == 0 || matchedKeywords.length >= keywordThreshold;
    final referenceCoverageEnough =
        referenceThreshold == 0 ||
        matchedReferenceTokens.length >= referenceThreshold;
    final relaxedReferenceCoverageEnough =
        referenceThreshold == 0 ||
        matchedReferenceTokens.length >=
            (referenceThreshold <= 1 ? 1 : referenceThreshold - 1);
    final conciseButCorrect =
        normalizedResponse.length >= 12 &&
        matchedKeywords.isNotEmpty &&
        matchedReferenceTokens.isNotEmpty;
    final keywordDrivenPass =
        hasEnoughDetail &&
        normalizedKeywords.isNotEmpty &&
        keywordCoverageEnough;
    final conciseKeywordPass =
        normalizedKeywords.isNotEmpty &&
        normalizedResponse.length >= 10 &&
        matchedKeywords.length >= keywordThreshold &&
        responseTokens.length >= (keywordThreshold <= 1 ? 1 : 2);
    final fallbackReferencePass =
        hasEnoughDetail &&
        normalizedKeywords.isEmpty &&
        referenceCoverageEnough;
    final hybridMeaningPass =
        hasEnoughDetail &&
        matchedKeywords.isNotEmpty &&
        relaxedReferenceCoverageEnough;

    final isCorrect =
        referencePhraseMatch ||
        keywordDrivenPass ||
        fallbackReferencePass ||
        hybridMeaningPass ||
        conciseKeywordPass ||
        conciseButCorrect;

    return EvaluationAnswerScore(
      isCorrect: isCorrect,
      matchedKeywords: matchedKeywords,
    );
  }

  static List<String> _meaningfulTokens(String input) {
    return keywordListFromText(input)
        .map(_stemToken)
        .where((token) => token.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  static bool _matchesKeywordOrPhrase(
    String keyword, {
    required List<String> responseTokens,
    required String normalizedResponse,
  }) {
    if (keyword.contains(' ')) {
      if (normalizedResponse.contains(keyword)) {
        return true;
      }
      final keywordTokens = _meaningfulTokens(keyword);
      if (keywordTokens.isEmpty) {
        return false;
      }
      final matched = keywordTokens
          .where(
            (token) => responseTokens.any(
              (responseToken) => _looselyMatchesToken(responseToken, token),
            ),
          )
          .length;
      return matched >=
          (keywordTokens.length == 1 ? 1 : keywordTokens.length - 1);
    }

    final stemmedKeyword = _stemToken(keyword);
    return responseTokens.any(
      (responseToken) => _looselyMatchesToken(responseToken, stemmedKeyword),
    );
  }

  static bool _looselyMatchesToken(String left, String right) {
    if (left == right) {
      return true;
    }
    final normalizedLeft = _stemToken(left);
    final normalizedRight = _stemToken(right);
    if (normalizedLeft == normalizedRight) {
      return true;
    }
    if (normalizedLeft.length >= 5 &&
        normalizedRight.length >= 5 &&
        (normalizedLeft.startsWith(normalizedRight) ||
            normalizedRight.startsWith(normalizedLeft))) {
      return true;
    }
    return false;
  }

  static String _stemToken(String input) {
    var token = input.trim().toLowerCase();
    if (token.length <= 4) {
      return token;
    }
    if (token.endsWith('ies') && token.length > 5) {
      return '${token.substring(0, token.length - 3)}y';
    }
    const suffixes = <String>['ing', 'ed', 'es', 's'];
    for (final suffix in suffixes) {
      if (token.endsWith(suffix) && token.length - suffix.length >= 4) {
        token = token.substring(0, token.length - suffix.length);
        break;
      }
    }
    return token;
  }
}
