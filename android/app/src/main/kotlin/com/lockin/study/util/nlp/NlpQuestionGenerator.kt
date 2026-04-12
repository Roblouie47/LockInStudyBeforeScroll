package com.lockin.study.util.nlp

import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.random.Random

object NlpQuestionGenerator {
    private val stopWords = setOf(
        "a", "an", "and", "are", "as", "at", "be", "by", "for", "from", "has", "have", "in",
        "is", "it", "its", "of", "on", "or", "that", "the", "their", "there", "these", "this",
        "to", "was", "were", "will", "with", "into", "about", "than", "then", "them", "they"
    )

    private val commonLexicon = setOf(
        "memory", "retention", "recall", "review", "concept", "definition",
        "example", "analysis", "evaluation", "identification", "question",
        "answer", "explanation", "practice", "spaced", "repetition",
        "algorithm", "function", "variable", "database", "application",
        "quiz", "learning", "understanding", "accuracy", "topic", "summary"
    )

    private const val MIN_QUESTION_COUNT = 10

    fun generate(
        noteId: Int,
        noteText: String,
        targetCount: Int = 12,
        difficulty: String = "medium",
        sourceFile: String? = null,
        exactMode: Boolean = false
    ): List<Map<String, Any?>> {
        val requiredCount = max(targetCount, MIN_QUESTION_COUNT)
        val normalized = noteText
            .replace(Regex("\\s+"), " ")
            .trim()
        val normalizedForGeneration = normalizeTypos(normalized)

        if (normalizedForGeneration.isBlank()) {
            return emptyList()
        }

        if (exactMode || difficulty == "exact") {
            return generateExactQuestions(
                noteId = noteId,
                noteText = normalizedForGeneration,
                requiredCount = requiredCount,
                sourceFile = sourceFile
            )
        }

        val sentences = splitSentences(normalizedForGeneration)
            .filter { it.length >= 30 }
            .take(220)

        if (sentences.isEmpty()) {
            return emptyList()
        }

        val rankedTerms = rankKeyTerms(sentences)
        val globalDistractors = rankedTerms.map { it.first }.take(80)
        val rankedTermStrings = rankedTerms.map { it.first }

        val rng = Random(normalizedForGeneration.hashCode())
        val questions = mutableListOf<Map<String, Any?>>()
        val seenQuestionKeys = mutableSetOf<String>()
        var sentenceIndex = 0

        while (questions.size < requiredCount && sentenceIndex < sentences.size * 4) {
            val sentence = sentences[sentenceIndex % sentences.size]
            sentenceIndex++

            val answer = selectAnswerTerm(sentence, rankedTermStrings) ?: continue
            val questionText = buildClozeQuestion(sentence, answer) ?: continue
            val questionKey = normalizeQuestionKey(questionText)
            if (!seenQuestionKeys.add(questionKey)) {
                continue
            }

            val distractors = selectDistractors(
                answer = answer,
                sentence = sentence,
                pool = globalDistractors,
                rng = rng,
                needed = 3
            )

            val finalDistractors = if (distractors.size >= 3) {
                distractors
            } else {
                selectDistractorsRelaxed(
                    answer = answer,
                    pool = globalDistractors + rankedTermStrings,
                    rng = rng,
                    needed = 3
                )
            }

            if (finalDistractors.size < 3) {
                seenQuestionKeys.remove(questionKey)
                continue
            }

            val options = mutableListOf(answer)
            options.addAll(finalDistractors)
            options.shuffle(rng)
            val correctIndex = options.indexOf(answer)

            questions.add(
                mapOf(
                    "note_id" to noteId,
                    "question_text" to adaptQuestionByDifficulty(questionText, difficulty),
                    "option_a" to options[0],
                    "option_b" to options[1],
                    "option_c" to options[2],
                    "option_d" to options[3],
                    "correct_option" to correctIndex,
                    "difficulty" to difficulty,
                    "source_file" to sourceFile
                )
            )
        }

        if (questions.size < requiredCount) {
            val topUp = buildSourceAnchoredTopUp(
                noteId = noteId,
                sentences = sentences,
                rankedTerms = rankedTermStrings,
                globalDistractors = globalDistractors,
                existing = questions,
                requiredCount = requiredCount,
                rng = rng,
                seenKeys = seenQuestionKeys,
                difficulty = difficulty,
                sourceFile = sourceFile
            )
            questions.addAll(topUp)
        }

        return questions
            .distinctBy { normalizeQuestionKey(it["question_text"] as String) }
            .take(requiredCount)
    }

    private fun splitSentences(text: String): List<String> {
        return text
            .split(Regex("(?<=[.!?])\\s+"))
            .map { it.trim() }
            .filter { it.isNotEmpty() }
    }

    private fun rankKeyTerms(sentences: List<String>): List<Pair<String, Double>> {
        val frequency = mutableMapOf<String, Int>()
        val positionBoost = mutableMapOf<String, Double>()

        sentences.forEachIndexed { index, sentence ->
            extractTerms(sentence).forEach { term ->
                frequency[term] = (frequency[term] ?: 0) + 1
                val boost = 1.0 + (1.0 / max(1, index + 1))
                positionBoost[term] = (positionBoost[term] ?: 0.0) + boost
            }
        }

        return frequency.entries
            .map { (term, count) ->
                val score = count * 1.7 + (positionBoost[term] ?: 0.0)
                term to score
            }
            .sortedByDescending { it.second }
    }

    private fun extractTerms(sentence: String): List<String> {
        return sentence
            .split(Regex("[^A-Za-z0-9+\\-]"))
            .map { it.trim() }
            .filter { token ->
                val lower = token.lowercase(Locale.US)
                token.length >= 4 && lower !in stopWords && lower.any { it.isLetter() }
            }
            .map { normalizeTerm(it) }
    }

    private fun normalizeTerm(value: String): String {
        return value.trim().replace(Regex("\\s+"), " ")
    }

    private fun selectAnswerTerm(sentence: String, rankedTerms: List<String>): String? {
        val sentenceTerms = extractTerms(sentence)
        if (sentenceTerms.isEmpty()) {
            return null
        }
        return rankedTerms.firstOrNull { candidate ->
            sentenceTerms.any { it.equals(candidate, ignoreCase = true) }
        } ?: sentenceTerms.firstOrNull()
    }

    private fun buildClozeQuestion(sentence: String, answer: String): String? {
        val regex = Regex("\\b${Regex.escape(answer)}\\b", RegexOption.IGNORE_CASE)
        if (!regex.containsMatchIn(sentence)) {
            return null
        }

        val masked = sentence.replaceFirst(regex, "_____")
        return "Based on your notes, fill in the blank: $masked"
    }

    private fun selectDistractors(
        answer: String,
        sentence: String,
        pool: List<String>,
        rng: Random,
        needed: Int
    ): List<String> {
        val answerLower = answer.lowercase(Locale.US)
        val fromSentence = extractTerms(sentence)
            .filterNot { it.equals(answer, ignoreCase = true) }
            .distinct()

        val rankedPool = (fromSentence + pool)
            .map { it.trim() }
            .filter { it.length >= 4 }
            .filterNot { it.lowercase(Locale.US) == answerLower }
            .filterNot { isTooSimilar(it, answer) }
            .distinct()

        val answerShape = tokenShape(answer)
        val scored = rankedPool
            .map { candidate -> candidate to distractorScore(answer, answerShape, candidate, sentence) }
            .sortedByDescending { it.second }
            .map { it.first }

        return scored.shuffled(rng).take(needed)
    }

    private fun distractorScore(answer: String, answerShape: String, candidate: String, sentence: String): Double {
        val lengthScore = 1.0 / (1 + abs(candidate.length - answer.length))
        val shapeScore = if (tokenShape(candidate) == answerShape) 1.2 else 0.3
        val sentenceBonus = if (sentence.contains(candidate, ignoreCase = true)) 0.6 else 0.0
        val editDistancePenalty = normalizedEditDistance(answer, candidate)
        return (lengthScore * 1.8) + shapeScore + sentenceBonus - editDistancePenalty
    }

    private fun tokenShape(token: String): String {
        return when {
            token.all { it.isDigit() } -> "NUMBER"
            token.all { it.isUpperCase() || it.isDigit() } -> "ACRONYM"
            token.firstOrNull()?.isUpperCase() == true -> "TITLE"
            else -> "WORD"
        }
    }

    private fun normalizedEditDistance(a: String, b: String): Double {
        val aa = a.lowercase(Locale.US)
        val bb = b.lowercase(Locale.US)
        if (aa == bb) {
            return 1.0
        }
        val dist = levenshtein(aa, bb)
        return dist.toDouble() / max(1, max(aa.length, bb.length)).toDouble()
    }

    private fun levenshtein(a: String, b: String): Int {
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length

        val dp = Array(a.length + 1) { IntArray(b.length + 1) }
        for (i in 0..a.length) dp[i][0] = i
        for (j in 0..b.length) dp[0][j] = j

        for (i in 1..a.length) {
            for (j in 1..b.length) {
                val cost = if (a[i - 1] == b[j - 1]) 0 else 1
                dp[i][j] = minOf(
                    dp[i - 1][j] + 1,
                    dp[i][j - 1] + 1,
                    dp[i - 1][j - 1] + cost
                )
            }
        }
        return dp[a.length][b.length]
    }

    private fun buildSourceAnchoredTopUp(
        noteId: Int,
        sentences: List<String>,
        rankedTerms: List<String>,
        globalDistractors: List<String>,
        existing: List<Map<String, Any?>>,
        requiredCount: Int,
        rng: Random,
        seenKeys: MutableSet<String>,
        difficulty: String,
        sourceFile: String?
    ): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        if (sentences.isEmpty()) {
            return out
        }

        var pointer = 0
        while ((existing.size + out.size) < requiredCount && pointer < sentences.size * 6) {
            val sentence = sentences[pointer % sentences.size]
            pointer++

            val sentenceTerms = extractTerms(sentence).distinct()
            if (sentenceTerms.size < 2) {
                continue
            }

            val answer = sentenceTerms
                .firstOrNull { term -> rankedTerms.any { it.equals(term, ignoreCase = true) } }
                ?: sentenceTerms.first()

            val questionText = buildClozeQuestion(sentence, answer) ?: continue
            val key = normalizeQuestionKey(questionText)
            if (!seenKeys.add(key)) {
                continue
            }

            val distractors = selectDistractors(
                answer = answer,
                sentence = sentence,
                pool = globalDistractors,
                rng = rng,
                needed = 3
            )

            val finalDistractors = if (distractors.size >= 3) {
                distractors
            } else {
                selectDistractorsRelaxed(
                    answer = answer,
                    pool = globalDistractors + rankedTerms,
                    rng = rng,
                    needed = 3
                )
            }

            if (finalDistractors.size < 3) {
                seenKeys.remove(key)
                continue
            }

            val options = mutableListOf(answer)
            options.addAll(finalDistractors)
            options.shuffle(rng)
            val correctIndex = options.indexOf(answer)

            out.add(
                mapOf(
                    "note_id" to noteId,
                    "question_text" to adaptQuestionByDifficulty(questionText, difficulty),
                    "option_a" to options[0],
                    "option_b" to options[1],
                    "option_c" to options[2],
                    "option_d" to options[3],
                    "correct_option" to correctIndex,
                    "difficulty" to difficulty,
                    "source_file" to sourceFile
                )
            )
        }
        return out
    }

    private fun generateExactQuestions(
        noteId: Int,
        noteText: String,
        requiredCount: Int,
        sourceFile: String?
    ): List<Map<String, Any?>> {
        val sentences = splitSentences(noteText)
            .filter { it.length >= 24 }
            .take(140)
        if (sentences.isEmpty()) {
            return emptyList()
        }

        val terms = rankKeyTerms(sentences).map { it.first }
        val globalDistractors = terms.take(120)
        val rng = Random(noteText.hashCode() + 31)
        val out = mutableListOf<Map<String, Any?>>()
        val seen = mutableSetOf<String>()

        for (sentence in sentences) {
            if (out.size >= requiredCount) break

            val answer = selectAnswerTerm(sentence, terms) ?: continue
            val questionText = buildClozeQuestion(sentence, answer) ?: continue
            val key = normalizeQuestionKey(questionText)
            if (!seen.add(key)) continue

            val distractors = selectDistractors(answer, sentence, globalDistractors, rng, 3)
            val finalDistractors = if (distractors.size >= 3) {
                distractors
            } else {
                selectDistractorsRelaxed(answer, globalDistractors + terms, rng, 3)
            }
            if (finalDistractors.size < 3) continue

            val options = mutableListOf(answer)
            options.addAll(finalDistractors)
            options.shuffle(rng)

            out.add(
                mapOf(
                    "note_id" to noteId,
                    "question_text" to "Exact mode: $questionText",
                    "option_a" to options[0],
                    "option_b" to options[1],
                    "option_c" to options[2],
                    "option_d" to options[3],
                    "correct_option" to options.indexOf(answer),
                    "difficulty" to "exact",
                    "source_file" to sourceFile
                )
            )
        }

        return out.take(requiredCount)
    }

    private fun adaptQuestionByDifficulty(question: String, difficulty: String): String {
        return when (difficulty) {
            "easy" -> "Easy: $question"
            "hard" -> "Apply the concept: $question"
            else -> question
        }
    }

    private fun selectDistractorsRelaxed(
        answer: String,
        pool: List<String>,
        rng: Random,
        needed: Int
    ): List<String> {
        val answerLower = answer.lowercase(Locale.US)
        return pool
            .map { it.trim() }
            .filter { it.length >= 4 }
            .filterNot { it.lowercase(Locale.US) == answerLower }
            .distinct()
            .shuffled(rng)
            .take(needed)
    }

    private fun normalizeTypos(text: String): String {
        if (text.length < 80) {
            return text
        }

        val tokenRegex = Regex("[A-Za-z]{4,}")
        val allTokens = tokenRegex.findAll(text).map { it.value }.toList()
        if (allTokens.size < 20) {
            return text
        }

        val frequencies = mutableMapOf<String, Int>()
        for (token in allTokens) {
            val key = token.lowercase(Locale.US)
            frequencies[key] = (frequencies[key] ?: 0) + 1
        }

        val vocab = frequencies.entries
            .filter { (term, count) -> count >= 2 || term.length >= 9 }
            .map { it.key }
            .toMutableSet()
            .apply { addAll(commonLexicon) }

        if (vocab.isEmpty()) {
            return text
        }

        val byInitial = vocab.groupBy { it.firstOrNull() ?: '\u0000' }
        val correctionCache = mutableMapOf<String, String>()

        return tokenRegex.replace(text) { match ->
            val original = match.value
            val lower = original.lowercase(Locale.US)
            if (lower in stopWords || lower in vocab) {
                return@replace original
            }

            if (original.any { it.isUpperCase() } && original.lowercase(Locale.US) != original) {
                return@replace original
            }

            val corrected = correctionCache.getOrPut(lower) {
                val bucket = byInitial[lower.firstOrNull() ?: '\u0000'] ?: emptyList()
                var best: String? = null
                var bestDist = Int.MAX_VALUE
                for (candidate in bucket) {
                    val lenDiff = abs(candidate.length - lower.length)
                    if (lenDiff > 2) {
                        continue
                    }
                    val dist = levenshtein(lower, candidate)
                    if (dist < bestDist) {
                        bestDist = dist
                        best = candidate
                    }
                }

                val maxAllowed = if (lower.length >= 8) 2 else 1
                if (best == null || bestDist > maxAllowed) {
                    lower
                } else {
                    best
                }
            }

            if (corrected == lower) {
                original
            } else {
                applyCasePattern(original, corrected)
            }
        }
    }

    private fun applyCasePattern(original: String, correctedLower: String): String {
        return when {
            original.all { it.isUpperCase() } -> correctedLower.uppercase(Locale.US)
            original.firstOrNull()?.isUpperCase() == true ->
                correctedLower.replaceFirstChar { it.uppercase(Locale.US) }
            else -> correctedLower
        }
    }

    private fun normalizeQuestionKey(value: String): String {
        return value.lowercase(Locale.US).replace(Regex("\\s+"), " ").trim()
    }

    private fun isTooSimilar(a: String, b: String): Boolean {
        val aa = a.lowercase(Locale.US)
        val bb = b.lowercase(Locale.US)
        if (aa == bb) {
            return true
        }
        if (aa.contains(bb) || bb.contains(aa)) {
            return true
        }
        val min = minOf(aa.length, bb.length)
        var prefix = 0
        for (i in 0 until min) {
            if (aa[i] != bb[i]) {
                break
            }
            prefix++
        }
        return prefix >= minOf(4, min)
    }
}
