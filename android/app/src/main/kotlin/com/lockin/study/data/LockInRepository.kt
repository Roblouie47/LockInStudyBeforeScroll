package com.lockin.study.data

import android.content.Context
import com.lockin.study.data.room.LockInDatabase
import com.lockin.study.data.room.entities.LockedAppEntity
import com.lockin.study.data.room.entities.NoteEntity
import com.lockin.study.data.room.entities.QuestionEntity
import com.lockin.study.data.room.entities.StudyAttemptEntity
import com.lockin.study.data.room.entities.StudyFileEntity
import com.lockin.study.data.room.entities.StudyStatEntity
import org.json.JSONArray
import org.json.JSONObject
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

class LockInRepository(context: Context) {
    private val db = LockInDatabase.get(context)
    private val systemZone: ZoneId = ZoneId.systemDefault()
    private val quizAnchorSourceType = "system_quiz_anchor"
    private val quizAnchorTitle = "System quiz anchor"
    private val quizAnchorContent =
        "System-managed anchor note used to preserve quiz data when user notes are deleted."

    suspend fun insertNote(noteMap: Map<String, Any?>): Int {
        val id = db.noteDao().insert(
            NoteEntity(
                title = noteMap["title"] as? String ?: "Untitled",
                content = noteMap["content"] as? String ?: "",
                sourceType = noteMap["source_type"] as? String ?: "manual",
                createdAt = noteMap["created_at"] as? String ?: LocalDate.now().toString()
            )
        )
        return id.toInt()
    }

    suspend fun getNotes(): List<Map<String, Any?>> {
        return db.noteDao().getAll().asSequence()
            .filter { it.sourceType != quizAnchorSourceType }
            .map {
            mapOf(
                "id" to it.id,
                "title" to it.title,
                "content" to it.content,
                "source_type" to it.sourceType,
                "created_at" to it.createdAt
            )
        }.toList()
    }

    suspend fun deleteNote(id: Int) {
        if (id <= 0) {
            return
        }

        val linkedQuestionCount = db.questionDao().countByNoteId(id)
        if (linkedQuestionCount > 0) {
            val anchorId = ensureQuizAnchorNoteId(excludingId = id)
            db.questionDao().reassignNoteId(oldNoteId = id, newNoteId = anchorId)
        }

        db.noteDao().deleteById(id)
        db.noteDao().deleteUnreferencedBySourceType(quizAnchorSourceType)
    }

    private suspend fun ensureQuizAnchorNoteId(excludingId: Int): Int {
        val existing = db.noteDao().getLatestBySourceType(quizAnchorSourceType)
        if (existing != null && existing.id != excludingId) {
            return existing.id
        }

        return db.noteDao().insert(
            NoteEntity(
                title = quizAnchorTitle,
                content = quizAnchorContent,
                sourceType = quizAnchorSourceType,
                createdAt = LocalDate.now().toString(),
            )
        ).toInt()
    }

    suspend fun updateNote(noteMap: Map<String, Any?>): Boolean {
        val id = (noteMap["id"] as? Number)?.toInt() ?: return false
        val title = (noteMap["title"] as? String)?.trim().orEmpty()
        val content = (noteMap["content"] as? String)?.trim().orEmpty()
        if (title.isBlank() || content.isBlank()) {
            return false
        }
        val sourceType = (noteMap["source_type"] as? String)?.trim().orEmpty().ifBlank { "manual" }
        val updated = db.noteDao().updateById(
            id = id,
            title = title,
            content = content,
            sourceType = sourceType,
        )
        return updated > 0
    }

    suspend fun insertQuestions(rawQuestions: List<Map<String, Any?>>) {
        val entities = rawQuestions.map {
            val options = listOf(
                it["option_a"] as? String ?: "",
                it["option_b"] as? String ?: "",
                it["option_c"] as? String ?: "",
                it["option_d"] as? String ?: ""
            )
            QuestionEntity(
                noteId = (it["note_id"] as? Number)?.toInt() ?: 0,
                questionText = it["question_text"] as? String ?: "",
                optionA = options[0],
                optionB = options[1],
                optionC = options[2],
                optionD = options[3],
                correctOption = (it["correct_option"] as? Number)?.toInt() ?: 0,
                difficulty = (it["difficulty"] as? String ?: "medium").lowercase(),
                sourceFile = it["source_file"] as? String,
                questionType = it["question_type"] as? String ?: "multiple_choice",
                answerPayload = it["answer_payload"] as? String,
                tracePayload = it["trace_payload"] as? String
            )
        }
        db.questionDao().insertAll(entities)
    }

    suspend fun getQuestions(noteId: Int?, difficulty: String?, sourceFile: String?): List<Map<String, Any?>> {
        return db.questionDao().getQuestions(noteId, difficulty, sourceFile).map {
            mapOf(
                "id" to it.id,
                "note_id" to it.noteId,
                "question_text" to it.questionText,
                "option_a" to it.optionA,
                "option_b" to it.optionB,
                "option_c" to it.optionC,
                "option_d" to it.optionD,
                "correct_option" to it.correctOption,
                "difficulty" to it.difficulty,
                "source_file" to it.sourceFile,
                "question_type" to it.questionType,
                "answer_payload" to it.answerPayload,
                "trace_payload" to it.tracePayload
            )
        }
    }

    suspend fun getQuestionsBySourceFile(sourceFile: String): List<Map<String, Any?>> {
        return db.questionDao().getBySourceFile(sourceFile).map {
            mapOf(
                "id" to it.id,
                "note_id" to it.noteId,
                "question_text" to it.questionText,
                "option_a" to it.optionA,
                "option_b" to it.optionB,
                "option_c" to it.optionC,
                "option_d" to it.optionD,
                "correct_option" to it.correctOption,
                "difficulty" to it.difficulty,
                "source_file" to it.sourceFile,
                "question_type" to it.questionType,
                "answer_payload" to it.answerPayload,
                "trace_payload" to it.tracePayload
            )
        }
    }

    suspend fun updateQuestion(raw: Map<String, Any?>): Boolean {
        val id = (raw["id"] as? Number)?.toInt() ?: return false
        val updated = db.questionDao().updateQuestionById(
            id = id,
            questionText = raw["question_text"] as? String ?: "",
            optionA = raw["option_a"] as? String ?: "",
            optionB = raw["option_b"] as? String ?: "",
            optionC = raw["option_c"] as? String ?: "",
            optionD = raw["option_d"] as? String ?: "",
            correctOption = ((raw["correct_option"] as? Number)?.toInt() ?: 0).coerceIn(0, 3),
            difficulty = (raw["difficulty"] as? String ?: "medium").lowercase(),
            sourceFile = raw["source_file"] as? String,
            questionType = raw["question_type"] as? String ?: "multiple_choice",
            answerPayload = raw["answer_payload"] as? String,
            tracePayload = raw["trace_payload"] as? String
        )
        return updated > 0
    }

    suspend fun deleteQuestionById(id: Int): Boolean {
        if (id <= 0) {
            return false
        }
        val deleted = db.questionDao().deleteById(id)
        return deleted > 0
    }

    suspend fun deleteQuestionsBySourceFile(sourceFile: String) {
        if (sourceFile.isBlank()) {
            return
        }
        db.questionDao().deleteBySourceFile(sourceFile)
        db.questionDao().deleteBySourceFileNormalized(sourceFile)
    }

    suspend fun insertStudyFile(raw: Map<String, Any?>): Int {
        val fileName = (raw["file_name"] as? String)?.trim().orEmpty().ifBlank { "Unknown" }
        val fileType = (raw["file_type"] as? String)?.trim().orEmpty().ifBlank { "text" }
        val extractedText = raw["extracted_text"] as? String ?: ""
        val extractedImages = normalizeExtractedImagesJson(raw["extracted_images"])
        val createdAt = raw["created_at"] as? String ?: LocalDate.now().toString()
        val existing = db.studyFileDao().findLatestByFileNameNormalized(fileName)

        if (existing != null) {
            db.studyFileDao().replaceContentById(
                id = existing.id,
                fileName = fileName,
                fileType = fileType,
                extractedText = extractedText,
                extractedImages = extractedImages,
                createdAt = createdAt,
            )
            db.studyFileDao().deleteDuplicateRowsByNormalizedFileNameExceptId(
                fileName = fileName,
                keepId = existing.id,
            )
            return existing.id
        }

        val id = db.studyFileDao().insert(
            StudyFileEntity(
                fileName = fileName,
                fileType = fileType,
                extractedText = extractedText,
                extractedImages = extractedImages,
                createdAt = createdAt
            )
        )
        return id.toInt()
    }

    suspend fun getStudyFiles(): List<Map<String, Any?>> {
        return db.studyFileDao().getAll().map {
            mapOf(
                "id" to it.id,
                "file_name" to it.fileName,
                "file_type" to it.fileType,
                "extracted_text" to it.extractedText,
                "extracted_images" to it.extractedImages,
                "created_at" to it.createdAt
            )
        }
    }

    suspend fun updateStudyFileQuizSet(raw: Map<String, Any?>): Boolean {
        val id = (raw["id"] as? Number)?.toInt() ?: return false
        val oldFileName = (raw["old_file_name"] as? String)?.trim().orEmpty()
        val newFileName = (raw["file_name"] as? String)?.trim().orEmpty()
        if (newFileName.isBlank()) {
            return false
        }
        val fileType = (raw["file_type"] as? String)?.trim().orEmpty().ifBlank { "text" }
        val extractedText = (raw["extracted_text"] as? String) ?: ""
        val existing = db.studyFileDao().findLatestByFileNameNormalized(newFileName)

        if (existing != null && existing.id != id) {
            return false
        }

        val updated = db.studyFileDao().updateById(
            id = id,
            fileName = newFileName,
            fileType = fileType,
            extractedText = extractedText
        )

        if (updated <= 0) {
            return false
        }

        if (oldFileName.isNotBlank() && !oldFileName.equals(newFileName, ignoreCase = false)) {
            db.questionDao().renameSourceFile(oldFileName, newFileName)
        }

        db.studyFileDao().deleteDuplicateRowsByNormalizedFileNameExceptId(
            fileName = newFileName,
            keepId = id,
        )

        return true
    }

    suspend fun deleteSourceFileQuizSet(fileName: String) {
        db.questionDao().deleteBySourceFile(fileName)
        db.questionDao().deleteBySourceFileNormalized(fileName)
        db.studyFileDao().deleteByFileName(fileName)
        db.studyFileDao().deleteByFileNameNormalized(fileName)
    }

    suspend fun upsertLockedApp(raw: Map<String, Any?>) {
        db.lockedAppDao().upsert(
            LockedAppEntity(
                id = (raw["id"] as? Number)?.toInt() ?: 0,
                packageName = raw["package_name"] as? String ?: "",
                appName = raw["app_name"] as? String ?: "App",
                isLocked = (raw["is_locked"] as? Number)?.toInt() ?: 1,
                temporaryUnlockUntil = raw["temporary_unlock_until"] as? String
            )
        )
    }

    suspend fun getLockedApps(): List<Map<String, Any?>> {
        return db.lockedAppDao().getAll().map {
            mapOf(
                "id" to it.id,
                "package_name" to it.packageName,
                "app_name" to it.appName,
                "is_locked" to it.isLocked,
                "temporary_unlock_until" to it.temporaryUnlockUntil
            )
        }
    }

    suspend fun setTemporaryUnlock(packageName: String, until: String?) {
        db.lockedAppDao().setTemporaryUnlock(packageName, until)
    }

    suspend fun recordStudyStat(correct: Boolean) {
        val date = LocalDate.now().toString()
        val existing = db.studyStatDao().getByDate(date)
        if (existing == null) {
            db.studyStatDao().insert(
                StudyStatEntity(
                    dateKey = date,
                    questionsAnswered = 1,
                    questionsCorrect = if (correct) 1 else 0,
                    distractionSecondsPrevented = if (correct) 45 else 0,
                    streak = 1,
                )
            )
            return
        }

        db.studyStatDao().update(
            existing.copy(
                questionsAnswered = existing.questionsAnswered + 1,
                questionsCorrect = existing.questionsCorrect + if (correct) 1 else 0,
                distractionSecondsPrevented = existing.distractionSecondsPrevented + if (correct) 45 else 0,
            )
        )
    }

    suspend fun recordQuizSessionDuration(startedAt: String?, endedAt: String?) {
        recordTimedUsage(
            startedAt = startedAt,
            endedAt = endedAt,
            quizSecondsDelta = true,
            targetAppSecondsDelta = false,
        )
    }

    suspend fun recordUnlockedAppUsageDuration(
        packageName: String,
        startedAt: String?,
        endedAt: String?,
    ) {
        if (packageName.isBlank()) {
            return
        }
        recordTimedUsage(
            startedAt = startedAt,
            endedAt = endedAt,
            quizSecondsDelta = false,
            targetAppSecondsDelta = true,
        )
    }

    suspend fun recordStudyAttempt(correct: Boolean, difficulty: String, sourceFile: String?) {
        db.studyAttemptDao().insert(
            StudyAttemptEntity(
                difficulty = difficulty.lowercase(),
                isCorrect = if (correct) 1 else 0,
                sourceFile = sourceFile,
                createdAt = LocalDateTime.now().toString()
            )
        )
    }

    suspend fun getDifficultyAnalytics(): List<Map<String, Any?>> {
        return db.studyAttemptDao().getDifficultyAggregates().map { row ->
            mapOf(
                "difficulty" to row.difficulty,
                "total_attempts" to row.total,
                "correct_attempts" to row.correct,
                "success_rate" to if (row.total == 0) 0.0 else row.correct.toDouble() / row.total.toDouble()
            )
        }
    }

    suspend fun getTodayStats(): Map<String, Any?>? {
        val date = LocalDate.now().toString()
        val stat = db.studyStatDao().getByDate(date) ?: return null
        return mapOf(
            "id" to stat.id,
            "date_key" to stat.dateKey,
            "questions_answered" to stat.questionsAnswered,
            "questions_correct" to stat.questionsCorrect,
            "distraction_seconds_prevented" to stat.distractionSecondsPrevented,
            "streak" to stat.streak,
            "quiz_seconds_spent" to stat.quizSecondsSpent,
            "target_app_seconds_spent" to stat.targetAppSecondsSpent,
        )
    }

    suspend fun getStudyStatsRange(days: Int): List<Map<String, Any?>> {
        val safeDays = if (days < 1) 1 else days
        val end = LocalDate.now()
        val start = end.minusDays((safeDays - 1).toLong())
        val fmt = DateTimeFormatter.ISO_LOCAL_DATE

        return db.studyStatDao()
            .getByDateRange(start.format(fmt), end.format(fmt))
            .map { stat ->
                mapOf(
                    "id" to stat.id,
                    "date_key" to stat.dateKey,
                    "questions_answered" to stat.questionsAnswered,
                    "questions_correct" to stat.questionsCorrect,
                    "distraction_seconds_prevented" to stat.distractionSecondsPrevented,
                    "streak" to stat.streak,
                    "quiz_seconds_spent" to stat.quizSecondsSpent,
                    "target_app_seconds_spent" to stat.targetAppSecondsSpent,
                )
            }
    }

    private suspend fun recordTimedUsage(
        startedAt: String?,
        endedAt: String?,
        quizSecondsDelta: Boolean,
        targetAppSecondsDelta: Boolean,
    ) {
        val startInstant = parseInstant(startedAt) ?: return
        val endInstant = parseInstant(endedAt) ?: return
        if (!endInstant.isAfter(startInstant)) {
            return
        }

        var cursor = startInstant.atZone(systemZone)
        val zonedEnd = endInstant.atZone(systemZone)

        while (cursor.toLocalDate().isBefore(zonedEnd.toLocalDate())) {
            val nextDayStart = cursor.toLocalDate().plusDays(1).atStartOfDay(systemZone)
            val seconds = Duration.between(cursor, nextDayStart).seconds.toInt()
            addUsageSeconds(
                date = cursor.toLocalDate(),
                quizSeconds = if (quizSecondsDelta) seconds else 0,
                targetAppSeconds = if (targetAppSecondsDelta) seconds else 0,
            )
            cursor = nextDayStart
        }

        val trailingSeconds = Duration.between(cursor, zonedEnd).seconds.toInt()
        addUsageSeconds(
            date = cursor.toLocalDate(),
            quizSeconds = if (quizSecondsDelta) trailingSeconds else 0,
            targetAppSeconds = if (targetAppSecondsDelta) trailingSeconds else 0,
        )
    }

    private suspend fun addUsageSeconds(
        date: LocalDate,
        quizSeconds: Int,
        targetAppSeconds: Int,
    ) {
        if (quizSeconds <= 0 && targetAppSeconds <= 0) {
            return
        }

        val dateKey = date.toString()
        val existing = db.studyStatDao().getByDate(dateKey)
        if (existing == null) {
            db.studyStatDao().insert(
                StudyStatEntity(
                    dateKey = dateKey,
                    questionsAnswered = 0,
                    questionsCorrect = 0,
                    distractionSecondsPrevented = 0,
                    streak = 0,
                    quizSecondsSpent = quizSeconds,
                    targetAppSecondsSpent = targetAppSeconds,
                )
            )
            return
        }

        db.studyStatDao().update(
            existing.copy(
                quizSecondsSpent = existing.quizSecondsSpent + quizSeconds,
                targetAppSecondsSpent =
                    existing.targetAppSecondsSpent + targetAppSeconds,
            )
        )
    }

    private fun parseInstant(value: String?): Instant? {
        val normalized = value?.trim().orEmpty()
        if (normalized.isBlank()) {
            return null
        }

        return runCatching { Instant.parse(normalized) }.getOrNull()
            ?: runCatching {
                LocalDateTime.parse(normalized).atZone(systemZone).toInstant()
            }.getOrNull()
    }

    private fun normalizeExtractedImagesJson(raw: Any?): String {
        val rows = when (raw) {
            is String -> decodeExtractedImageRows(raw)
            is List<*> -> raw.mapNotNull { entry -> entry as? Map<*, *> }
            else -> emptyList()
        }

        if (rows.isEmpty()) {
            return "[]"
        }

        val json = JSONArray()
        rows.forEach { row ->
            val normalized = normalizeExtractedImageRow(row) ?: return@forEach
            json.put(normalized)
        }
        return json.toString()
    }

    private fun decodeExtractedImageRows(raw: String): List<Map<*, *>> {
        val trimmed = raw.trim()
        if (trimmed.isBlank()) {
            return emptyList()
        }
        return try {
            val json = JSONArray(trimmed)
            buildList {
                for (index in 0 until json.length()) {
                    val item = json.optJSONObject(index) ?: continue
                    add(item.toMap())
                }
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun normalizeExtractedImageRow(raw: Map<*, *>): JSONObject? {
        val path = (raw["path"] as? String)?.trim().orEmpty()
        if (path.isBlank()) {
            return null
        }

        val sourceFileName = (raw["source_file_name"] as? String)?.trim().orEmpty()
        val mimeType = (raw["mime_type"] as? String)?.trim().orEmpty()
        val width = (raw["width"] as? Number)?.toInt() ?: 0
        val height = (raw["height"] as? Number)?.toInt() ?: 0

        return JSONObject().apply {
            put("path", path)
            if (sourceFileName.isNotEmpty()) {
                put("source_file_name", sourceFileName)
            }
            if (mimeType.isNotEmpty()) {
                put("mime_type", mimeType)
            }
            put("width", width)
            put("height", height)
        }
    }

    private fun JSONObject.toMap(): Map<String, Any?> {
        val out = mutableMapOf<String, Any?>()
        val iterator = keys()
        while (iterator.hasNext()) {
            val key = iterator.next()
            out[key] = when (val value = opt(key)) {
                JSONObject.NULL -> null
                else -> value
            }
        }
        return out
    }
}
