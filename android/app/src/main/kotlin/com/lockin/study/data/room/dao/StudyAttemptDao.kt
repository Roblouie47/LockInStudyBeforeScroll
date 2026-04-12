package com.lockin.study.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.study.data.room.entities.StudyAttemptEntity

@Dao
interface StudyAttemptDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(entity: StudyAttemptEntity)

    @Query(
        """
        SELECT difficulty,
               COUNT(*) AS total,
               SUM(CASE WHEN is_correct = 1 THEN 1 ELSE 0 END) AS correct
        FROM StudyAttempts
        GROUP BY difficulty
        """
    )
    suspend fun getDifficultyAggregates(): List<DifficultyAggregateRow>
}

data class DifficultyAggregateRow(
    val difficulty: String,
    val total: Int,
    val correct: Int
)
