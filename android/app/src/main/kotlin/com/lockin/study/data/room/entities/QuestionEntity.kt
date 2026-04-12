package com.lockin.study.data.room.entities

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey

@Entity(
    tableName = "Questions",
    foreignKeys = [
        ForeignKey(
            entity = NoteEntity::class,
            parentColumns = ["id"],
            childColumns = ["note_id"],
            onDelete = ForeignKey.CASCADE
        )
    ],
    indices = [Index("note_id")]
)
data class QuestionEntity(
    @PrimaryKey(autoGenerate = true)
    val id: Int = 0,
    @ColumnInfo(name = "note_id")
    val noteId: Int,
    @ColumnInfo(name = "question_text")
    val questionText: String,
    @ColumnInfo(name = "option_a")
    val optionA: String,
    @ColumnInfo(name = "option_b")
    val optionB: String,
    @ColumnInfo(name = "option_c")
    val optionC: String,
    @ColumnInfo(name = "option_d")
    val optionD: String,
    @ColumnInfo(name = "correct_option")
    val correctOption: Int,
    val difficulty: String,
    @ColumnInfo(name = "source_file")
    val sourceFile: String?,
    @ColumnInfo(name = "question_type")
    val questionType: String,
    @ColumnInfo(name = "answer_payload")
    val answerPayload: String?,
    @ColumnInfo(name = "trace_payload")
    val tracePayload: String?
)
