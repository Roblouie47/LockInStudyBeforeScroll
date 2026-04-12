package com.lockin.study.data.room.entities

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "StudyFiles")
data class StudyFileEntity(
    @PrimaryKey(autoGenerate = true)
    val id: Int = 0,
    @ColumnInfo(name = "file_name")
    val fileName: String,
    @ColumnInfo(name = "file_type")
    val fileType: String,
    @ColumnInfo(name = "extracted_text")
    val extractedText: String,
    @ColumnInfo(name = "extracted_images")
    val extractedImages: String = "[]",
    @ColumnInfo(name = "created_at")
    val createdAt: String
)
