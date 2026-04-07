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

  static bool _isUserFacingStateErrorMessage(String normalizedMessage) {
    return normalizedMessage.startsWith(
          "we couldn't generate enough reliable items for",
        ) ||
        normalizedMessage.startsWith('this source can safely support') ||
        normalizedMessage.startsWith('ai-only mode is on') ||
        normalizedMessage.startsWith('ai-only mode is blocked by security policy');
  }

  static bool previewHasUsableContent(SmartQuizPreview? preview) {
    if (preview == null) {
      return false;
    }

    final enabledRecords = preview.enabledRecords;
    if (enabledRecords.isEmpty) {
      return false;
    }

    final signalCount = _signalRecordCount(enabledRecords, minConfidence: 0.36);
    final fallbackReadyCount = _fallbackReadyRecordCount(
      enabledRecords,
      minConfidence: 0.36,
    );
    final groupedSignalCount = _groupedRecordCount(
      enabledRecords,
      minConfidence: 0.36,
    );
    final confirmedGroups = _groupedRecordCount(
      enabledRecords,
      minConfidence: 0.36,
    );
    final coverageReady =
        preview.coverage.coveredLineCount >= 2 ||
        (preview.coverage.coverageRatio >= 0.22 &&
            (signalCount > 0 || groupedSignalCount > 0));

    if (preview.estimatedQuestionCount > 0) {
      return signalCount > 0 ||
          fallbackReadyCount > 0 ||
          groupedSignalCount >= 2 ||
          confirmedGroups >= 1 ||
          coverageReady;
    }

    return signalCount >= 1 ||
        fallbackReadyCount >= 2 ||
        groupedSignalCount >= 2 ||
        confirmedGroups >= 1 ||
        coverageReady;
  }

  static bool previewLooksReady(SmartQuizPreview? preview) {
    if (!previewHasUsableContent(preview)) {
      return false;
    }

    final enabledRecords = preview!.enabledRecords;
    final averageConfidence = _averageRecordConfidence(enabledRecords);
    final strongSignalCount = _signalRecordCount(
      enabledRecords,
      minConfidence: 0.62,
    );
    final moderateSignalCount = _signalRecordCount(
      enabledRecords,
      minConfidence: 0.46,
    );
    final strongFallbackCount = _fallbackReadyRecordCount(
      enabledRecords,
      minConfidence: 0.6,
    );
    final moderateFallbackCount = _fallbackReadyRecordCount(
      enabledRecords,
      minConfidence: 0.44,
    );
    final groupedSignalCount = _groupedRecordCount(
      enabledRecords,
      minConfidence: 0.44,
    );
    final confirmedGroups = _groupedRecordCount(
      enabledRecords,
      minConfidence: 0.44,
    );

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

    final enabledRecords = preview!.enabledRecords;
    final reliableSignalCount = _signalRecordCount(
      enabledRecords,
      minConfidence: 0.48,
    );
    final fallbackReadyCount = _fallbackReadyRecordCount(
      enabledRecords,
      minConfidence: 0.46,
    );
    final confirmedGroups = _groupedRecordCount(
      enabledRecords,
      minConfidence: 0.48,
    );
    final groupedSignalCount = _groupedRecordCount(
      enabledRecords,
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
    if (error is StateError && _isUserFacingStateErrorMessage(normalized)) {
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
    if (message.startsWith('AI-only mode')) {
      return message;
    }
    if (message == insufficientQuestionsMessage ||
        message.startsWith("We couldn't generate enough reliable items for") ||
        message.startsWith('This source can safely support') ||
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

  static int _signalRecordCount(
    List<StructuredQuizRecord> records, {
    required double minConfidence,
  }) {
    return records
        .where((record) => record.confidence >= minConfidence)
        .where(
          (record) =>
              record.type == StructuredRecordType.termDefinition ||
              record.type == StructuredRecordType.acronymMeaning ||
              record.type == StructuredRecordType.conceptExplanation ||
              record.type == StructuredRecordType.functionPurpose ||
              record.type == StructuredRecordType.statementFact ||
              record.type == StructuredRecordType.truthStatement ||
              record.type == StructuredRecordType.questionAnswer ||
              record.type == StructuredRecordType.compareContrast ||
              record.type == StructuredRecordType.causeEffect ||
              record.type == StructuredRecordType.promptKeyPoints,
        )
        .length;
  }

  static int _fallbackReadyRecordCount(
    List<StructuredQuizRecord> records, {
    required double minConfidence,
  }) {
    return records
        .where((record) => record.confidence >= minConfidence)
        .where(
          (record) =>
              record.type == StructuredRecordType.termDefinition ||
              record.type == StructuredRecordType.acronymMeaning ||
              record.type == StructuredRecordType.conceptExplanation ||
              record.type == StructuredRecordType.functionPurpose ||
              record.type == StructuredRecordType.statementFact ||
              record.type == StructuredRecordType.truthStatement ||
              record.type == StructuredRecordType.questionAnswer ||
              record.type == StructuredRecordType.compareContrast ||
              record.type == StructuredRecordType.causeEffect ||
              record.type == StructuredRecordType.categoryItems ||
              record.type == StructuredRecordType.processSteps ||
              record.type == StructuredRecordType.matchingPairs ||
              record.type == StructuredRecordType.promptKeyPoints,
        )
        .where(
          (record) =>
              record.content.trim().length >= 6 ||
              record.sourceRaw.trim().length >= 10,
        )
        .length;
  }

  static int _groupedRecordCount(
    List<StructuredQuizRecord> records, {
    required double minConfidence,
  }) {
    return records
        .where((record) => record.confidence >= minConfidence)
        .where(
          (record) =>
              record.type == StructuredRecordType.categoryItems ||
              record.type == StructuredRecordType.processSteps ||
              record.type == StructuredRecordType.matchingPairs,
        )
        .length;
  }

  static double _averageRecordConfidence(List<StructuredQuizRecord> records) {
    if (records.isEmpty) {
      return 0.0;
    }
    final total = records.fold<double>(
      0,
      (sum, record) => sum + record.confidence,
    );
    return total / records.length;
  }
}
