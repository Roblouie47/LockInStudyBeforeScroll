package com.lockin.study.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.study.data.room.entities.StudyFileEntity

@Dao
interface StudyFileDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(entity: StudyFileEntity): Long

    @Query("SELECT * FROM StudyFiles ORDER BY created_at DESC, id DESC")
    suspend fun getAll(): List<StudyFileEntity>

    @Query(
        """
        SELECT * FROM StudyFiles
        WHERE lower(trim(file_name)) = lower(trim(:fileName))
        ORDER BY id DESC
        LIMIT 1
        """
    )
    suspend fun findLatestByFileNameNormalized(fileName: String): StudyFileEntity?

    @Query("DELETE FROM StudyFiles WHERE file_name = :fileName")
    suspend fun deleteByFileName(fileName: String)

    @Query(
        "DELETE FROM StudyFiles WHERE lower(trim(file_name)) = lower(trim(:fileName))"
    )
    suspend fun deleteByFileNameNormalized(fileName: String)

    @Query(
        """
        DELETE FROM StudyFiles
        WHERE lower(trim(file_name)) = lower(trim(:fileName))
          AND id != :keepId
        """
    )
    suspend fun deleteDuplicateRowsByNormalizedFileNameExceptId(
        fileName: String,
        keepId: Int,
    )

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

    @Query(
        """
        UPDATE StudyFiles
        SET file_name = :fileName,
            file_type = :fileType,
            extracted_text = :extractedText,
            extracted_images = :extractedImages,
            created_at = :createdAt
        WHERE id = :id
        """
    )
    suspend fun replaceContentById(
        id: Int,
        fileName: String,
        fileType: String,
        extractedText: String,
        extractedImages: String,
        createdAt: String,
    ): Int
}
