package com.lockin.study.data.room.entities

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "LockedApps")
data class LockedAppEntity(
    @PrimaryKey(autoGenerate = true)
    val id: Int = 0,
    @ColumnInfo(name = "package_name")
    val packageName: String,
    @ColumnInfo(name = "app_name")
    val appName: String,
    @ColumnInfo(name = "is_locked")
    val isLocked: Int,
    @ColumnInfo(name = "temporary_unlock_until")
    val temporaryUnlockUntil: String?
)
