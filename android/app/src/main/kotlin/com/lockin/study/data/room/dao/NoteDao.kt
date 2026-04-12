package com.lockin.study.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.study.data.room.entities.NoteEntity

@Dao
interface NoteDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(note: NoteEntity): Long

    @Query("SELECT * FROM Notes ORDER BY id DESC")
    suspend fun getAll(): List<NoteEntity>

    @Query("SELECT * FROM Notes WHERE source_type = :sourceType ORDER BY id DESC LIMIT 1")
    suspend fun getLatestBySourceType(sourceType: String): NoteEntity?

    @Query("DELETE FROM Notes WHERE id = :id")
    suspend fun deleteById(id: Int)

        @Query(
                """
                DELETE FROM Notes
                WHERE source_type = :sourceType
                    AND id NOT IN (SELECT DISTINCT note_id FROM Questions)
                """
        )
        suspend fun deleteUnreferencedBySourceType(sourceType: String): Int

    @Query(
        """
        UPDATE Notes
        SET title = :title,
            content = :content,
            source_type = :sourceType
        WHERE id = :id
        """
    )
    suspend fun updateById(
        id: Int,
        title: String,
        content: String,
        sourceType: String,
    ): Int
}
