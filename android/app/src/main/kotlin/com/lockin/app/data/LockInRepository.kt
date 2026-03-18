package com.lockin.app.data

import android.content.Context
import com.lockin.app.data.room.LockInDatabase
import com.lockin.app.data.room.entities.LockedAppEntity
import com.lockin.app.data.room.entities.NoteEntity
import com.lockin.app.data.room.entities.QuestionEntity
import com.lockin.app.data.room.entities.StudyAttemptEntity
import com.lockin.app.data.room.entities.StudyFileEntity
import com.lockin.app.data.room.entities.StudyStatEntity
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

class LockInRepository(context: Context) {
    private val db = LockInDatabase.get(context)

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
        return db.noteDao().getAll().map {
            mapOf(
                "id" to it.id,
                "title" to it.title,
                "content" to it.content,
                "source_type" to it.sourceType,
                "created_at" to it.createdAt
            )
        }
    }

    suspend fun deleteNote(id: Int) {
        db.noteDao().deleteById(id)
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
                sourceFile = it["source_file"] as? String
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
                "source_file" to it.sourceFile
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
                "source_file" to it.sourceFile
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
            sourceFile = raw["source_file"] as? String
        )
        return updated > 0
    }

    suspend fun insertStudyFile(raw: Map<String, Any?>): Int {
        val id = db.studyFileDao().insert(
            StudyFileEntity(
                fileName = raw["file_name"] as? String ?: "Unknown",
                fileType = raw["file_type"] as? String ?: "text",
                extractedText = raw["extracted_text"] as? String ?: "",
                createdAt = raw["created_at"] as? String ?: LocalDate.now().toString()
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
                    streak = 1
                )
            )
            return
        }

        db.studyStatDao().update(
            existing.copy(
                questionsAnswered = existing.questionsAnswered + 1,
                questionsCorrect = existing.questionsCorrect + if (correct) 1 else 0,
                distractionSecondsPrevented = existing.distractionSecondsPrevented + if (correct) 45 else 0
            )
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
            "streak" to stat.streak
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
                    "streak" to stat.streak
                )
            }
    }
}
