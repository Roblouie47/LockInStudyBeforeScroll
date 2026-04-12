package com.lockin.study.data.room

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import com.lockin.study.data.room.dao.LockedAppDao
import com.lockin.study.data.room.dao.NoteDao
import com.lockin.study.data.room.dao.QuestionDao
import com.lockin.study.data.room.dao.StudyAttemptDao
import com.lockin.study.data.room.dao.StudyFileDao
import com.lockin.study.data.room.dao.StudyStatDao
import com.lockin.study.data.room.entities.LockedAppEntity
import com.lockin.study.data.room.entities.NoteEntity
import com.lockin.study.data.room.entities.QuestionEntity
import com.lockin.study.data.room.entities.StudyAttemptEntity
import com.lockin.study.data.room.entities.StudyFileEntity
import com.lockin.study.data.room.entities.StudyStatEntity

@Database(
    entities = [
        NoteEntity::class,
        QuestionEntity::class,
        LockedAppEntity::class,
        StudyFileEntity::class,
        StudyAttemptEntity::class,
        StudyStatEntity::class
    ],
    version = 8,
    exportSchema = true
)
abstract class LockInDatabase : RoomDatabase() {
    abstract fun noteDao(): NoteDao
    abstract fun questionDao(): QuestionDao
    abstract fun lockedAppDao(): LockedAppDao
    abstract fun studyFileDao(): StudyFileDao
    abstract fun studyAttemptDao(): StudyAttemptDao
    abstract fun studyStatDao(): StudyStatDao

    companion object {
        @Volatile
        private var INSTANCE: LockInDatabase? = null

        val MIGRATION_1_2 = object : Migration(1, 2) {
            override fun migrate(database: SupportSQLiteDatabase) {
                database.execSQL(
                    "CREATE INDEX IF NOT EXISTS index_LockedApps_package_name ON LockedApps(package_name)"
                )
            }
        }

        val MIGRATION_2_3 = object : Migration(2, 3) {
            override fun migrate(database: SupportSQLiteDatabase) {
                database.execSQL("ALTER TABLE Questions ADD COLUMN difficulty TEXT NOT NULL DEFAULT 'medium'")
                database.execSQL("ALTER TABLE Questions ADD COLUMN source_file TEXT")
                database.execSQL(
                    """
                    CREATE TABLE IF NOT EXISTS StudyFiles (
                        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                        file_name TEXT NOT NULL,
                        file_type TEXT NOT NULL,
                        extracted_text TEXT NOT NULL,
                        created_at TEXT NOT NULL
                    )
                    """.trimIndent()
                )
            }
        }

        val MIGRATION_3_4 = object : Migration(3, 4) {
            override fun migrate(database: SupportSQLiteDatabase) {
                database.execSQL(
                    """
                    CREATE TABLE IF NOT EXISTS StudyAttempts (
                        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                        difficulty TEXT NOT NULL,
                        is_correct INTEGER NOT NULL,
                        source_file TEXT,
                        created_at TEXT NOT NULL
                    )
                    """.trimIndent()
                )
            }
        }

        val MIGRATION_4_5 = object : Migration(4, 5) {
            override fun migrate(database: SupportSQLiteDatabase) {
                database.execSQL(
                    "ALTER TABLE StudyStats ADD COLUMN quiz_seconds_spent INTEGER NOT NULL DEFAULT 0"
                )
                database.execSQL(
                    "ALTER TABLE StudyStats ADD COLUMN target_app_seconds_spent INTEGER NOT NULL DEFAULT 0"
                )
            }
        }

        val MIGRATION_5_6 = object : Migration(5, 6) {
            override fun migrate(database: SupportSQLiteDatabase) {
                database.execSQL(
                    "ALTER TABLE Questions ADD COLUMN trace_payload TEXT"
                )
            }
        }

        val MIGRATION_6_7 = object : Migration(6, 7) {
            override fun migrate(database: SupportSQLiteDatabase) {
                database.execSQL(
                    "ALTER TABLE Questions ADD COLUMN question_type TEXT NOT NULL DEFAULT 'multiple_choice'"
                )
                database.execSQL(
                    "ALTER TABLE Questions ADD COLUMN answer_payload TEXT"
                )
            }
        }

        val MIGRATION_7_8 = object : Migration(7, 8) {
            override fun migrate(database: SupportSQLiteDatabase) {
                database.execSQL(
                    "ALTER TABLE StudyFiles ADD COLUMN extracted_images TEXT NOT NULL DEFAULT '[]'"
                )
            }
        }

        fun get(context: Context): LockInDatabase {
            return INSTANCE ?: synchronized(this) {
                INSTANCE ?: Room.databaseBuilder(
                    context.applicationContext,
                    LockInDatabase::class.java,
                    "lockin_room.db"
                )
                    .addMigrations(
                        MIGRATION_1_2,
                        MIGRATION_2_3,
                        MIGRATION_3_4,
                        MIGRATION_4_5,
                        MIGRATION_5_6,
                        MIGRATION_6_7,
                        MIGRATION_7_8,
                    )
                    .build()
                    .also { INSTANCE = it }
            }
        }
    }
}
