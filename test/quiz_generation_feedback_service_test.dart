import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockin_study_before_scroll/core/services/quiz_generation_feedback_service.dart';
import 'package:lockin_study_before_scroll/core/smart_quiz/smart_quiz_models.dart';

void main() {
  test('maps unclear internal generation text to a clear English message', () {
    final message = QuizGenerationFeedbackService.messageForError(
      StateError(
        'Generation stopped because the source is unclear. Add cleaner or more detailed text and try again.',
      ),
    );

    expect(
      message,
      "We couldn't generate a quiz from this content yet. Please add clearer, more detailed, or better-structured text.",
    );
  });

  test('keeps requested-type shortfall errors user-facing and non-generic', () {
    final message = QuizGenerationFeedbackService.messageForError(
      StateError(
        'This source can safely support Matching (3/10) right now. Review the available limits for those quiz types, lower the requested counts, or add more structured source text.',
      ),
    );

    expect(
      message,
      startsWith('This source can safely support Matching (3/10) right now.'),
    );
    expect(
      QuizGenerationFeedbackService.statusForError(
        StateError(message),
      ),
      QuizGenerationFeedbackService.weakContentStatus,
    );
  });

  test('keeps AI-only policy state errors user-facing and non-generic', () {
    final message = QuizGenerationFeedbackService.messageForError(
      StateError(
        'AI-only mode is blocked by security policy: loopback endpoint is not trusted. Turn AI-only off or update the trusted local AI configuration.',
      ),
    );

    expect(
      message,
      startsWith('AI-only mode is blocked by security policy:'),
    );
    expect(
      QuizGenerationFeedbackService.statusForError(
        StateError(message),
      ),
      startsWith('AI-only mode is blocked by security policy:'),
    );
  });

  test('rejects weak previews before Step 4 generation', () {
    final preview = SmartQuizPreview(
      fingerprint: 'weak',
      rawText: 'abc',
      normalizedText: 'abc',
      items: const [
        ParsedContentItem(
          id: 'weak-1',
          type: ParsedContentType.unknown,
          title: 'abc',
          content: 'abc',
          raw: 'abc',
          sourceIndex: 0,
          confidence: 0.18,
        ),
      ],
      groups: const [],
      records: const [],
      estimatedQuestionCount: 0,
      averageConfidence: 0.18,
    );

    expect(QuizGenerationFeedbackService.previewLooksReady(preview), isFalse);
  });

  test('accepts structured previews with enough reliable content', () {
    final preview = SmartQuizPreview(
      fingerprint: 'strong',
      rawText: 'Sender - source of the message\nReceiver - gets the message',
      normalizedText:
          'Sender - source of the message\nReceiver - gets the message',
      items: const [
        ParsedContentItem(
          id: 'term-1',
          type: ParsedContentType.termDefinition,
          title: 'Sender',
          content: 'source of the message',
          raw: 'Sender - source of the message',
          sourceIndex: 0,
          confidence: 0.84,
        ),
        ParsedContentItem(
          id: 'term-2',
          type: ParsedContentType.termDefinition,
          title: 'Receiver',
          content: 'gets the message',
          raw: 'Receiver - gets the message',
          sourceIndex: 1,
          confidence: 0.8,
        ),
        ParsedContentItem(
          id: 'fact-1',
          type: ParsedContentType.factualStatement,
          title: 'Feedback',
          content: 'Feedback helps the speaker adjust the message.',
          raw: 'Feedback helps the speaker adjust the message.',
          sourceIndex: 2,
          confidence: 0.76,
        ),
      ],
      groups: const [],
      records: const [
        StructuredQuizRecord(
          id: 'record-1',
          sourceRaw: 'Sender - source of the message',
          sourceIndex: 0,
          type: StructuredRecordType.termDefinition,
          title: 'Sender',
          content: 'source of the message',
          confidence: 0.84,
          fields: {'term': 'Sender', 'definition': 'source of the message'},
        ),
        StructuredQuizRecord(
          id: 'record-2',
          sourceRaw: 'Receiver - gets the message',
          sourceIndex: 1,
          type: StructuredRecordType.termDefinition,
          title: 'Receiver',
          content: 'gets the message',
          confidence: 0.8,
          fields: {'term': 'Receiver', 'definition': 'gets the message'},
        ),
        StructuredQuizRecord(
          id: 'record-3',
          sourceRaw: 'Feedback helps the speaker adjust the message.',
          sourceIndex: 2,
          type: StructuredRecordType.statementFact,
          title: 'Feedback',
          content: 'Feedback helps the speaker adjust the message.',
          confidence: 0.76,
          fields: {
            'statement': 'Feedback helps the speaker adjust the message.',
            'truth_value': true,
            'primary_term': 'Feedback',
          },
        ),
      ],
      estimatedQuestionCount: 4,
      averageConfidence: 0.8,
    );

    expect(QuizGenerationFeedbackService.previewLooksReady(preview), isTrue);
  });

  test('accepts small but valid previews without requiring extra text', () {
    final preview = SmartQuizPreview(
      fingerprint: 'short-valid',
      rawText: 'Communication - process of sharing information',
      normalizedText: 'Communication - process of sharing information',
      items: const [
        ParsedContentItem(
          id: 'term-1',
          type: ParsedContentType.termDefinition,
          title: 'Communication',
          content: 'process of sharing information',
          raw: 'Communication - process of sharing information',
          sourceIndex: 0,
          confidence: 0.9,
        ),
      ],
      groups: const [],
      records: const [
        StructuredQuizRecord(
          id: 'record-short',
          sourceRaw: 'Communication - process of sharing information',
          sourceIndex: 0,
          type: StructuredRecordType.termDefinition,
          title: 'Communication',
          content: 'process of sharing information',
          confidence: 0.9,
          fields: {
            'term': 'Communication',
            'definition': 'process of sharing information',
          },
        ),
      ],
      estimatedQuestionCount: 1,
      averageConfidence: 0.9,
    );

    expect(QuizGenerationFeedbackService.previewLooksReady(preview), isTrue);
    expect(
      QuizGenerationFeedbackService.minimumAcceptedQuestionCount(
        preview,
        requestedCount: 10,
      ),
      1,
    );
  });

  test('accepts factual previews even when the estimate is conservative', () {
    final preview = SmartQuizPreview(
      fingerprint: 'facts-only',
      rawText:
          'Communication improves teamwork.\nFeedback helps the speaker adjust the message.',
      normalizedText:
          'Communication improves teamwork.\nFeedback helps the speaker adjust the message.',
      items: const [
        ParsedContentItem(
          id: 'fact-1',
          type: ParsedContentType.factualStatement,
          title: 'Communication',
          content: 'Communication improves teamwork.',
          raw: 'Communication improves teamwork.',
          sourceIndex: 0,
          confidence: 0.82,
        ),
        ParsedContentItem(
          id: 'fact-2',
          type: ParsedContentType.factualStatement,
          title: 'Feedback',
          content: 'Feedback helps the speaker adjust the message.',
          raw: 'Feedback helps the speaker adjust the message.',
          sourceIndex: 1,
          confidence: 0.8,
        ),
      ],
      groups: const [],
      records: const [
        StructuredQuizRecord(
          id: 'record-fact-1',
          sourceRaw: 'Communication improves teamwork.',
          sourceIndex: 0,
          type: StructuredRecordType.statementFact,
          title: 'Communication',
          content: 'Communication improves teamwork.',
          confidence: 0.82,
          fields: {
            'statement': 'Communication improves teamwork.',
            'truth_value': true,
            'primary_term': 'Communication',
          },
        ),
        StructuredQuizRecord(
          id: 'record-fact-2',
          sourceRaw: 'Feedback helps the speaker adjust the message.',
          sourceIndex: 1,
          type: StructuredRecordType.statementFact,
          title: 'Feedback',
          content: 'Feedback helps the speaker adjust the message.',
          confidence: 0.8,
          fields: {
            'statement': 'Feedback helps the speaker adjust the message.',
            'truth_value': true,
            'primary_term': 'Feedback',
          },
        ),
      ],
      estimatedQuestionCount: 0,
      averageConfidence: 0.81,
    );

    expect(
      QuizGenerationFeedbackService.previewHasUsableContent(preview),
      isTrue,
    );
    expect(QuizGenerationFeedbackService.previewLooksReady(preview), isTrue);
    expect(
      QuizGenerationFeedbackService.minimumAcceptedQuestionCount(
        preview,
        requestedCount: 10,
      ),
      2,
    );
  });

  test('maps platform save failures to a clearer generation message', () {
    final message = QuizGenerationFeedbackService.messageForUnexpectedError(
      PlatformException(
        code: 'insertQuestions_failed',
        message: 'database locked',
      ),
    );

    expect(
      message,
      "We couldn't finish saving your quiz right now. Please try again.",
    );
  });

  test('maps refresh-related failures to a partial-success message', () {
    final message = QuizGenerationFeedbackService.messageForUnexpectedError(
      StateError('setState() called after dispose'),
    );

    expect(
      message,
      'Your quiz was generated, but the screen could not finish refreshing. Reopen the quiz list to continue.',
    );
  });
}
