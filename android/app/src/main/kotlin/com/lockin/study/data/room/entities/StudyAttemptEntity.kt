package com.lockin.study.data.room.entities

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "StudyAttempts")
data class StudyAttemptEntity(
    @PrimaryKey(autoGenerate = true)
    val id: Int = 0,
    val difficulty: String,
    @ColumnInfo(name = "is_correct")
    val isCorrect: Int,
    @ColumnInfo(name = "source_file")
    val sourceFile: String?,
    @ColumnInfo(name = "created_at")
    val createdAt: String
)
