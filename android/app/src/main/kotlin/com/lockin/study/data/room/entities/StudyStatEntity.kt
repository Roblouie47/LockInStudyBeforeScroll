package com.lockin.study.data.room.entities

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "StudyStats")
data class StudyStatEntity(
    @PrimaryKey(autoGenerate = true)
    val id: Int = 0,
    @ColumnInfo(name = "date_key")
    val dateKey: String,
    @ColumnInfo(name = "questions_answered")
    val questionsAnswered: Int,
    @ColumnInfo(name = "questions_correct")
    val questionsCorrect: Int,
    @ColumnInfo(name = "distraction_seconds_prevented")
    val distractionSecondsPrevented: Int,
    val streak: Int,
    @ColumnInfo(name = "quiz_seconds_spent")
    val quizSecondsSpent: Int = 0,
    @ColumnInfo(name = "target_app_seconds_spent")
    val targetAppSecondsSpent: Int = 0,
)
