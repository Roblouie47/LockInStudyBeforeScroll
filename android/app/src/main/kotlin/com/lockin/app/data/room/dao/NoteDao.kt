package com.lockin.app.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.app.data.room.entities.NoteEntity

@Dao
interface NoteDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(note: NoteEntity): Long

    @Query("SELECT * FROM Notes ORDER BY id DESC")
    suspend fun getAll(): List<NoteEntity>

    @Query("DELETE FROM Notes WHERE id = :id")
    suspend fun deleteById(id: Int)
}
