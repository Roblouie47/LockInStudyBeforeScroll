package com.lockin.app.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.app.data.room.entities.StudyFileEntity

@Dao
interface StudyFileDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(entity: StudyFileEntity): Long

    @Query("SELECT * FROM StudyFiles ORDER BY id DESC")
    suspend fun getAll(): List<StudyFileEntity>

    @Query("DELETE FROM StudyFiles WHERE file_name = :fileName")
    suspend fun deleteByFileName(fileName: String)
}
