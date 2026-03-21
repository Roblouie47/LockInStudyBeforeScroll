import 'package:flutter/services.dart';

import '../models/quiz_type.dart';
import '../smart_quiz/smart_quiz_models.dart';

class QuizGenerationFeedbackService {
  const QuizGenerationFeedbackService._();

  static const String weakContentMessage =
      "We couldn't generate a quiz from this content yet. Please add clearer, more detailed, or better-structured text.";
  static const String weakContentStatus =
      'Add more readable text, clearer terms and definitions, or cleaner bullet points, then try again.';
  static const String unreadableContentMessage =
      "We couldn't read enough usable text to generate a quiz. Please add more readable text or choose a clearer file.";
  static const String insufficientQuestionsMessage =
      "We couldn't generate enough reliable quiz items from this content yet. Please add clearer terms, definitions, or better-structured notes.";
  static const String previewFailureMessage =
      "We couldn't build a reliable quiz preview from this content yet. Please add clearer, more detailed, or better-structured text.";
  static const String genericGenerationFailureMessage =
      'Something went wrong while generating your quiz. Please try again.';
  static const String saveFailureMessage =
      "We couldn't finish saving your quiz right now. Please try again.";

  static bool previewHasUsableContent(SmartQuizPreview? preview) {
    if (preview == null) {
      return false;
    }

    final enabledItems = preview.enabledItems;
    if (enabledItems.isEmpty) {
      return false;
    }

    final signalCount = _signalItemCount(enabledItems, minConfidence: 0.36);
    final fallbackReadyCount = _exactFallbackReadyItemCount(
      enabledItems,
      minConfidence: 0.36,
    );
    final groupedSignalCount = _groupedSignalCount(
      preview,
      minConfidence: 0.36,
    );
    final confirmedGroups = _confirmedGroupCount(preview, minConfidence: 0.36);

    if (preview.estimatedQuestionCount > 0) {
      return signalCount > 0 ||
          fallbackReadyCount > 0 ||
          groupedSignalCount >= 2 ||
          confirmedGroups >= 1;
    }

    return signalCount >= 1 ||
        fallbackReadyCount >= 2 ||
        groupedSignalCount >= 2 ||
        confirmedGroups >= 1;
  }

  static bool previewLooksReady(SmartQuizPreview? preview) {
    if (!previewHasUsableContent(preview)) {
      return false;
    }

    final enabledItems = preview!.enabledItems;
    final averageConfidence = _averageConfidence(enabledItems);
    final strongSignalCount = _signalItemCount(
      enabledItems,
      minConfidence: 0.62,
    );
    final moderateSignalCount = _signalItemCount(
      enabledItems,
      minConfidence: 0.46,
    );
    final strongFallbackCount = _exactFallbackReadyItemCount(
      enabledItems,
      minConfidence: 0.6,
    );
    final moderateFallbackCount = _exactFallbackReadyItemCount(
      enabledItems,
      minConfidence: 0.44,
    );
    final groupedSignalCount = _groupedSignalCount(
      preview,
      minConfidence: 0.44,
    );
    final confirmedGroups = _confirmedGroupCount(preview, minConfidence: 0.44);

    if (strongSignalCount >= 2 || strongFallbackCount >= 2) {
      return true;
    }
    if (strongSignalCount >= 1 &&
        preview.estimatedQuestionCount >= 1 &&
        averageConfidence >= 0.72) {
      return true;
    }
    if (strongFallbackCount >= 1 &&
        preview.estimatedQuestionCount >= 1 &&
        averageConfidence >= 0.66) {
      return true;
    }
    if (moderateSignalCount >= 2 &&
        preview.estimatedQuestionCount >= 1 &&
        averageConfidence >= 0.44) {
      return true;
    }
    if (moderateFallbackCount >= 2 &&
        preview.estimatedQuestionCount >= 1 &&
        averageConfidence >= 0.4) {
      return true;
    }
    if (confirmedGroups >= 1 && groupedSignalCount >= 2) {
      return true;
    }
    if (confirmedGroups >= 1 && moderateFallbackCount >= 2) {
      return true;
    }

    if (averageConfidence >= 0.58 &&
        preview.estimatedQuestionCount >= 2 &&
        (moderateSignalCount >= 1 ||
            groupedSignalCount >= 3 ||
            moderateFallbackCount >= 2)) {
      return true;
    }

    return preview.estimatedQuestionCount == 0 &&
        averageConfidence >= 0.6 &&
        moderateFallbackCount >= 2;
  }

  static int minimumAcceptedQuestionCount(
    SmartQuizPreview? preview, {
    required int requestedCount,
  }) {
    if (requestedCount <= 0 || !previewHasUsableContent(preview)) {
      return 0;
    }

    final enabledItems = preview!.enabledItems;
    final reliableSignalCount = _signalItemCount(
      enabledItems,
      minConfidence: 0.48,
    );
    final fallbackReadyCount = _exactFallbackReadyItemCount(
      enabledItems,
      minConfidence: 0.46,
    );
    final confirmedGroups = _confirmedGroupCount(preview, minConfidence: 0.48);
    final groupedSignalCount = _groupedSignalCount(
      preview,
      minConfidence: 0.48,
    );
    final signalBackedFloor =
        reliableSignalCount + (confirmedGroups > 0 ? 1 : 0);
    final groupedFloor = groupedSignalCount >= 3 ? 2 : 0;
    final fallbackFloor = fallbackReadyCount >= 2 ? 2 : fallbackReadyCount;
    final floor = [signalBackedFloor, groupedFloor, fallbackFloor]
        .reduce((left, right) => left > right ? left : right)
        .clamp(1, requestedCount)
        .toInt();
    final previewBound = preview.estimatedQuestionCount > 0
        ? preview.estimatedQuestionCount.clamp(1, requestedCount).toInt()
        : fallbackReadyCount.clamp(1, requestedCount).toInt();

    return previewBound < floor ? previewBound : floor;
  }

  static String insufficientQuestionsForTypesMessage({
    required Map<QuizType, int> requested,
    required Map<QuizType, int> available,
  }) {
    final shortfalls = requested.entries
        .map((entry) {
          final produced = available[entry.key] ?? 0;
          return (type: entry.key, requested: entry.value, available: produced);
        })
        .where((entry) => entry.available < entry.requested)
        .toList(growable: false);
    if (shortfalls.isEmpty) {
      return insufficientQuestionsMessage;
    }

    final detail = shortfalls
        .map(
          (entry) =>
              '${entry.type.label} (${entry.available}/${entry.requested})',
        )
        .join(', ');
    return "This source can safely support $detail right now. Review the available limits for those quiz types, lower the requested counts, or add more structured source text.";
  }

  static String messageForError(Object error) {
    final normalized = _normalizeError(error);
    if (error is StateError &&
        normalized.startsWith(
          "we couldn't generate enough reliable items for",
        )) {
      return error.message;
    }
    if (normalized.contains('gpt4all')) {
      return error is StateError
          ? error.message
          : genericGenerationFailureMessage;
    }
    if (normalized.contains('no text content found') ||
        normalized.contains('not enough usable text') ||
        normalized.contains('could not read text')) {
      return unreadableContentMessage;
    }
    if (normalized.contains('unable to generate enough questions') ||
        normalized.contains('reliable quiz items')) {
      return insufficientQuestionsMessage;
    }
    if (normalized.contains('too short or repetitive') ||
        normalized.contains('source is unclear') ||
        normalized.contains('better-structured') ||
        normalized.contains('clearer terms')) {
      return weakContentMessage;
    }
    return genericGenerationFailureMessage;
  }

  static String statusForError(Object error) {
    final message = messageForError(error);
    if (message == unreadableContentMessage) {
      return unreadableContentMessage;
    }
    if (message == insufficientQuestionsMessage ||
        message.startsWith("We couldn't generate enough reliable items for") ||
        message == weakContentMessage) {
      return weakContentStatus;
    }
    return genericGenerationFailureMessage;
  }

  static String messageForUnexpectedError(Object error) {
    final normalized = _normalizeError(error);
    if (error is PlatformException ||
        normalized.contains('platformexception') ||
        normalized.contains('database') ||
        normalized.contains('sqlite') ||
        normalized.contains('channel') ||
        normalized.contains('insertnote') ||
        normalized.contains('insertquestion') ||
        normalized.contains('insertstudyfile')) {
      return saveFailureMessage;
    }
    if (normalized.contains('could not finish refreshing') ||
        normalized.contains('setstate') ||
        normalized.contains('mounted')) {
      return 'Your quiz was generated, but the screen could not finish refreshing. Reopen the quiz list to continue.';
    }
    return genericGenerationFailureMessage;
  }

  static String statusForUnexpectedError(Object error) {
    final message = messageForUnexpectedError(error);
    if (message == saveFailureMessage) {
      return saveFailureMessage;
    }
    if (message.startsWith('Your quiz was generated')) {
      return 'Quiz generated. Reopen the quiz list if the latest set is not visible yet.';
    }
    return genericGenerationFailureMessage;
  }

  static String debugSummaryForError(Object error) {
    if (error is StateError) {
      return error.message.trim();
    }
    if (error is PlatformException) {
      final parts = <String>[
        error.code.trim(),
        if (error.message != null && error.message!.trim().isNotEmpty)
          error.message!.trim(),
      ];
      return parts.join(': ');
    }
    return '$error'.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _normalizeError(Object error) {
    if (error is StateError) {
      return error.message.trim().toLowerCase();
    }
    return '$error'.trim().toLowerCase();
  }

  static int _signalItemCount(
    List<ParsedContentItem> items, {
    required double minConfidence,
  }) {
    return items
        .where((item) => item.confidence >= minConfidence)
        .where(
          (item) =>
              item.type == ParsedContentType.termDefinition ||
              item.type == ParsedContentType.bulletTermDefinition ||
              item.type == ParsedContentType.factualStatement ||
              item.type == ParsedContentType.questionAnswer ||
              item.type == ParsedContentType.compareContrast ||
              item.type == ParsedContentType.exampleBased,
        )
        .length;
  }

  static int _exactFallbackReadyItemCount(
    List<ParsedContentItem> items, {
    required double minConfidence,
  }) {
    return items
        .where((item) => item.confidence >= minConfidence)
        .where(
          (item) =>
              item.isStructuredDefinition ||
              item.type == ParsedContentType.factualStatement ||
              item.type == ParsedContentType.questionAnswer ||
              item.type == ParsedContentType.compareContrast ||
              item.type == ParsedContentType.exampleBased ||
              item.type == ParsedContentType.groupedItem ||
              item.type == ParsedContentType.enumerationItem,
        )
        .where(
          (item) =>
              item.displayContent.trim().length >= 6 ||
              item.raw.trim().length >= 10,
        )
        .length;
  }

  static int _groupedSignalCount(
    SmartQuizPreview preview, {
    required double minConfidence,
  }) {
    final confirmedGroupIds = preview.groups
        .where(
          (group) =>
              group.isConfirmed &&
              group.itemIds.length >= 2 &&
              group.confidence >= minConfidence,
        )
        .map((group) => group.id)
        .toSet();

    return preview.enabledItems
        .where((item) => item.confidence >= minConfidence)
        .where(
          (item) =>
              (item.type == ParsedContentType.groupedItem ||
                  item.type == ParsedContentType.enumerationItem) &&
              item.groupId != null &&
              confirmedGroupIds.contains(item.groupId),
        )
        .length;
  }

  static int _confirmedGroupCount(
    SmartQuizPreview preview, {
    required double minConfidence,
  }) {
    return preview.groups
        .where(
          (group) =>
              group.isConfirmed &&
              group.itemIds.length >= 2 &&
              group.confidence >= minConfidence,
        )
        .length;
  }

  static double _averageConfidence(List<ParsedContentItem> items) {
    if (items.isEmpty) {
      return 0.0;
    }
    final total = items.fold<double>(0, (sum, item) => sum + item.confidence);
    return total / items.length;
  }
}
