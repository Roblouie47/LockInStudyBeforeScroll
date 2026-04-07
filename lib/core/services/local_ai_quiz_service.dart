import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import '../config/app_feature_config.dart';
import '../models/models.dart';
import '../models/quiz_type.dart';

class LocalAiQuizService {
  const LocalAiQuizService({
    this.endpoint = AppFeatureConfig.localAiEndpoint,
    this.model = 'gpt4all',
    this.timeout = const Duration(seconds: 35),
  });

  static const bool _isProductionBuild = bool.fromEnvironment(
    'dart.vm.product',
  );
  static const int _minimumTrustTokenLength = 20;
  static const Set<String> _trustedLoopbackHosts = <String>{
    '127.0.0.1',
    'localhost',
    '::1',
  };

  final String endpoint;
  final String model;
  final Duration timeout;

  bool get _requiresProductionTrustProbe =>
      _isProductionBuild && AppFeatureConfig.allowLocalAiLoopbackInProduction;

  bool get _hasSufficientTrustToken =>
      AppFeatureConfig.localAiTrustToken.trim().length >=
      _minimumTrustTokenLength;

  String? policyBlockReason() {
    final uri = Uri.tryParse(endpoint);
    if (uri == null || uri.host.isEmpty) {
      return 'AI endpoint configuration is invalid.';
    }

    final normalizedScheme = uri.scheme.toLowerCase();
    if (normalizedScheme != 'http' && normalizedScheme != 'https') {
      return 'AI endpoint must use http or https.';
    }

    if (!_trustedLoopbackHosts.contains(uri.host.toLowerCase())) {
      return 'AI endpoint must stay on loopback hosts only.';
    }

    if (_isProductionBuild &&
        !AppFeatureConfig.allowLocalAiLoopbackInProduction) {
      return 'AI loopback is blocked by production security policy.';
    }

    if (_requiresProductionTrustProbe && !_hasSufficientTrustToken) {
      return 'AI trust token is missing for production builds.';
    }

    return null;
  }

  Future<bool> isAvailable() async {
    if (policyBlockReason() != null) {
      return false;
    }

    final uri = Uri.tryParse(endpoint);
    if (uri == null || uri.host.isEmpty) {
      return false;
    }

    final port = uri.hasPort
        ? uri.port
        : (uri.scheme.toLowerCase() == 'https' ? 443 : 80);

    try {
      final socket = await Socket.connect(
        uri.host,
        port,
        timeout: const Duration(milliseconds: 900),
      );
      await socket.close();
      if (_requiresProductionTrustProbe) {
        return _verifyProductionTrustProbe(uri);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<QuestionModel>> generateQuestions({
    required int noteId,
    required String noteText,
    required String allNotesContext,
    required int targetCount,
    required String difficulty,
    required Set<QuizType> quizTypes,
    required Map<QuizType, int> questionCountByType,
    required String? sourceFile,
  }) async {
    if (policyBlockReason() != null) {
      return const <QuestionModel>[];
    }

    final normalizedInput = _truncate(
      noteText.trim(),
      AppFeatureConfig.maxQuizSourceTextChars,
    );
    final normalizedContext = _truncate(allNotesContext.trim(), 32000);
    final normalizedTargetCount = targetCount
        .clamp(1, AppFeatureConfig.maxQuizQuestionGenerationCount)
        .toInt();
    if (normalizedInput.isEmpty || normalizedTargetCount <= 0) {
      return const <QuestionModel>[];
    }

    final uri = Uri.tryParse(endpoint);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      return const <QuestionModel>[];
    }

    if (_requiresProductionTrustProbe) {
      final trusted = await _verifyProductionTrustProbe(uri);
      if (!trusted) {
        return const <QuestionModel>[];
      }
    }

    try {
      final client = HttpClient()..connectionTimeout = timeout;
      final request = await client.postUrl(uri).timeout(timeout);
      request.headers.contentType = ContentType.json;

      final requestedTypes = (quizTypes.isEmpty ? allQuizTypes() : quizTypes)
          .map((e) => e.id)
          .join(', ');
      final requestedTypeCounts =
          (questionCountByType.isEmpty
                  ? {
                      for (final type
                          in (quizTypes.isEmpty ? allQuizTypes() : quizTypes))
                        type.id:
                          (normalizedTargetCount /
                                    (quizTypes.isEmpty
                                        ? allQuizTypes().length
                                        : quizTypes.length))
                                .ceil(),
                    }
                  : {
                      for (final entry in questionCountByType.entries)
                        entry.key.id: entry.value,
                    })
              .entries
              .map((e) => '${e.key}:${e.value}')
              .join(', ');
      final payload = {
        'model': model,
        'temperature': _temperatureForDifficulty(difficulty),
        'max_tokens': 2200,
        'messages': [
          {
            'role': 'system',
            'content':
                'You are a local quiz generation engine. Return ONLY valid JSON. No markdown. No extra text.',
          },
          {
            'role': 'user',
            'content': _buildPrompt(
              noteText: normalizedInput,
              allNotesContext: normalizedContext,
              targetCount: normalizedTargetCount,
              difficulty: difficulty,
              quizTypeIds: requestedTypes,
              quizTypeCountSpec: requestedTypeCounts,
            ),
          },
        ],
      };

      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        client.close(force: true);
        return const <QuestionModel>[];
      }

      final body = await response.transform(utf8.decoder).join();
      client.close(force: true);

      final content = _extractContent(body);
      if (content == null || content.trim().isEmpty) {
        return const <QuestionModel>[];
      }

      final parsed = _extractJsonObject(content);
      if (parsed == null || parsed is! Map<String, dynamic>) {
        return const <QuestionModel>[];
      }

      final rows = (parsed['questions'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: false);

      final out = <QuestionModel>[];
      final seen = <String>{};
      final requestedTypeSet = (quizTypes.isEmpty ? allQuizTypes() : quizTypes)
          .map((e) => e.id)
          .toSet();
      final sourceTokenSet = _tokenize('$normalizedInput\n$normalizedContext');
      for (final row in rows) {
        final question = (row['question'] as String? ?? '').trim();
        final options = (row['options'] as List<dynamic>? ?? const <dynamic>[])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
        final correctIndexRaw = (row['correct_index'] as num?)?.toInt() ?? -1;
        final rawType = (row['quiz_type'] as String? ?? '')
            .trim()
            .toLowerCase();
        final quizType = _normalizeQuizTypeId(rawType);
        if (quizType != null && !requestedTypeSet.contains(quizType)) {
          continue;
        }

        if (question.length < 12 || options.length < 4) {
          continue;
        }

        final fixedOptions = options.take(4).toList(growable: false);
        if (fixedOptions.toSet().length < 4) {
          continue;
        }

        final correctIndex = correctIndexRaw < 0 || correctIndexRaw > 3
            ? 0
            : correctIndexRaw;
        final normalizedQuestion = _normalizeQuestionByType(question, quizType);
        if (!_isLikelyEnglish(normalizedQuestion) ||
            fixedOptions.any((option) => !_isLikelyEnglish(option))) {
          continue;
        }
        final overlap = _tokenize(
          '$normalizedQuestion ${fixedOptions[correctIndex]}',
        ).intersection(sourceTokenSet).length;
        if (overlap < 1) {
          continue;
        }

        final effectiveType =
            quizType ?? _inferTypeFromQuestion(normalizedQuestion);
        final normalizedKey =
            '$effectiveType|${normalizedQuestion.toLowerCase().replaceAll(RegExp(r'\s+'), ' ')}|${fixedOptions[correctIndex].toLowerCase()}';
        if (!seen.add(normalizedKey)) {
          continue;
        }

        out.add(
          QuestionModel(
            noteId: noteId,
            question: normalizedQuestion,
            options: fixedOptions,
            correctIndex: correctIndex,
            difficulty: difficulty,
            sourceFile: sourceFile,
            questionTypeId: effectiveType,
          ),
        );

        if (out.length >= normalizedTargetCount) {
          break;
        }
      }

      return out;
    } catch (_) {
      return const <QuestionModel>[];
    }
  }

  Future<bool> _verifyProductionTrustProbe(Uri endpointUri) async {
    if (!_requiresProductionTrustProbe) {
      return true;
    }

    final trustToken = AppFeatureConfig.localAiTrustToken.trim();
    if (trustToken.length < _minimumTrustTokenLength) {
      return false;
    }

    final nonce = _buildTrustNonce();
    final expectedProof = await _computeTrustProofHex(
      nonce: nonce,
      trustToken: trustToken,
    );
    final trustUri = _buildTrustProbeUri(endpointUri);

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(trustUri).timeout(timeout);
      request.headers.set('x-lockin-trust-nonce', nonce);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }
      await response.drain<void>();
      final proof =
          response.headers
              .value('x-lockin-trust-proof')
              ?.trim()
              .toLowerCase() ??
          '';
      if (proof.isEmpty) {
        return false;
      }
      return _constantTimeEquals(proof, expectedProof);
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Uri _buildTrustProbeUri(Uri endpointUri) {
    final segments = endpointUri.pathSegments;
    final baseSegments = segments.length >= 2
        ? segments.sublist(0, segments.length - 2)
        : (segments.isEmpty ? <String>[] : <String>[segments.first]);
    return endpointUri.replace(
      pathSegments: <String>[...baseSegments, 'lockin', 'trust'],
      queryParameters: <String, String>{},
      fragment: '',
    );
  }

  String _buildTrustNonce() {
    final micros = DateTime.now().microsecondsSinceEpoch;
    final entropy = endpoint.hashCode.abs();
    return '$micros-$entropy';
  }

  Future<String> _computeTrustProofHex({
    required String nonce,
    required String trustToken,
  }) async {
    final mac = await Hmac.sha256().calculateMac(
      utf8.encode(nonce),
      secretKey: SecretKey(utf8.encode(trustToken)),
    );
    final buffer = StringBuffer();
    for (final byte in mac.bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  bool _constantTimeEquals(String left, String right) {
    if (left.length != right.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < left.length; i++) {
      diff |= left.codeUnitAt(i) ^ right.codeUnitAt(i);
    }
    return diff == 0;
  }

  String _truncate(String value, int maxChars) {
    if (value.length <= maxChars) {
      return value;
    }
    return value.substring(0, maxChars);
  }

  String _buildPrompt({
    required String noteText,
    required String allNotesContext,
    required int targetCount,
    required String difficulty,
    required String quizTypeIds,
    required String quizTypeCountSpec,
  }) {
    final compact = noteText.length > 14000
        ? noteText.substring(0, 14000)
        : noteText;
    final compactAll = allNotesContext.length > 24000
        ? allNotesContext.substring(0, 24000)
        : allNotesContext;

    return '''
Generate exactly $targetCount unique multiple-choice quiz questions from the provided study content.

Requirements:
- Difficulty: $difficulty
- Language: English only for all questions and options.
- Use only facts from the source content.
- Handle misspellings by inferring intended meaning.
- Cover as many key topics/details from the source as possible.
- Keep wording student-friendly and professional.
- Prioritize requested quiz types: $quizTypeIds
- Required quiz type distribution: $quizTypeCountSpec
- Each item must have 4 distinct options and one correct index (0-3).
- Do not repeat questions within the same quiz type.
- Reusing the same concept across different quiz types is allowed.
- All generated content must remain grounded in the supplied notes corpus.

Return STRICT JSON with this shape only:
{
  "questions": [
    {
      "question": "...",
      "options": ["...", "...", "...", "..."],
      "correct_index": 0,
      "quiz_type": "multiple_choice"
    }
  ]
}

Source content:
$compact

All existing notes context (must be covered where relevant):
$compactAll
''';
  }

  double _temperatureForDifficulty(String difficulty) {
    switch (difficulty.toLowerCase()) {
      case 'easy':
        return 0.18;
      case 'hard':
        return 0.42;
      case 'exact':
        return 0.12;
      case 'medium':
      default:
        return 0.28;
    }
  }

  String? _extractContent(String raw) {
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map<String, dynamic>) {
        return null;
      }

      final choices = parsed['choices'] as List<dynamic>?;
      if (choices == null || choices.isEmpty) {
        return null;
      }

      final first = choices.first;
      if (first is! Map<String, dynamic>) {
        return null;
      }

      final message = first['message'];
      if (message is! Map<String, dynamic>) {
        return null;
      }

      return message['content'] as String?;
    } catch (_) {
      return null;
    }
  }

  Object? _extractJsonObject(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) {
      return null;
    }

    final slice = text.substring(start, end + 1);
    try {
      return jsonDecode(slice);
    } catch (_) {
      return null;
    }
  }

  String? _normalizeQuizTypeId(String value) {
    if (value.isEmpty) {
      return null;
    }
    switch (value) {
      case 'true_false':
      case 'truefalse':
        return 'true_false';
      case 'multiple_choice':
      case 'multiplechoice':
        return 'multiple_choice';
      case 'fill_in_the_blanks':
      case 'fill_in_the_blank':
      case 'fill_blank':
      case 'fill_in_blank':
        return 'fill_in_the_blanks';
      case 'multiple_response':
      case 'multi_response':
        return 'multiple_response';
      case 'identification':
      case 'evaluation':
      case 'matching':
      case 'flashcard':
        return value;
      default:
        return null;
    }
  }

  String _normalizeQuestionByType(String question, String? quizType) {
    if (quizType == null || question.isEmpty) {
      return question;
    }
    switch (quizType) {
      case 'true_false':
        return question.toLowerCase().startsWith('true or false:')
            ? question
            : 'True or False: $question';
      case 'multiple_choice':
        return question.toLowerCase().startsWith('multiple choice:')
            ? question
            : 'Multiple Choice: $question';
      case 'fill_in_the_blanks':
        return question.toLowerCase().startsWith('fill in the blank:')
            ? question
            : 'Fill in the blank: $question';
      case 'matching':
        return question.toLowerCase().startsWith('matching:')
            ? question
            : 'Matching: $question';
      case 'multiple_response':
        return question.toLowerCase().startsWith('multiple response:')
            ? question
            : 'Multiple Response: $question';
      case 'flashcard':
        return question.toLowerCase().startsWith('flashcard:')
            ? question
            : 'Flashcard: $question';
      case 'identification':
      case 'evaluation':
      default:
        return question;
    }
  }

  Set<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 3)
        .toSet();
  }

  String _inferTypeFromQuestion(String question) {
    final q = question.toLowerCase();
    if (q.startsWith('true or false:')) {
      return 'true_false';
    }
    if (q.startsWith('multiple choice:')) {
      return 'multiple_choice';
    }
    if (q.startsWith('fill in the blank:')) {
      return 'fill_in_the_blanks';
    }
    if (q.startsWith('matching:')) {
      return 'matching';
    }
    if (q.startsWith('multiple response:')) {
      return 'multiple_response';
    }
    if (q.startsWith('flashcard:')) {
      return 'flashcard';
    }
    if (q.startsWith('identify')) {
      return 'identification';
    }
    return 'evaluation';
  }

  bool _isLikelyEnglish(String text) {
    final value = text.trim();
    if (value.isEmpty) {
      return false;
    }
    if (RegExp(r'[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]').hasMatch(value)) {
      return false;
    }
    return _englishSignalRatio(value) >= 0.45;
  }

  double _englishSignalRatio(String text) {
    var measured = 0;
    var englishLike = 0;
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (RegExp(r'\s').hasMatch(ch)) {
        continue;
      }
      measured += 1;
      if (RegExp("[A-Za-z0-9\\.,;:!\\?\\-\\(\\)\\[\\]'\"/]").hasMatch(ch)) {
        englishLike += 1;
      }
    }
    if (measured == 0) {
      return 0;
    }
    return englishLike / measured;
  }
}
