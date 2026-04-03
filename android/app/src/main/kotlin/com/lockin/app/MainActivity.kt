package com.lockin.app

import android.content.Intent
import android.net.Uri
import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.lockin.app.data.LockInRepository
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.IntegrityTokenRequest
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.lockin.app.service.ForegroundAppMonitorService
import com.lockin.app.service.LockedAppsStore
import com.lockin.app.service.MonitoringDiagnostics
import com.lockin.app.service.PermissionUtils
import com.lockin.app.util.AppLaunchHelper
import com.lockin.app.util.DocumentTextExtractor
import com.lockin.app.util.nlp.NlpQuestionGenerator
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking

class MainActivity : FlutterActivity() {
    private val channelName = "lockin/native"
    private var pendingLockPayload: Map<String, Any?>? = null
    private val repository by lazy { LockInRepository(this) }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pendingLockPayload = consumeLockPayload(intent)
    }

    override fun onResume() {
        super.onResume()
        if (pendingLockPayload == null) {
            pendingLockPayload = consumeLockPayload(intent)
        }
    }

    private fun consumeLockPayload(intent: Intent?): Map<String, Any?>? {
        val payload = extractLockPayload(intent) ?: return null
        intent?.removeExtra("show_lock_overlay")
        intent?.removeExtra("locked_package")
        intent?.removeExtra("required_correct_answers")
        intent?.removeExtra("relock_interval_minutes")
        intent?.removeExtra("quiz_type")
        intent?.removeExtra("quiz_types")
        intent?.removeExtra("source_files")
        setIntent(intent)
        return payload
    }

    private fun extractLockPayload(intent: Intent?): Map<String, Any?>? {
        if (intent == null || !intent.getBooleanExtra("show_lock_overlay", false)) {
            return null
        }

        val quizTypes = intent.getStringArrayListExtra("quiz_types")
            ?.map { it.trim().lowercase() }
            ?.filter { it.isNotBlank() }
            ?.distinct()
            ?: emptyList()
        val sourceFiles = intent.getStringArrayListExtra("source_files")
            ?.map { it.trim() }
            ?.filter { it.isNotBlank() }
            ?.distinct()
            ?: emptyList()

        return mapOf(
            "showLockOverlay" to true,
            "lockedPackage" to intent.getStringExtra("locked_package"),
            "requiredCorrectAnswers" to intent.getIntExtra("required_correct_answers", 3),
            "relockIntervalMinutes" to intent.getIntExtra("relock_interval_minutes", 10),
            "quizTypes" to quizTypes,
            "sourceFiles" to sourceFiles,
        )
    }

    private fun toStringKeyMap(map: Map<*, *>): Map<String, Any?> {
        return map.entries.associate { (key, value) -> key.toString() to value }
    }

    private fun buildStabilityChecks(): Map<String, Any?> {
        val hasAll = PermissionUtils.hasAllRequiredPermissions(this)
        val powerManager = getSystemService(POWER_SERVICE) as PowerManager
        val batteryOptimizationIgnored = powerManager.isIgnoringBatteryOptimizations(packageName)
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
            "battery_optimization_ignored" to batteryOptimizationIgnored,
            "device_manufacturer" to Build.MANUFACTURER,
            "device_model" to Build.MODEL,
            "boot_receiver_enabled" to receiverEnabled,
            "monitor_start_allowed" to hasAll,
            "force_stop_requires_manual_restart" to true
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PDFBoxResourceLoader.init(applicationContext)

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
                    "openBatteryOptimizationSettings" -> {
                        val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                        startActivity(intent)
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
                        ContextCompat.startForegroundService(
                            this,
                            Intent(this, ForegroundAppMonitorService::class.java)
                        )
                        result.success(true)
                    }
                    "stopMonitoring" -> {
                        stopService(Intent(this, ForegroundAppMonitorService::class.java))
                        result.success(true)
                    }
                    "getLaunchableApps" -> {
                        result.success(AppLaunchHelper.getLaunchableApps(this))
                    }
                    "getAppIcon" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageName = (args?.get("packageName") as? String)?.trim().orEmpty()
                        if (packageName.isBlank()) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        result.success(AppLaunchHelper.getAppIconBytes(this, packageName))
                    }
                    "launchAppByPackage" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageName = (args?.get("packageName") as? String)?.trim().orEmpty()
                        if (packageName.isBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        result.success(AppLaunchHelper.launchPackage(this, packageName))
                    }
                    "moveTaskToBack" -> {
                        result.success(moveTaskToBack(true))
                    }
                    "requestPlayIntegrityToken" -> {
                        val args = call.arguments as? Map<*, *>
                        val nonce = (args?.get("nonce") as? String)?.trim().orEmpty()
                        val projectNumber = when (val raw = args?.get("cloudProjectNumber")) {
                            is Number -> raw.toLong()
                            is String -> raw.toLongOrNull() ?: 0L
                            else -> 0L
                        }

                        if (nonce.isBlank() || projectNumber <= 0L) {
                            result.error(
                                "PLAY_INTEGRITY_INVALID_ARGS",
                                "Nonce and cloud project number are required.",
                                null,
                            )
                            return@setMethodCallHandler
                        }

                        val integrityManager = IntegrityManagerFactory.create(applicationContext)
                        val request = IntegrityTokenRequest.builder()
                            .setNonce(nonce)
                            .setCloudProjectNumber(projectNumber)
                            .build()

                        integrityManager.requestIntegrityToken(request)
                            .addOnSuccessListener { response ->
                                result.success(response.token())
                            }
                            .addOnFailureListener { error ->
                                result.error(
                                    "PLAY_INTEGRITY_REQUEST_FAILED",
                                    error.message ?: "Play Integrity request failed.",
                                    null,
                                )
                            }
                    }
                    "getMonitoringDiagnostics" -> {
                        result.success(MonitoringDiagnostics.snapshot(this))
                    }
                    "getMonitoringHealth" -> {
                        result.success(ForegroundAppMonitorService.currentHealthSnapshot())
                    }
                    "getStabilityChecks" -> {
                        result.success(buildStabilityChecks())
                    }
                    "syncLockedApps" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageNames = (args?.get("packageNames") as? List<*>)
                            ?.filterIsInstance<String>()
                            ?: emptyList()
                        val configsRaw = args?.get("configs") as? Map<*, *>
                        val rules = mutableMapOf<String, LockedAppsStore.LockRule>()
                        configsRaw?.forEach { (pkgAny, configAny) ->
                            val pkg = pkgAny as? String ?: return@forEach
                            val config = configAny as? Map<*, *> ?: return@forEach
                            val requiredCorrectAnswers =
                                ((config["requiredCorrectAnswers"] as? Number)?.toInt() ?: 1)
                                    .coerceIn(1, 10)
                            val relockIntervalMinutes =
                                ((config["relockIntervalMinutes"] as? Number)?.toInt() ?: 2)
                                    .coerceIn(1, 60)
                            val quizType =
                                ((config["quizType"] as? String)?.trim()?.lowercase())
                                    .takeUnless { it.isNullOrBlank() }
                                    ?: "true_false"
                            val quizTypes =
                                ((config["quizTypes"] as? List<*>)
                                    ?.filterIsInstance<String>()
                                    ?.map { it.trim().lowercase() }
                                    ?.filter { it.isNotBlank() }
                                    ?.distinct())
                                    .takeUnless { it.isNullOrEmpty() }
                                    ?: listOf(quizType)
                            val sourceFiles =
                                ((config["sourceFiles"] as? List<*>)
                                    ?.filterIsInstance<String>()
                                    ?.map { it.trim() }
                                    ?.filter { it.isNotBlank() }
                                    ?.distinct())
                                    ?: emptyList()
                            rules[pkg] = LockedAppsStore.LockRule(
                                requiredCorrectAnswers = requiredCorrectAnswers,
                                relockIntervalMinutes = relockIntervalMinutes,
                                quizType = quizType,
                                quizTypes = quizTypes,
                                sourceFiles = sourceFiles,
                            )
                        }

                        LockedAppsStore.replace(packageNames, rules)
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
                    "updateNote" -> {
                        val args = call.arguments as? Map<*, *>
                        val note = (args?.get("note") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        val updated = runBlocking(Dispatchers.IO) {
                            repository.updateNote(note)
                        }
                        result.success(updated)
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
                    "getQuestionsBySourceFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val sourceFile = (args?.get("sourceFile") as? String)?.trim().orEmpty()
                        if (sourceFile.isBlank()) {
                            result.success(emptyList<Map<String, Any?>>())
                            return@setMethodCallHandler
                        }
                        val rows = runBlocking(Dispatchers.IO) {
                            repository.getQuestionsBySourceFile(sourceFile)
                        }
                        result.success(rows)
                    }
                    "updateQuestion" -> {
                        val args = call.arguments as? Map<*, *>
                        val question = (args?.get("question") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        val updated = runBlocking(Dispatchers.IO) {
                            repository.updateQuestion(question)
                        }
                        result.success(updated)
                    }
                    "deleteQuestionsBySourceFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val sourceFile = (args?.get("sourceFile") as? String)?.trim().orEmpty()
                        runBlocking(Dispatchers.IO) {
                            repository.deleteQuestionsBySourceFile(sourceFile)
                        }
                        result.success(true)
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
                    "updateStudyFileQuizSet" -> {
                        val args = call.arguments as? Map<*, *>
                        val studyFile = (args?.get("studyFile") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        val updated = runBlocking(Dispatchers.IO) {
                            repository.updateStudyFileQuizSet(studyFile)
                        }
                        result.success(updated)
                    }
                    "deleteSourceFileQuizSet" -> {
                        val args = call.arguments as? Map<*, *>
                        val fileName = (args?.get("fileName") as? String)?.trim().orEmpty()
                        if (fileName.isBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        runBlocking(Dispatchers.IO) {
                            repository.deleteSourceFileQuizSet(fileName)
                        }
                        result.success(true)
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
                    "recordQuizSessionDuration" -> {
                        val args = call.arguments as? Map<*, *>
                        val startedAt = args?.get("startedAt") as? String
                        val endedAt = args?.get("endedAt") as? String
                        runBlocking(Dispatchers.IO) {
                            repository.recordQuizSessionDuration(startedAt, endedAt)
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
                        val fileNameHint = args?.get("fileNameHint") as? String
                        val text = try {
                            runBlocking(Dispatchers.IO) {
                                DocumentTextExtractor.extract(path, fileNameHint)
                            }
                        } catch (t: Throwable) {
                            result.error(
                                "EXTRACT_TEXT_FAILED",
                                t.message ?: "Failed to extract text from file.",
                                null
                            )
                            return@setMethodCallHandler
                        }
                        result.success(text)
                    }
                    "extractImagesFromFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val path = args?.get("path") as? String ?: ""
                        val fileNameHint = args?.get("fileNameHint") as? String
                        val sourceFileName = args?.get("sourceFileName") as? String
                        val images = try {
                            runBlocking(Dispatchers.IO) {
                                DocumentTextExtractor.extractImages(
                                    path = path,
                                    outputRootPath = filesDir.absolutePath,
                                    sourceFileName = sourceFileName,
                                    fileNameHint = fileNameHint,
                                )
                            }
                        } catch (t: Throwable) {
                            result.error(
                                "EXTRACT_IMAGES_FAILED",
                                t.message ?: "Failed to extract images from file.",
                                null
                            )
                            return@setMethodCallHandler
                        }
                        result.success(images)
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
