package com.lockin.app.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.app.data.room.entities.QuestionEntity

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
}
