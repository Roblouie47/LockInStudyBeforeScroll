package com.lockin.study.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Update
import com.lockin.study.data.room.entities.StudyStatEntity

@Dao
interface StudyStatDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(stat: StudyStatEntity): Long

    @Update
    suspend fun update(stat: StudyStatEntity)

    @Query("SELECT * FROM StudyStats WHERE date_key = :dateKey LIMIT 1")
    suspend fun getByDate(dateKey: String): StudyStatEntity?

    @Query("SELECT * FROM StudyStats WHERE date_key BETWEEN :startDate AND :endDate ORDER BY date_key ASC")
    suspend fun getByDateRange(startDate: String, endDate: String): List<StudyStatEntity>
}
