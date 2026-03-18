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

    @Query(
        "DELETE FROM StudyFiles WHERE lower(trim(file_name)) = lower(trim(:fileName))"
    )
    suspend fun deleteByFileNameNormalized(fileName: String)

    @Query(
        """
        UPDATE StudyFiles
        SET file_name = :fileName,
            file_type = :fileType,
            extracted_text = :extractedText
        WHERE id = :id
        """
    )
    suspend fun updateById(
        id: Int,
        fileName: String,
        fileType: String,
        extractedText: String,
    ): Int
}
