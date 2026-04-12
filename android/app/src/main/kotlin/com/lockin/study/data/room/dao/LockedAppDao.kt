package com.lockin.study.data.room.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import com.lockin.study.data.room.entities.LockedAppEntity

@Dao
interface LockedAppDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: LockedAppEntity)

    @Query("SELECT * FROM LockedApps ORDER BY app_name ASC")
    suspend fun getAll(): List<LockedAppEntity>

    @Query("UPDATE LockedApps SET temporary_unlock_until = :until WHERE package_name = :packageName")
    suspend fun setTemporaryUnlock(packageName: String, until: String?)
}
