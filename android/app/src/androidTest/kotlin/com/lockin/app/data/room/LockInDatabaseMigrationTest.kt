package com.lockin.app.data.room

import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LockInDatabaseMigrationTest {

    private val dbName = "lockin_room.db"

    @Test
    fun migrate1To2_preservesSeedDataAndCreatesIndex() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        context.deleteDatabase(dbName)

        val factory = FrameworkSQLiteOpenHelperFactory()

        val v1Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(1) {
                override fun onCreate(db: SupportSQLiteDatabase) {
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Notes (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            title TEXT NOT NULL,
                            content TEXT NOT NULL,
                            source_type TEXT NOT NULL,
                            created_at TEXT NOT NULL
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Questions (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            note_id INTEGER NOT NULL,
                            question_text TEXT NOT NULL,
                            option_a TEXT NOT NULL,
                            option_b TEXT NOT NULL,
                            option_c TEXT NOT NULL,
                            option_d TEXT NOT NULL,
                            correct_option INTEGER NOT NULL,
                            FOREIGN KEY(note_id) REFERENCES Notes(id) ON DELETE CASCADE
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS LockedApps (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            package_name TEXT NOT NULL,
                            app_name TEXT NOT NULL,
                            is_locked INTEGER NOT NULL,
                            temporary_unlock_until TEXT
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS StudyStats (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            date_key TEXT NOT NULL,
                            questions_answered INTEGER NOT NULL,
                            questions_correct INTEGER NOT NULL,
                            distraction_seconds_prevented INTEGER NOT NULL,
                            streak INTEGER NOT NULL
                        )
                        """.trimIndent()
                    )

                    db.execSQL(
                        "INSERT INTO Notes (title, content, source_type, created_at) VALUES ('Seed', 'Cell theory', 'manual', '2026-03-15')"
                    )
                    db.execSQL(
                        "INSERT INTO LockedApps (package_name, app_name, is_locked, temporary_unlock_until) VALUES ('com.instagram.android', 'Instagram', 1, NULL)"
                    )
                }

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {
                    // No-op for base creation helper.
                }
            })
            .build()

        factory.create(v1Config).writableDatabase.close()

        val v2Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(2) {
                override fun onCreate(db: SupportSQLiteDatabase) {
                    // Existing database expected from v1.
                }

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {
                    if (oldVersion == 1 && newVersion == 2) {
                        LockInDatabase.MIGRATION_1_2.migrate(db)
                    }
                }
            })
            .build()

        val db = factory.create(v2Config).writableDatabase

        db.query("SELECT COUNT(*) FROM Notes").use { cursor ->
            cursor.moveToFirst()
            assertEquals(1, cursor.getInt(0))
        }

        db.query("SELECT COUNT(*) FROM LockedApps WHERE package_name = 'com.instagram.android'").use { cursor ->
            cursor.moveToFirst()
            assertEquals(1, cursor.getInt(0))
        }

        db.query("PRAGMA index_list('LockedApps')").use { cursor ->
            var hasIndex = false
            while (cursor.moveToNext()) {
                val indexName = cursor.getString(1)
                if (indexName == "index_LockedApps_package_name") {
                    hasIndex = true
                    break
                }
            }
            assertEquals(true, hasIndex)
        }

        db.close()
    }

    @Test
    fun migrate2To3_addsQuestionColumnsAndStudyFilesTable() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        context.deleteDatabase(dbName)
        val factory = FrameworkSQLiteOpenHelperFactory()

        val v2Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(2) {
                override fun onCreate(db: SupportSQLiteDatabase) {
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Notes (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            title TEXT NOT NULL,
                            content TEXT NOT NULL,
                            source_type TEXT NOT NULL,
                            created_at TEXT NOT NULL
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Questions (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            note_id INTEGER NOT NULL,
                            question_text TEXT NOT NULL,
                            option_a TEXT NOT NULL,
                            option_b TEXT NOT NULL,
                            option_c TEXT NOT NULL,
                            option_d TEXT NOT NULL,
                            correct_option INTEGER NOT NULL,
                            FOREIGN KEY(note_id) REFERENCES Notes(id) ON DELETE CASCADE
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS LockedApps (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            package_name TEXT NOT NULL,
                            app_name TEXT NOT NULL,
                            is_locked INTEGER NOT NULL,
                            temporary_unlock_until TEXT
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS StudyStats (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            date_key TEXT NOT NULL,
                            questions_answered INTEGER NOT NULL,
                            questions_correct INTEGER NOT NULL,
                            distraction_seconds_prevented INTEGER NOT NULL,
                            streak INTEGER NOT NULL
                        )
                        """.trimIndent()
                    )
                }

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {
                    // no-op
                }
            })
            .build()

        factory.create(v2Config).writableDatabase.close()

        val v3Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(3) {
                override fun onCreate(db: SupportSQLiteDatabase) {}

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {
                    if (oldVersion == 2 && newVersion == 3) {
                        LockInDatabase.MIGRATION_2_3.migrate(db)
                    }
                }
            })
            .build()

        val db = factory.create(v3Config).writableDatabase

        db.query("PRAGMA table_info('Questions')").use { cursor ->
            var hasDifficulty = false
            var hasSourceFile = false
            while (cursor.moveToNext()) {
                when (cursor.getString(1)) {
                    "difficulty" -> hasDifficulty = true
                    "source_file" -> hasSourceFile = true
                }
            }
            assertEquals(true, hasDifficulty)
            assertEquals(true, hasSourceFile)
        }

        db.query("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='StudyFiles'").use { cursor ->
            cursor.moveToFirst()
            assertEquals(1, cursor.getInt(0))
        }

        db.close()
    }

    @Test
    fun migrate3To4_addsStudyAttemptsTable() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        context.deleteDatabase(dbName)
        val factory = FrameworkSQLiteOpenHelperFactory()

        val v3Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(3) {
                override fun onCreate(db: SupportSQLiteDatabase) {
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Notes (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            title TEXT NOT NULL,
                            content TEXT NOT NULL,
                            source_type TEXT NOT NULL,
                            created_at TEXT NOT NULL
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Questions (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            note_id INTEGER NOT NULL,
                            question_text TEXT NOT NULL,
                            option_a TEXT NOT NULL,
                            option_b TEXT NOT NULL,
                            option_c TEXT NOT NULL,
                            option_d TEXT NOT NULL,
                            correct_option INTEGER NOT NULL,
                            difficulty TEXT NOT NULL DEFAULT 'medium',
                            source_file TEXT,
                            FOREIGN KEY(note_id) REFERENCES Notes(id) ON DELETE CASCADE
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS LockedApps (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            package_name TEXT NOT NULL,
                            app_name TEXT NOT NULL,
                            is_locked INTEGER NOT NULL,
                            temporary_unlock_until TEXT
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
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
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS StudyStats (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            date_key TEXT NOT NULL,
                            questions_answered INTEGER NOT NULL,
                            questions_correct INTEGER NOT NULL,
                            distraction_seconds_prevented INTEGER NOT NULL,
                            streak INTEGER NOT NULL
                        )
                        """.trimIndent()
                    )
                }

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {}
            })
            .build()

        factory.create(v3Config).writableDatabase.close()

        val v4Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(4) {
                override fun onCreate(db: SupportSQLiteDatabase) {}

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {
                    if (oldVersion == 3 && newVersion == 4) {
                        LockInDatabase.MIGRATION_3_4.migrate(db)
                    }
                }
            })
            .build()

        val db = factory.create(v4Config).writableDatabase
        db.query("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='StudyAttempts'").use { cursor ->
            cursor.moveToFirst()
            assertEquals(1, cursor.getInt(0))
        }
        db.close()
    }

    @Test
    fun migrate1To4_fullChain_preservesNotes() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        context.deleteDatabase(dbName)
        val factory = FrameworkSQLiteOpenHelperFactory()

        val v1Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(1) {
                override fun onCreate(db: SupportSQLiteDatabase) {
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Notes (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            title TEXT NOT NULL,
                            content TEXT NOT NULL,
                            source_type TEXT NOT NULL,
                            created_at TEXT NOT NULL
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS Questions (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            note_id INTEGER NOT NULL,
                            question_text TEXT NOT NULL,
                            option_a TEXT NOT NULL,
                            option_b TEXT NOT NULL,
                            option_c TEXT NOT NULL,
                            option_d TEXT NOT NULL,
                            correct_option INTEGER NOT NULL,
                            FOREIGN KEY(note_id) REFERENCES Notes(id) ON DELETE CASCADE
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS LockedApps (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            package_name TEXT NOT NULL,
                            app_name TEXT NOT NULL,
                            is_locked INTEGER NOT NULL,
                            temporary_unlock_until TEXT
                        )
                        """.trimIndent()
                    )
                    db.execSQL(
                        """
                        CREATE TABLE IF NOT EXISTS StudyStats (
                            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                            date_key TEXT NOT NULL,
                            questions_answered INTEGER NOT NULL,
                            questions_correct INTEGER NOT NULL,
                            distraction_seconds_prevented INTEGER NOT NULL,
                            streak INTEGER NOT NULL
                        )
                        """.trimIndent()
                    )
                    db.execSQL("INSERT INTO Notes (title, content, source_type, created_at) VALUES ('Legacy', 'physics chapter', 'manual', '2026-03-15')")
                }

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {}
            })
            .build()

        factory.create(v1Config).writableDatabase.close()

        val v4Config = SupportSQLiteOpenHelper.Configuration.builder(context)
            .name(dbName)
            .callback(object : SupportSQLiteOpenHelper.Callback(4) {
                override fun onCreate(db: SupportSQLiteDatabase) {}

                override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) {
                    if (oldVersion == 1 && newVersion == 4) {
                        LockInDatabase.MIGRATION_1_2.migrate(db)
                        LockInDatabase.MIGRATION_2_3.migrate(db)
                        LockInDatabase.MIGRATION_3_4.migrate(db)
                    }
                }
            })
            .build()

        val db = factory.create(v4Config).writableDatabase
        db.query("SELECT COUNT(*) FROM Notes WHERE title = 'Legacy'").use { cursor ->
            cursor.moveToFirst()
            assertEquals(1, cursor.getInt(0))
        }
        db.query("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='StudyAttempts'").use { cursor ->
            cursor.moveToFirst()
            assertEquals(1, cursor.getInt(0))
        }
        db.close()
    }
}
