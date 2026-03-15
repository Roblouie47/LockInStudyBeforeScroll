package com.lockin.app

import android.content.Intent
import android.net.Uri
import android.content.ComponentName
import android.content.pm.PackageManager
import android.provider.Settings
import com.lockin.app.data.LockInRepository
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.lockin.app.service.ForegroundAppMonitorService
import com.lockin.app.service.LockedAppsStore
import com.lockin.app.service.MonitoringDiagnostics
import com.lockin.app.service.PermissionUtils
import com.lockin.app.util.DocumentTextExtractor
import com.lockin.app.util.nlp.NlpQuestionGenerator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking

class MainActivity : FlutterActivity() {
    private val channelName = "lockin/native"
    private var pendingLockPayload: Map<String, Any?>? = null
    private val repository by lazy { LockInRepository(this) }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pendingLockPayload = extractLockPayload(intent)
    }

    override fun onResume() {
        super.onResume()
        if (pendingLockPayload == null) {
            pendingLockPayload = extractLockPayload(intent)
        }
    }

    private fun extractLockPayload(intent: Intent?): Map<String, Any?>? {
        if (intent == null || !intent.getBooleanExtra("show_lock_overlay", false)) {
            return null
        }

        return mapOf(
            "showLockOverlay" to true,
            "lockedPackage" to intent.getStringExtra("locked_package"),
            "requiredCorrectAnswers" to intent.getIntExtra("required_correct_answers", 3)
        )
    }

    private fun toStringKeyMap(map: Map<*, *>): Map<String, Any?> {
        return map.entries.associate { (key, value) -> key.toString() to value }
    }

    private fun buildStabilityChecks(): Map<String, Any?> {
        val hasAll = PermissionUtils.hasAllRequiredPermissions(this)
        val receiverEnabled = try {
            val info = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
                packageManager.getReceiverInfo(
                    ComponentName(this, com.lockin.app.receiver.BootCompletedReceiver::class.java),
                    PackageManager.ComponentInfoFlags.of(0)
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getReceiverInfo(
                    ComponentName(this, com.lockin.app.receiver.BootCompletedReceiver::class.java),
                    0
                )
            }
            info.enabled
        } catch (_: Exception) {
            false
        }

        return mapOf(
            "permissions_healthy" to hasAll,
            "boot_receiver_enabled" to receiverEnabled,
            "monitor_start_allowed" to hasAll,
            "force_stop_requires_manual_restart" to true
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermissions" -> {
                        result.success(PermissionUtils.permissionStatus(this))
                    }
                    "openUsageAccessSettings" -> {
                        startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                        result.success(true)
                    }
                    "openOverlaySettings" -> {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        )
                        startActivity(intent)
                        result.success(true)
                    }
                    "openAccessibilitySettings" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(true)
                    }
                    "startMonitoring" -> {
                        val missing = PermissionUtils.missingRequiredPermissions(this)
                        if (missing.isNotEmpty()) {
                            result.error(
                                "MISSING_PERMISSIONS",
                                "Required permissions are missing",
                                mapOf(
                                    "missing" to missing,
                                    "permissions" to PermissionUtils.permissionStatus(this)
                                )
                            )
                            return@setMethodCallHandler
                        }
                        startService(Intent(this, ForegroundAppMonitorService::class.java))
                        result.success(true)
                    }
                    "stopMonitoring" -> {
                        stopService(Intent(this, ForegroundAppMonitorService::class.java))
                        result.success(true)
                    }
                    "getMonitoringDiagnostics" -> {
                        result.success(MonitoringDiagnostics.snapshot(this))
                    }
                    "getStabilityChecks" -> {
                        result.success(buildStabilityChecks())
                    }
                    "syncLockedApps" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageNames = (args?.get("packageNames") as? List<*>)
                            ?.filterIsInstance<String>()
                            ?: emptyList()
                        LockedAppsStore.replace(packageNames)
                        result.success(true)
                    }
                    "consumePendingLockRequest" -> {
                        val payload = pendingLockPayload
                        pendingLockPayload = null
                        result.success(payload)
                    }
                    "insertNote" -> {
                        val args = call.arguments as? Map<*, *>
                        val note = args?.get("note") as? Map<*, *> ?: emptyMap<String, Any?>()
                        val id = runBlocking(Dispatchers.IO) {
                            repository.insertNote(toStringKeyMap(note))
                        }
                        result.success(id)
                    }
                    "getNotes" -> {
                        val rows = runBlocking(Dispatchers.IO) { repository.getNotes() }
                        result.success(rows)
                    }
                    "deleteNote" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? Number)?.toInt() ?: 0
                        runBlocking(Dispatchers.IO) { repository.deleteNote(id) }
                        result.success(true)
                    }
                    "insertQuestions" -> {
                        val args = call.arguments as? Map<*, *>
                        val questions = (args?.get("questions") as? List<*>)
                            ?.mapNotNull { it as? Map<*, *> }
                            ?.map { toStringKeyMap(it) }
                            ?: emptyList()
                        runBlocking(Dispatchers.IO) {
                            repository.insertQuestions(questions)
                        }
                        result.success(true)
                    }
                    "getQuestions" -> {
                        val args = call.arguments as? Map<*, *>
                        val noteId = (args?.get("noteId") as? Number)?.toInt()
                        val difficulty = (args?.get("difficulty") as? String)?.lowercase()
                        val sourceFile = args?.get("sourceFile") as? String
                        val rows = runBlocking(Dispatchers.IO) {
                            repository.getQuestions(noteId, difficulty, sourceFile)
                        }
                        result.success(rows)
                    }
                    "insertStudyFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val studyFile = (args?.get("studyFile") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        val id = runBlocking(Dispatchers.IO) {
                            repository.insertStudyFile(studyFile)
                        }
                        result.success(id)
                    }
                    "getStudyFiles" -> {
                        val rows = runBlocking(Dispatchers.IO) {
                            repository.getStudyFiles()
                        }
                        result.success(rows)
                    }
                    "upsertLockedApp" -> {
                        val args = call.arguments as? Map<*, *>
                        val lockedApp = (args?.get("lockedApp") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        runBlocking(Dispatchers.IO) {
                            repository.upsertLockedApp(lockedApp)
                        }
                        val pkg = lockedApp["package_name"] as? String
                        val isLocked = (lockedApp["is_locked"] as? Number)?.toInt() == 1
                        if (!pkg.isNullOrBlank()) {
                            LockedAppsStore.setLocked(pkg, isLocked)
                        }
                        result.success(true)
                    }
                    "getLockedApps" -> {
                        val rows = runBlocking(Dispatchers.IO) { repository.getLockedApps() }
                        result.success(rows)
                    }
                    "setTemporaryUnlock" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageName = args?.get("packageName") as? String ?: ""
                        val until = args?.get("until") as? String
                        runBlocking(Dispatchers.IO) {
                            repository.setTemporaryUnlock(packageName, until)
                        }
                        LockedAppsStore.setTemporaryUnlock(packageName, until)
                        result.success(true)
                    }
                    "clearTemporaryUnlock" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageName = args?.get("packageName") as? String ?: ""
                        runBlocking(Dispatchers.IO) {
                            repository.setTemporaryUnlock(packageName, null)
                        }
                        LockedAppsStore.clearTemporaryUnlock(packageName)
                        result.success(true)
                    }
                    "recordStudyStat" -> {
                        val args = call.arguments as? Map<*, *>
                        val correct = args?.get("correct") as? Boolean ?: false
                        runBlocking(Dispatchers.IO) {
                            repository.recordStudyStat(correct)
                        }
                        result.success(true)
                    }
                    "recordStudyAttempt" -> {
                        val args = call.arguments as? Map<*, *>
                        val correct = args?.get("correct") as? Boolean ?: false
                        val difficulty = args?.get("difficulty") as? String ?: "medium"
                        val sourceFile = args?.get("sourceFile") as? String
                        runBlocking(Dispatchers.IO) {
                            repository.recordStudyAttempt(correct, difficulty, sourceFile)
                        }
                        result.success(true)
                    }
                    "getDifficultyAnalytics" -> {
                        val rows = runBlocking(Dispatchers.IO) {
                            repository.getDifficultyAnalytics()
                        }
                        result.success(rows)
                    }
                    "getTodayStats" -> {
                        val map = runBlocking(Dispatchers.IO) {
                            repository.getTodayStats()
                        }
                        result.success(map)
                    }
                    "getStudyStatsRange" -> {
                        val args = call.arguments as? Map<*, *>
                        val days = (args?.get("days") as? Number)?.toInt() ?: 7
                        val rows = runBlocking(Dispatchers.IO) {
                            repository.getStudyStatsRange(days)
                        }
                        result.success(rows)
                    }
                    "extractTextFromFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val path = args?.get("path") as? String ?: ""
                        val text = runBlocking(Dispatchers.IO) {
                            DocumentTextExtractor.extract(path)
                        }
                        result.success(text)
                    }
                    "generateQuestionsFromText" -> {
                        val args = call.arguments as? Map<*, *>
                        val noteId = (args?.get("noteId") as? Number)?.toInt() ?: 0
                        val noteText = args?.get("noteText") as? String ?: ""
                        val targetCount = (args?.get("targetCount") as? Number)?.toInt() ?: 12
                        val difficulty = (args?.get("difficulty") as? String ?: "medium").lowercase()
                        val sourceFile = args?.get("sourceFile") as? String
                        val exactMode = args?.get("exactMode") as? Boolean ?: false
                        val generated = runBlocking(Dispatchers.Default) {
                            NlpQuestionGenerator.generate(
                                noteId = noteId,
                                noteText = noteText,
                                targetCount = targetCount,
                                difficulty = difficulty,
                                sourceFile = sourceFile,
                                exactMode = exactMode
                            )
                        }
                        result.success(generated)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
