import 'package:flutter/material.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/services/quiz_generator_service.dart';
import '../../../core/services/quiz_personalization_service.dart';
import '../../../core/services/study_file_integrity_service.dart';
import '../../../core/smart_quiz/smart_quiz_models.dart';

class StatisticsReviewNotesScreen extends StatefulWidget {
  const StatisticsReviewNotesScreen({super.key, required this.topic});

  final WeakTopicPerformance topic;

  @override
  State<StatisticsReviewNotesScreen> createState() =>
      _StatisticsReviewNotesScreenState();
}

class _StatisticsReviewNotesScreenState
    extends State<StatisticsReviewNotesScreen> {
  final _db = DatabaseHelper.instance;
  final _generator = QuizGeneratorService();

  bool _loading = true;
  String? _errorMessage;
  List<MissedQuizReviewModel> _reviews = const <MissedQuizReviewModel>[];
  List<_ReviewSourceSection> _sections = const <_ReviewSourceSection>[];
  List<_ReviewQuestionLink> _orphanLinks = const <_ReviewQuestionLink>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      final results = await Future.wait<Object?>([
        QuizPersonalizationService.getMissedQuestionReviews(
          topicFilter: widget.topic.topic,
          limit: 48,
        ),
        _db.getStudyFiles(),
      ]);
      final reviews = results[0] as List<MissedQuizReviewModel>;
      final studyFiles = results[1] as List<StudyFileModel>;
      final allowedSourceFiles = reviews
          .map((item) => item.sourceFile ?? '')
          .map(StudyFileIntegrityService.normalizedFileName)
          .where((value) => value.isNotEmpty)
          .toSet();

      final matchedFiles = StudyFileIntegrityService.filterFiles(
        studyFiles,
        allowedSourceFiles,
      );
      final sections = <_ReviewSourceSection>[];
      final linkedReviewIds = <String>{};

      for (final file in matchedFiles) {
        final fileReviews = reviews
            .where(
              (review) =>
                  StudyFileIntegrityService.normalizedFileName(
                    review.sourceFile ?? '',
                  ) ==
                  StudyFileIntegrityService.normalizedFileName(file.fileName),
            )
            .toList(growable: false);
        final questions = await _db.getQuestionsBySourceFile(file.fileName);
        var section = await _buildSourceSection(
          file: file,
          questions: questions,
          reviews: fileReviews,
        );
        if (!_sectionHasVisibleContent(section)) {
          section = _buildFallbackSourceSection(
            file: file,
            questions: questions,
            reviews: fileReviews,
          );
        }
        linkedReviewIds.addAll(section.links.map((link) => link.review.id));
        sections.add(section);
      }

      final remainingReviews = reviews
          .where((review) => !linkedReviewIds.contains(review.id))
          .toList(growable: false);

      List<_ReviewQuestionLink> orphanLinks = const <_ReviewQuestionLink>[];
      if (remainingReviews.isNotEmpty) {
        final allQuestions = await _db.getQuestions();
        orphanLinks = _buildOrphanLinks(
          reviews: remainingReviews,
          questions: allQuestions,
        );
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _reviews = reviews;
        _sections = sections;
        _orphanLinks = orphanLinks;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _errorMessage =
            'Could not load review notes right now. Pull to try again.';
      });
    }
  }

  Future<_ReviewSourceSection> _buildSourceSection({
    required StudyFileModel file,
    required List<QuestionModel> questions,
    required List<MissedQuizReviewModel> reviews,
  }) async {
    SmartQuizPreview? preview;
    if (file.extractedText.trim().isNotEmpty) {
      try {
        preview = await _generator
            .buildPreview(
              noteText: file.extractedText,
              targetCount: 16,
              preserveSourceWording: true,
            )
            .timeout(const Duration(seconds: 2));
      } catch (_) {
        preview = null;
      }
    }

    final initialLinks = reviews
        .map(
          (review) => _ReviewQuestionLink(
            review: review,
            question: _findMatchingQuestion(review, questions),
            quizType: QuizTypeX.fromId(review.questionTypeId),
          ),
        )
        .toList(growable: false);

    final enabledItems = preview?.enabledItems ?? const <ParsedContentItem>[];
    final itemById = <String, ParsedContentItem>{
      for (final item in enabledItems) item.id: item,
    };

    final directItemIds = <String>{};
    final directGroupIds = <String>{};
    for (final link in initialLinks) {
      final trace = link.question?.traceability;
      final parsedItemId = trace?.parsedItemId.trim() ?? '';
      final groupId = trace?.groupId?.trim() ?? '';
      if (parsedItemId.isNotEmpty) {
        directItemIds.add(parsedItemId);
      }
      if (groupId.isNotEmpty) {
        directGroupIds.add(groupId);
      }
    }

    final keywords = _buildHighlightKeywords(
      topic: widget.topic.topic,
      preview: preview,
      links: initialLinks,
    );
    final keywordSet = keywords.toSet();
    final sourceSnippetKeywords = _topicTokens(
      initialLinks
          .map((link) => link.question?.traceability?.sourceRaw ?? '')
          .join(' '),
    ).toSet();

    final selectedGroups = <TopicGroup>[];
    if (preview != null) {
      for (final group in preview.groups.where((group) => group.isConfirmed)) {
        final linked =
            directGroupIds.contains(group.id) ||
            group.itemIds.any(directItemIds.contains);
        final topical = _groupMatches(group, keywordSet, itemById);
        if (linked || topical) {
          selectedGroups.add(group);
        }
      }
    }

    final candidateItems = <ParsedContentItem>[];
    for (final item in enabledItems) {
      final linked = directItemIds.contains(item.id);
      final topical = _itemMatches(item, keywordSet);
      final snippetMatched = _itemMatches(item, sourceSnippetKeywords);
      if (linked || topical || snippetMatched) {
        candidateItems.add(item);
      }
    }

    final visibleItems =
        _prioritizeVisibleItems(
          items: candidateItems,
          linkedItemIds: directItemIds,
          keywords: keywordSet,
          sourceSnippetKeywords: sourceSnippetKeywords,
          maxItems: 22,
        ).toList(growable: true)..sort(
          (left, right) => left.sourceIndex.compareTo(right.sourceIndex),
        );

    final links = initialLinks
        .map(
          (link) => link.copyWith(
            sourceItem: _resolveLinkedItem(
              link.question,
              itemById,
              enabledItems,
            ),
          ),
        )
        .map(
          (link) => link.copyWith(sourceSnippet: _resolveSourceSnippet(link)),
        )
        .toList(growable: false);

    final groupSections = <_ReviewGroupSection>[];
    for (final group in selectedGroups) {
      final items = visibleItems
          .where((item) => group.itemIds.contains(item.id))
          .toList(growable: false);
      if (items.isEmpty) {
        continue;
      }
      groupSections.add(
        _ReviewGroupSection(
          group: group,
          items: items,
          isLinked:
              directGroupIds.contains(group.id) ||
              items.any((item) => directItemIds.contains(item.id)),
        ),
      );
    }

    final groupedIds = groupSections
        .expand((section) => section.items)
        .map((item) => item.id)
        .toSet();
    final standaloneItems = visibleItems
        .where((item) => !groupedIds.contains(item.id))
        .toList(growable: false);

    final fallbackParagraphs = visibleItems.isEmpty
        ? _extractFallbackParagraphs(
            text: file.extractedText,
            keywords: keywordSet,
          )
        : const <String>[];

    final studyGuide = _buildStudyGuide(
      links: links,
      groupSections: groupSections,
      standaloneItems: standaloneItems,
      fallbackParagraphs: fallbackParagraphs,
      keywords: keywordSet,
    );

    return _ReviewSourceSection(
      file: file,
      links: links,
      groupSections: groupSections,
      standaloneItems: standaloneItems,
      studyGuide: studyGuide,
      keywords: keywords,
      fallbackParagraphs: fallbackParagraphs,
      linkedItemIds: directItemIds,
      linkedGroupIds: directGroupIds,
    );
  }

  bool _sectionHasVisibleContent(_ReviewSourceSection section) {
    return section.links.isNotEmpty ||
        section.groupSections.isNotEmpty ||
        section.standaloneItems.isNotEmpty ||
        section.studyGuide.hasContent ||
        section.fallbackParagraphs.isNotEmpty;
  }

  _ReviewSourceSection _buildFallbackSourceSection({
    required StudyFileModel file,
    required List<QuestionModel> questions,
    required List<MissedQuizReviewModel> reviews,
  }) {
    final links = reviews
        .map(
          (review) => _ReviewQuestionLink(
            review: review,
            question: _findMatchingQuestion(review, questions),
            quizType: QuizTypeX.fromId(review.questionTypeId),
          ),
        )
        .map(
          (link) => link.copyWith(
            sourceSnippet:
                link.question?.traceability?.sourceRaw.trim().isNotEmpty == true
                ? link.question!.traceability!.sourceRaw.trim()
                : '',
          ),
        )
        .toList(growable: false);

    final keywords = _buildHighlightKeywords(
      topic: widget.topic.topic,
      preview: null,
      links: links,
    );
    final keywordSet = keywords.toSet();
    final standaloneItems = _buildFallbackStandaloneItems(
      text: file.extractedText,
      keywords: keywordSet,
    );
    final fallbackParagraphs = standaloneItems.isEmpty
        ? _extractFallbackParagraphs(
            text: file.extractedText,
            keywords: keywordSet,
          )
        : const <String>[];
    final studyGuide = _buildStudyGuide(
      links: links,
      groupSections: const <_ReviewGroupSection>[],
      standaloneItems: standaloneItems,
      fallbackParagraphs: fallbackParagraphs,
      keywords: keywordSet,
    );

    return _ReviewSourceSection(
      file: file,
      links: links,
      groupSections: const <_ReviewGroupSection>[],
      standaloneItems: standaloneItems,
      studyGuide: studyGuide,
      keywords: keywords,
      fallbackParagraphs: fallbackParagraphs,
      linkedItemIds: const <String>{},
      linkedGroupIds: const <String>{},
    );
  }

  List<_ReviewQuestionLink> _buildOrphanLinks({
    required List<MissedQuizReviewModel> reviews,
    required List<QuestionModel> questions,
  }) {
    return reviews
        .map(
          (review) => _ReviewQuestionLink(
            review: review,
            question: _findMatchingQuestion(review, questions),
            quizType: QuizTypeX.fromId(review.questionTypeId),
          ),
        )
        .map(
          (link) => link.copyWith(
            sourceSnippet:
                link.question?.traceability?.sourceRaw.trim().isNotEmpty == true
                ? link.question!.traceability!.sourceRaw.trim()
                : '',
          ),
        )
        .toList(growable: false);
  }

  QuestionModel? _findMatchingQuestion(
    MissedQuizReviewModel review,
    List<QuestionModel> questions,
  ) {
    for (final question in questions) {
      if (_questionFingerprint(question) == review.id) {
        return question;
      }
    }

    final normalizedReviewQuestion = _normalizeText(review.question);
    for (final question in questions) {
      if (_normalizeText(question.question) == normalizedReviewQuestion) {
        return question;
      }
    }

    for (final question in questions) {
      final normalizedQuestion = _normalizeText(question.question);
      if (normalizedQuestion.contains(normalizedReviewQuestion) ||
          normalizedReviewQuestion.contains(normalizedQuestion)) {
        return question;
      }
    }
    return null;
  }

  String _questionFingerprint(QuestionModel question) {
    return '${question.question}|${question.options.join('|')}|${question.correctIndex}'
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _normalizeText(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  List<String> _buildHighlightKeywords({
    required String topic,
    required SmartQuizPreview? preview,
    required List<_ReviewQuestionLink> links,
  }) {
    final keywords = <String>{..._topicTokens(topic)};

    for (final link in links) {
      final parsedItemId =
          link.question?.traceability?.parsedItemId.trim() ?? '';
      if (parsedItemId.isNotEmpty && preview != null) {
        final matched = preview.enabledItems.where(
          (item) => item.id == parsedItemId,
        );
        for (final item in matched) {
          keywords.addAll(_topicTokens(item.title));
          keywords.addAll(_topicTokens(item.content));
        }
      }

      keywords.addAll(
        _topicTokens(_stripChoiceLabel(link.review.correctAnswer)),
      );
      keywords.addAll(_topicTokens(link.review.question));
    }

    return keywords
        .where((word) => word.length >= 4)
        .take(14)
        .toList(growable: false);
  }

  List<String> _topicTokens(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
        .split(RegExp(r'\s+'))
        .where((token) => token.length >= 4)
        .where((token) => !_highlightStopWords.contains(token))
        .toList(growable: false);
  }

  bool _groupMatches(
    TopicGroup group,
    Set<String> keywords,
    Map<String, ParsedContentItem> itemById,
  ) {
    if (_matchesKeywords(
      '${group.title} ${group.keywords.join(' ')}',
      keywords,
    )) {
      return true;
    }
    for (final itemId in group.itemIds) {
      final item = itemById[itemId];
      if (item != null && _itemMatches(item, keywords)) {
        return true;
      }
    }
    return false;
  }

  bool _itemMatches(ParsedContentItem item, Set<String> keywords) {
    final haystack = '${item.title} ${item.content} ${item.raw}';
    return _matchesKeywords(haystack, keywords);
  }

  bool _matchesKeywords(String value, Set<String> keywords) {
    if (keywords.isEmpty) {
      return false;
    }
    final normalized = _normalizeText(value);
    for (final keyword in keywords) {
      if (normalized.contains(keyword)) {
        return true;
      }
    }
    return false;
  }

  ParsedContentItem? _resolveLinkedItem(
    QuestionModel? question,
    Map<String, ParsedContentItem> itemById,
    List<ParsedContentItem> items,
  ) {
    if (question == null) {
      return null;
    }
    final trace = question.traceability;
    if (trace == null) {
      return null;
    }

    final direct = itemById[trace.parsedItemId.trim()];
    if (direct != null) {
      return direct;
    }

    final sourceRaw = trace.sourceRaw.trim();
    if (sourceRaw.isEmpty) {
      return null;
    }

    for (final item in items) {
      if (item.raw.trim() == sourceRaw ||
          item.displayContent.contains(sourceRaw) ||
          sourceRaw.contains(item.displayContent)) {
        return item;
      }
    }
    return null;
  }

  String _resolveSourceSnippet(_ReviewQuestionLink link) {
    final item = link.sourceItem;
    if (item != null) {
      if (item.content.trim().isNotEmpty) {
        return item.content.trim();
      }
      if (item.raw.trim().isNotEmpty) {
        return item.raw.trim();
      }
    }

    final traceRaw = link.question?.traceability?.sourceRaw.trim() ?? '';
    if (traceRaw.isNotEmpty) {
      return traceRaw;
    }
    return '';
  }

  List<String> _extractFallbackParagraphs({
    required String text,
    required Set<String> keywords,
  }) {
    final paragraphs = text
        .split(RegExp(r'\n\s*\n'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList(growable: false);

    final matching = paragraphs
        .where((paragraph) => _matchesKeywords(paragraph, keywords))
        .toList(growable: false);
    if (matching.isNotEmpty) {
      final refined = <String>[];
      for (final paragraph in matching) {
        final lines = paragraph
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList(growable: false);
        if (lines.length <= 1) {
          refined.add(paragraph);
          continue;
        }
        final matchingLines = lines
            .where((line) => _matchesKeywords(line, keywords))
            .toList(growable: false);
        if (matchingLines.isNotEmpty) {
          refined.addAll(matchingLines);
        } else {
          refined.add(paragraph);
        }
      }
      return refined.take(6).toList(growable: false);
    }
    return const <String>[];
  }

  List<ParsedContentItem> _buildFallbackStandaloneItems({
    required String text,
    required Set<String> keywords,
  }) {
    final lines = text
        .split(RegExp(r'\r?\n+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    final items = <ParsedContentItem>[];

    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final definitionMatch = RegExp(
        r'^(?:[-*\u2022]\s*)?([^:=\-]{2,80})\s*[:=\-]\s*(.+)$',
      ).firstMatch(line);
      if (definitionMatch != null) {
        final term = definitionMatch.group(1)?.trim() ?? '';
        final definition = definitionMatch.group(2)?.trim() ?? '';
        if (term.isNotEmpty && definition.isNotEmpty) {
          items.add(
            ParsedContentItem(
              id: 'fallback-item-$index',
              type: ParsedContentType.termDefinition,
              title: term,
              content: definition,
              raw: line,
              sourceIndex: index,
              confidence: 0.72,
            ),
          );
          continue;
        }
      }

      if (!_matchesKeywords(line, keywords)) {
        continue;
      }
      items.add(
        ParsedContentItem(
          id: 'fallback-item-$index',
          type: ParsedContentType.factualStatement,
          title: '',
          content: line,
          raw: line,
          sourceIndex: index,
          confidence: 0.58,
        ),
      );
    }

    return items.take(12).toList(growable: false);
  }

  List<ParsedContentItem> _prioritizeVisibleItems({
    required List<ParsedContentItem> items,
    required Set<String> linkedItemIds,
    required Set<String> keywords,
    required Set<String> sourceSnippetKeywords,
    required int maxItems,
  }) {
    if (items.isEmpty) {
      return const <ParsedContentItem>[];
    }

    final scored =
        items
            .map(
              (item) => _ScoredParsedItem(
                item: item,
                score: _itemRelevanceScore(
                  item: item,
                  linkedItemIds: linkedItemIds,
                  keywords: keywords,
                  sourceSnippetKeywords: sourceSnippetKeywords,
                ),
              ),
            )
            .toList(growable: false)
          ..sort((left, right) => right.score.compareTo(left.score));

    final selected = <ParsedContentItem>[];
    final seenIds = <String>{};
    for (final entry in scored) {
      if (selected.length >= maxItems) {
        break;
      }
      if (seenIds.add(entry.item.id)) {
        selected.add(entry.item);
      }
    }

    if (selected.isEmpty) {
      return const <ParsedContentItem>[];
    }
    return selected;
  }

  double _itemRelevanceScore({
    required ParsedContentItem item,
    required Set<String> linkedItemIds,
    required Set<String> keywords,
    required Set<String> sourceSnippetKeywords,
  }) {
    final haystack = _normalizeText(
      '${item.title} ${item.content} ${item.raw}',
    );
    final keywordHits = keywords.where(haystack.contains).length;
    final snippetHits = sourceSnippetKeywords.where(haystack.contains).length;

    var score = item.confidence;
    score += keywordHits * 1.2;
    score += snippetHits * 1.5;

    if (linkedItemIds.contains(item.id)) {
      score += 8.0;
    }
    if (item.isStructuredDefinition) {
      score += 1.0;
    }
    if (item.type == ParsedContentType.factualStatement ||
        item.type == ParsedContentType.exampleBased ||
        item.type == ParsedContentType.compareContrast) {
      score += 0.7;
    }
    return score;
  }

  _ReviewStudyGuide _buildStudyGuide({
    required List<_ReviewQuestionLink> links,
    required List<_ReviewGroupSection> groupSections,
    required List<ParsedContentItem> standaloneItems,
    required List<String> fallbackParagraphs,
    required Set<String> keywords,
  }) {
    final allItems = <ParsedContentItem>[
      for (final groupSection in groupSections) ...groupSection.items,
      ...standaloneItems,
    ];

    final keyTerms = <_ReviewTermDefinition>[];
    final termSeen = <String>{};
    for (final item in allItems) {
      final term = _extractTermDefinition(item);
      if (term == null) {
        continue;
      }
      _appendUniqueLine(
        items: keyTerms,
        seen: termSeen,
        key: '${term.term}|${term.definition}',
        value: term,
        limit: 8,
      );
    }

    if (keyTerms.isEmpty) {
      for (final line in <String>[
        ...links.map((link) => link.sourceSnippet),
        ...fallbackParagraphs,
      ]) {
        final match = RegExp(
          r'^([^:=\-]{2,80})\s*[:=\-]\s*(.+)$',
        ).firstMatch(line.trim());
        if (match == null) {
          continue;
        }
        final term = match.group(1)?.trim() ?? '';
        final definition = _clampStudyLine(
          match.group(2)?.trim() ?? '',
          maxChars: 220,
        );
        if (term.isEmpty || definition.isEmpty) {
          continue;
        }
        _appendUniqueLine(
          items: keyTerms,
          seen: termSeen,
          key: '$term|$definition',
          value: _ReviewTermDefinition(term: term, definition: definition),
          limit: 8,
        );
      }
    }

    final importantFacts = <String>[];
    final factSeen = <String>{};
    for (final item in allItems) {
      if (item.isStructuredDefinition) {
        continue;
      }
      final content = _clampStudyLine(item.displayContent, maxChars: 220);
      if (content.length < 20) {
        continue;
      }
      if (!_matchesKeywords('${item.displayTitle} $content', keywords)) {
        continue;
      }
      _appendUniqueLine(
        items: importantFacts,
        seen: factSeen,
        key: content,
        value: content,
        limit: 8,
      );
    }

    final exactSnippets = <String>[];
    final snippetSeen = <String>{};
    for (final link in links) {
      final snippet = _clampStudyLine(link.sourceSnippet, maxChars: 240);
      if (snippet.length < 12) {
        continue;
      }
      _appendUniqueLine(
        items: exactSnippets,
        seen: snippetSeen,
        key: snippet,
        value: snippet,
        limit: 6,
      );
    }

    final summaryPoints = <String>[];
    final summarySeen = <String>{};
    for (final group in groupSections) {
      if (group.items.isEmpty) {
        continue;
      }
      final lead = group.items.first;
      final source = _clampStudyLine(lead.displayContent, maxChars: 170);
      final title = group.group.title.trim();
      final linked = group.isLinked;
      if (!linked && !_matchesKeywords('$title $source', keywords)) {
        continue;
      }
      final line = title.isEmpty ? source : '$title: $source';
      _appendUniqueLine(
        items: summaryPoints,
        seen: summarySeen,
        key: line,
        value: line,
        limit: 6,
      );
      if (summaryPoints.length >= 6) {
        break;
      }
    }

    if (summaryPoints.isEmpty) {
      for (final fact in importantFacts.take(4)) {
        _appendUniqueLine(
          items: summaryPoints,
          seen: summarySeen,
          key: fact,
          value: fact,
          limit: 6,
        );
      }
    }

    if (summaryPoints.isEmpty) {
      for (final paragraph in fallbackParagraphs.take(4)) {
        final line = _clampStudyLine(paragraph, maxChars: 170);
        _appendUniqueLine(
          items: summaryPoints,
          seen: summarySeen,
          key: line,
          value: line,
          limit: 6,
        );
      }
    }

    return _ReviewStudyGuide(
      keyTerms: keyTerms,
      importantFacts: importantFacts,
      exactSnippets: exactSnippets,
      summaryPoints: summaryPoints,
    );
  }

  _ReviewTermDefinition? _extractTermDefinition(ParsedContentItem item) {
    if (!item.isStructuredDefinition) {
      return null;
    }

    final title = item.title.trim();
    final content = _clampStudyLine(item.displayContent, maxChars: 220);
    if (title.isNotEmpty && content.isNotEmpty) {
      return _ReviewTermDefinition(term: title, definition: content);
    }

    final raw = item.raw.trim();
    if (raw.isEmpty) {
      return null;
    }

    final match = RegExp(r'^([^:=\-]{2,80})\s*[:=\-]\s*(.+)$').firstMatch(raw);
    if (match == null) {
      return null;
    }

    final term = match.group(1)?.trim() ?? '';
    final definition = _clampStudyLine(match.group(2) ?? '', maxChars: 220);
    if (term.isEmpty || definition.isEmpty) {
      return null;
    }
    return _ReviewTermDefinition(term: term, definition: definition);
  }

  String _clampStudyLine(String value, {required int maxChars}) {
    final clean = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length <= maxChars) {
      return clean;
    }
    return '${clean.substring(0, maxChars - 3).trimRight()}...';
  }

  void _appendUniqueLine<T>({
    required List<T> items,
    required Set<String> seen,
    required String key,
    required T value,
    required int limit,
  }) {
    if (items.length >= limit) {
      return;
    }
    final normalized = _normalizeText(key);
    if (normalized.isEmpty || seen.contains(normalized)) {
      return;
    }
    seen.add(normalized);
    items.add(value);
  }

  String _stripChoiceLabel(String value) {
    return value.replaceFirst(RegExp(r'^[A-D]\.\s*'), '').trim();
  }

  IconData _iconForQuizType(QuizType? type) {
    switch (type) {
      case QuizType.flashcard:
        return Icons.style_rounded;
      case QuizType.matching:
        return Icons.hub_rounded;
      case QuizType.fillInTheBlanks:
        return Icons.keyboard_rounded;
      case QuizType.evaluation:
        return Icons.edit_note_rounded;
      case QuizType.trueFalse:
        return Icons.toggle_on_rounded;
      case QuizType.multipleResponse:
        return Icons.done_all_rounded;
      case QuizType.identification:
        return Icons.lightbulb_outline_rounded;
      case QuizType.multipleChoice:
      case null:
        return Icons.quiz_rounded;
    }
  }

  String _formatScoreLabel(WeakTopicPerformance topic) {
    final accuracy = (topic.accuracy * 100).toStringAsFixed(0);
    return '$accuracy% accuracy';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Review Notes')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    _buildSummaryCard(theme, colorScheme),
                    const SizedBox(height: 16),
                    if (_errorMessage != null) ...[
                      _buildErrorCard(theme, colorScheme),
                      const SizedBox(height: 16),
                    ],
                    if (_reviews.isEmpty &&
                        _sections.isEmpty &&
                        _orphanLinks.isEmpty)
                      _buildEmptyState(theme, colorScheme)
                    else ...[
                      for (final section in _sections) ...[
                        _buildSourceSectionCard(section, theme, colorScheme),
                        const SizedBox(height: 16),
                      ],
                      if (_orphanLinks.isNotEmpty)
                        _buildOrphanLinksCard(theme, colorScheme),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildSummaryCard(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.34),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.menu_book_rounded,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.topic.topic,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Review the source notes behind your missed quiz questions and weak-topic content.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ReviewChip(
                icon: Icons.error_outline_rounded,
                label: '${_reviews.length} linked question(s)',
              ),
              _ReviewChip(
                icon: Icons.description_outlined,
                label: '${_sections.length} source file(s)',
              ),
              _ReviewChip(
                icon: Icons.insights_rounded,
                label: _formatScoreLabel(widget.topic),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorCard(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: colorScheme.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(_errorMessage ?? '', style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(Icons.task_alt_rounded, color: colorScheme.primary),
          ),
          const SizedBox(height: 14),
          Text(
            'No review notes available yet',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Missed quiz questions with linked source notes will appear here after practice.',
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildSourceSectionCard(
    _ReviewSourceSection section,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  Icons.description_outlined,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      section.file.fileName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Review the source details that were used to create this quiz content.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ReviewChip(
                icon: Icons.link_rounded,
                label: '${section.links.length} quiz link(s)',
              ),
              _ReviewChip(
                icon: Icons.highlight_alt_rounded,
                label:
                    '${section.groupSections.length + section.standaloneItems.length} key note point(s)',
              ),
            ],
          ),
          if (section.studyGuide.hasContent) ...[
            const SizedBox(height: 18),
            _buildStudyGuideCard(section, theme, colorScheme),
          ],
          if (section.links.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'Quiz-based review',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            ...section.links.map(
              (link) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _buildQuestionLinkCard(link, theme, colorScheme),
              ),
            ),
          ],
          if (section.groupSections.isNotEmpty ||
              section.standaloneItems.isNotEmpty ||
              section.fallbackParagraphs.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Important source content',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            ...section.groupSections.map(
              (groupSection) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _buildGroupSectionCard(
                  section: section,
                  groupSection: groupSection,
                  theme: theme,
                  colorScheme: colorScheme,
                ),
              ),
            ),
            ...section.standaloneItems.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _buildSourceItemCard(
                  item: item,
                  theme: theme,
                  colorScheme: colorScheme,
                  keywords: section.keywords,
                  isLinked: section.linkedItemIds.contains(item.id),
                  isWeakTopic: _itemMatches(item, section.keywords.toSet()),
                ),
              ),
            ),
            ...section.fallbackParagraphs.map(
              (paragraph) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _buildFallbackParagraphCard(
                  paragraph: paragraph,
                  theme: theme,
                  colorScheme: colorScheme,
                  keywords: section.keywords,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStudyGuideCard(
    _ReviewSourceSection section,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final guide = section.studyGuide;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.26),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_stories_rounded, color: colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Weak-topic study guide',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Focused only on source content linked to ${widget.topic.topic} and your missed quiz items.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (guide.keyTerms.isNotEmpty)
                _ReviewChip(
                  icon: Icons.bookmark_outline_rounded,
                  label: '${guide.keyTerms.length} key term(s)',
                ),
              if (guide.importantFacts.isNotEmpty)
                _ReviewChip(
                  icon: Icons.lightbulb_outline_rounded,
                  label: '${guide.importantFacts.length} fact(s)',
                ),
              if (guide.exactSnippets.isNotEmpty)
                _ReviewChip(
                  icon: Icons.link_rounded,
                  label: '${guide.exactSnippets.length} exact source line(s)',
                ),
            ],
          ),
          if (guide.keyTerms.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Key terms and definitions',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ...guide.keyTerms.map(
              (term) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildHighlightedText(
                        text: term.term,
                        keywords: section.keywords,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                        colorScheme: colorScheme,
                      ),
                      const SizedBox(height: 4),
                      _buildHighlightedText(
                        text: term.definition,
                        keywords: section.keywords,
                        style: theme.textTheme.bodyMedium,
                        colorScheme: colorScheme,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (guide.importantFacts.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Important facts and explanations',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ...guide.importantFacts.map(
              (fact) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.push_pin_rounded,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildHighlightedText(
                        text: fact,
                        keywords: section.keywords,
                        style: theme.textTheme.bodyMedium,
                        colorScheme: colorScheme,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (guide.exactSnippets.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Exact source lines tied to missed quiz items',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ...guide.exactSnippets.map(
              (snippet) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _buildHighlightedPanel(
                  text: snippet,
                  keywords: section.keywords,
                  theme: theme,
                  colorScheme: colorScheme,
                ),
              ),
            ),
          ],
          if (guide.summaryPoints.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Quick review points',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ...guide.summaryPoints.map(
              (point) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildHighlightedText(
                        text: point,
                        keywords: section.keywords,
                        style: theme.textTheme.bodyMedium,
                        colorScheme: colorScheme,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuestionLinkCard(
    _ReviewQuestionLink link,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final type = link.quizType ?? QuizTypeX.fromId(link.review.questionTypeId);
    final lastAnswer = (link.review.lastUserAnswer ?? '').trim();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.64),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ReviewChip(
                icon: _iconForQuizType(type),
                label: type?.label ?? 'Quiz',
              ),
              _ReviewChip(
                icon: Icons.auto_awesome_rounded,
                label: 'Used in quiz',
              ),
              if (link.review.missedAttempts > 1)
                _ReviewChip(
                  icon: Icons.priority_high_rounded,
                  label: 'Commonly missed',
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            link.review.question,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          _buildAnswerPanel(
            label: 'Correct answer',
            value: link.review.correctAnswer,
            backgroundColor: colorScheme.primaryContainer.withValues(
              alpha: 0.6,
            ),
            textColor: colorScheme.onPrimaryContainer,
            theme: theme,
          ),
          if (lastAnswer.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildAnswerPanel(
              label: 'Your last answer',
              value: lastAnswer,
              backgroundColor: colorScheme.errorContainer.withValues(
                alpha: 0.6,
              ),
              textColor: colorScheme.onErrorContainer,
              theme: theme,
            ),
          ],
          if (link.sourceSnippet.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Exact source lines for this missed item',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            _buildHighlightedPanel(
              text: link.sourceSnippet,
              keywords: _buildHighlightKeywords(
                topic: widget.topic.topic,
                preview: null,
                links: [link],
              ),
              theme: theme,
              colorScheme: colorScheme,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGroupSectionCard({
    required _ReviewSourceSection section,
    required _ReviewGroupSection groupSection,
    required ThemeData theme,
    required ColorScheme colorScheme,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.44),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                groupSection.group.title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (groupSection.isLinked)
                _ReviewChip(icon: Icons.link_rounded, label: 'Used in quiz'),
              _ReviewChip(
                icon: Icons.format_list_bulleted_rounded,
                label: '${groupSection.items.length} note point(s)',
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...groupSection.items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _buildSourceItemCard(
                item: item,
                theme: theme,
                colorScheme: colorScheme,
                keywords: section.keywords,
                isLinked:
                    section.linkedItemIds.contains(item.id) ||
                    section.linkedGroupIds.contains(groupSection.group.id),
                isWeakTopic: _itemMatches(item, section.keywords.toSet()),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceItemCard({
    required ParsedContentItem item,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required List<String> keywords,
    required bool isLinked,
    required bool isWeakTopic,
  }) {
    final badges = <Widget>[
      _ReviewChip(icon: Icons.category_rounded, label: item.type.label),
    ];
    if (item.isStructuredDefinition) {
      badges.add(
        _ReviewChip(icon: Icons.bookmark_outline_rounded, label: 'Key term'),
      );
    }
    if (isLinked) {
      badges.add(_ReviewChip(icon: Icons.link_rounded, label: 'Used in quiz'));
    }
    if (isWeakTopic) {
      badges.add(
        _ReviewChip(
          icon: Icons.warning_amber_rounded,
          label: 'Weak-topic focus',
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: badges),
          const SizedBox(height: 10),
          if (item.title.trim().isNotEmpty) ...[
            _buildHighlightedText(
              text: item.displayTitle,
              keywords: keywords,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
              colorScheme: colorScheme,
            ),
            const SizedBox(height: 6),
          ],
          _buildHighlightedText(
            text: item.displayContent,
            keywords: keywords,
            style: theme.textTheme.bodyMedium,
            colorScheme: colorScheme,
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackParagraphCard({
    required String paragraph,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required List<String> keywords,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _ReviewChip(
            icon: Icons.notes_rounded,
            label: 'Source text used for the quiz',
          ),
          const SizedBox(height: 10),
          _buildHighlightedText(
            text: paragraph,
            keywords: keywords,
            style: theme.textTheme.bodyMedium,
            colorScheme: colorScheme,
          ),
        ],
      ),
    );
  }

  Widget _buildOrphanLinksCard(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Linked quiz notes',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'These quiz items are linked by trace data even when a full source file preview is not available.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          ..._orphanLinks.map(
            (link) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _buildQuestionLinkCard(link, theme, colorScheme),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnswerPanel({
    required String label,
    required String value,
    required Color backgroundColor,
    required Color textColor,
    required ThemeData theme,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: textColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(color: textColor),
          ),
        ],
      ),
    );
  }

  Widget _buildHighlightedPanel({
    required String text,
    required List<String> keywords,
    required ThemeData theme,
    required ColorScheme colorScheme,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
      ),
      child: _buildHighlightedText(
        text: text,
        keywords: keywords,
        style: theme.textTheme.bodyMedium,
        colorScheme: colorScheme,
      ),
    );
  }

  Widget _buildHighlightedText({
    required String text,
    required List<String> keywords,
    required TextStyle? style,
    required ColorScheme colorScheme,
  }) {
    final spans = _highlightedSpans(
      text: text,
      keywords: keywords,
      baseStyle: style,
      colorScheme: colorScheme,
    );
    return SelectableText.rich(TextSpan(children: spans));
  }

  List<InlineSpan> _highlightedSpans({
    required String text,
    required List<String> keywords,
    required TextStyle? baseStyle,
    required ColorScheme colorScheme,
  }) {
    final filtered = keywords
        .map((keyword) => keyword.trim())
        .where((keyword) => keyword.length >= 4)
        .toSet()
        .toList(growable: false);
    if (text.trim().isEmpty || filtered.isEmpty) {
      return [TextSpan(text: text, style: baseStyle)];
    }

    final pattern = RegExp(
      filtered.map(RegExp.escape).join('|'),
      caseSensitive: false,
    );
    final spans = <InlineSpan>[];
    var start = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > start) {
        spans.add(
          TextSpan(text: text.substring(start, match.start), style: baseStyle),
        );
      }
      spans.add(
        TextSpan(
          text: text.substring(match.start, match.end),
          style: (baseStyle ?? const TextStyle()).copyWith(
            fontWeight: FontWeight.w700,
            backgroundColor: colorScheme.primaryContainer.withValues(
              alpha: 0.85,
            ),
            color: colorScheme.onPrimaryContainer,
          ),
        ),
      );
      start = match.end;
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start), style: baseStyle));
    }
    return spans;
  }
}

class _ReviewSourceSection {
  const _ReviewSourceSection({
    required this.file,
    required this.links,
    required this.groupSections,
    required this.standaloneItems,
    required this.studyGuide,
    required this.keywords,
    required this.fallbackParagraphs,
    required this.linkedItemIds,
    required this.linkedGroupIds,
  });

  final StudyFileModel file;
  final List<_ReviewQuestionLink> links;
  final List<_ReviewGroupSection> groupSections;
  final List<ParsedContentItem> standaloneItems;
  final _ReviewStudyGuide studyGuide;
  final List<String> keywords;
  final List<String> fallbackParagraphs;
  final Set<String> linkedItemIds;
  final Set<String> linkedGroupIds;
}

class _ReviewStudyGuide {
  const _ReviewStudyGuide({
    required this.keyTerms,
    required this.importantFacts,
    required this.exactSnippets,
    required this.summaryPoints,
  });

  final List<_ReviewTermDefinition> keyTerms;
  final List<String> importantFacts;
  final List<String> exactSnippets;
  final List<String> summaryPoints;

  bool get hasContent =>
      keyTerms.isNotEmpty ||
      importantFacts.isNotEmpty ||
      exactSnippets.isNotEmpty ||
      summaryPoints.isNotEmpty;
}

class _ReviewTermDefinition {
  const _ReviewTermDefinition({required this.term, required this.definition});

  final String term;
  final String definition;
}

class _ScoredParsedItem {
  const _ScoredParsedItem({required this.item, required this.score});

  final ParsedContentItem item;
  final double score;
}

class _ReviewGroupSection {
  const _ReviewGroupSection({
    required this.group,
    required this.items,
    required this.isLinked,
  });

  final TopicGroup group;
  final List<ParsedContentItem> items;
  final bool isLinked;
}

class _ReviewQuestionLink {
  const _ReviewQuestionLink({
    required this.review,
    required this.question,
    required this.quizType,
    this.sourceItem,
    this.sourceSnippet = '',
  });

  final MissedQuizReviewModel review;
  final QuestionModel? question;
  final QuizType? quizType;
  final ParsedContentItem? sourceItem;
  final String sourceSnippet;

  _ReviewQuestionLink copyWith({
    MissedQuizReviewModel? review,
    QuestionModel? question,
    QuizType? quizType,
    ParsedContentItem? sourceItem,
    String? sourceSnippet,
  }) {
    return _ReviewQuestionLink(
      review: review ?? this.review,
      question: question ?? this.question,
      quizType: quizType ?? this.quizType,
      sourceItem: sourceItem ?? this.sourceItem,
      sourceSnippet: sourceSnippet ?? this.sourceSnippet,
    );
  }
}

class _ReviewChip extends StatelessWidget {
  const _ReviewChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(icon, size: 16, color: colorScheme.primary),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.5,
            ),
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              softWrap: true,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const Set<String> _highlightStopWords = <String>{
  'about',
  'after',
  'again',
  'also',
  'because',
  'before',
  'being',
  'between',
  'could',
  'does',
  'from',
  'have',
  'into',
  'just',
  'more',
  'most',
  'only',
  'over',
  'same',
  'should',
  'such',
  'than',
  'that',
  'their',
  'there',
  'these',
  'they',
  'this',
  'those',
  'under',
  'used',
  'what',
  'when',
  'where',
  'which',
  'while',
  'with',
  'your',
};
