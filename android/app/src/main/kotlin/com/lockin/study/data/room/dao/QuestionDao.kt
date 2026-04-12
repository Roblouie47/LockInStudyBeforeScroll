package com.lockin.study.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.study.data.room.entities.QuestionEntity

@Dao
interface QuestionDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(questions: List<QuestionEntity>)

        @Query(
                """
                SELECT * FROM Questions
                WHERE (:noteId IS NULL OR note_id = :noteId)
                    AND (:difficulty IS NULL OR difficulty = :difficulty)
                    AND (:sourceFile IS NULL OR source_file = :sourceFile)
                ORDER BY RANDOM()
                """
        )
        suspend fun getQuestions(noteId: Int?, difficulty: String?, sourceFile: String?): List<QuestionEntity>

        @Query("DELETE FROM Questions WHERE source_file = :sourceFile")
        suspend fun deleteBySourceFile(sourceFile: String)

        @Query(
            "DELETE FROM Questions WHERE lower(trim(source_file)) = lower(trim(:sourceFile))"
        )
        suspend fun deleteBySourceFileNormalized(sourceFile: String)

        @Query("DELETE FROM Questions WHERE id = :id")
        suspend fun deleteById(id: Int): Int

        @Query(
            """
            SELECT * FROM Questions
            WHERE source_file = :sourceFile
            ORDER BY id DESC
            """
        )
        suspend fun getBySourceFile(sourceFile: String): List<QuestionEntity>

        @Query(
            """
            UPDATE Questions
            SET question_text = :questionText,
                option_a = :optionA,
                option_b = :optionB,
                option_c = :optionC,
                option_d = :optionD,
                correct_option = :correctOption,
                difficulty = :difficulty,
                source_file = :sourceFile,
                question_type = :questionType,
                answer_payload = :answerPayload,
                trace_payload = :tracePayload
            WHERE id = :id
            """
        )
        suspend fun updateQuestionById(
            id: Int,
            questionText: String,
            optionA: String,
            optionB: String,
            optionC: String,
            optionD: String,
            correctOption: Int,
            difficulty: String,
            sourceFile: String?,
            questionType: String,
            answerPayload: String?,
            tracePayload: String?
        ): Int

        @Query("SELECT COUNT(*) FROM Questions WHERE note_id = :noteId")
        suspend fun countByNoteId(noteId: Int): Int

        @Query("UPDATE Questions SET note_id = :newNoteId WHERE note_id = :oldNoteId")
        suspend fun reassignNoteId(oldNoteId: Int, newNoteId: Int): Int

        @Query("UPDATE Questions SET source_file = :newFileName WHERE source_file = :oldFileName")
        suspend fun renameSourceFile(oldFileName: String, newFileName: String): Int
}
