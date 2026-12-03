package com.lockin.study

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.Intent
import android.net.Uri
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.lockin.study.data.LockInRepository
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.IntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.lockin.study.service.ForegroundAppMonitorService
import com.lockin.study.service.LockLaunchCoordinator
import com.lockin.study.service.LockIntentSecurity
import com.lockin.study.service.LockedAppsStore
import com.lockin.study.service.MonitoringDiagnostics
import com.lockin.study.service.PermissionUtils
import com.lockin.study.service.ProtectionSettings
import com.lockin.study.util.AppLaunchHelper
import com.lockin.study.util.DocumentTextExtractor
import com.lockin.study.util.nlp.NlpQuestionGenerator
import androidx.core.content.FileProvider
import androidx.core.content.ContextCompat
import androidx.core.text.HtmlCompat
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    private data class InstallSourceSnapshot(
        val installerPackage: String?,
        val installingPackage: String?,
        val initiatingPackage: String?,
        val originatingPackage: String?,
        val updateOwnerPackage: String?,
        val packageSource: Int?,
        val packages: List<String>,
        val trustedInstallerPackage: String?,
    ) {
        val trusted: Boolean
            get() = trustedInstallerPackage != null
    }

    private val channelName = "lockin/native"
    private val securityLogTag = "LockInSecurity"
    private var pendingLockPayload: Map<String, Any?>? = null
    private var acceptedLockRequestToken: String? = null
    private val repository by lazy { LockInRepository(this) }
    private val trustedInstallerPackages = setOf("com.android.vending", "com.google.android.feedback")
    private val knownHookPackages = listOf(
        "de.robv.android.xposed.installer",
        "org.lsposed.manager",
        "com.saurik.substrate",
        "com.topjohnwu.magisk",
        "io.github.vvb2060.magisk",
        "rikka.sui",
    )
    private val rootIndicatorPaths = listOf(
        "/system/bin/su",
        "/system/xbin/su",
        "/sbin/su",
        "/system/app/Superuser.apk",
        "/system/bin/.ext/.su",
        "/system/usr/we-need-root/su",
        "/system/xbin/mu",
        "/system/bin/magisk",
        "/sbin/magisk",
    )
    private val nativeScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val heavyRequestLock = Any()
    private val heavyRequestWaiters = mutableMapOf<String, MutableList<MethodChannel.Result>>()
    private val heavyRequestLastStartMs = mutableMapOf<String, Long>()

    private val maxMethodPathLength = 4096
    private val maxNoteTextChars = 160_000
    private val maxTargetQuestionCount = 40
    private val minTargetQuestionCount = 1
    private val heavyRequestMinIntervalMs = 500L
    private val maxConcurrentHeavyRequests = 2
    private val heavyRequestSemaphore = Semaphore(maxConcurrentHeavyRequests)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        consumeLockPayload(intent)?.let { pendingLockPayload = it }
    }

    override fun onResume() {
        super.onResume()
        LockLaunchCoordinator.setActivityResumed(true)
        if (pendingLockPayload == null) {
            pendingLockPayload = consumeLockPayload(intent)
        }
    }

    override fun onPause() {
        LockLaunchCoordinator.setActivityResumed(false)
        super.onPause()
    }

    override fun onDestroy() {
        LockLaunchCoordinator.onActivityDestroyed(acceptedLockRequestToken)
        super.onDestroy()
        nativeScope.cancel()
        synchronized(heavyRequestLock) {
            val pendingResults = heavyRequestWaiters.values.flatten()
            heavyRequestWaiters.clear()
            pendingResults.forEach { waiter ->
                waiter.error(
                    "ACTIVITY_DESTROYED",
                    "Native request was cancelled because the activity was destroyed.",
                    null,
                )
            }
        }
    }

    private fun consumeLockPayload(intent: Intent?): Map<String, Any?>? {
        val payload = extractLockPayload(intent)
        intent?.removeExtra(LockIntentSecurity.EXTRA_SHOW_LOCK_OVERLAY)
        intent?.removeExtra(LockIntentSecurity.EXTRA_LOCKED_PACKAGE)
        intent?.removeExtra(LockIntentSecurity.EXTRA_REQUIRED_CORRECT_ANSWERS)
        intent?.removeExtra(LockIntentSecurity.EXTRA_RELOCK_INTERVAL_MINUTES)
        intent?.removeExtra(LockIntentSecurity.EXTRA_QUIZ_TYPE)
        intent?.removeExtra(LockIntentSecurity.EXTRA_QUIZ_TYPES)
        intent?.removeExtra(LockIntentSecurity.EXTRA_SOURCE_FILES)
        intent?.removeExtra(LockIntentSecurity.EXTRA_LOCK_NONCE)
        setIntent(intent)
        return payload
    }

    private fun extractLockPayload(intent: Intent?): Map<String, Any?>? {
        if (!ProtectionSettings.canPresentQuiz(this)) return null
        val request = LockIntentSecurity.extractLockRequest(intent)
            ?: return null
        val requestToken = request.nonce.trim()
        val validation = LockIntentSecurity.consumeAndValidateLockRequest(this, request)
        val payload = validation.payload ?: run {
            logRejectedLockIntent(validation.failure)
            return null
        }
        val accepted = LockLaunchCoordinator.onActivityIntentAccepted(
            context = this,
            packageName = payload.packageName,
            requestToken = requestToken,
        )
        if (!accepted) {
            Log.w(
                securityLogTag,
                "Rejected superseded lock intent: package_hash=${payload.packageName.hashCode()} request_token_hash=${requestToken.hashCode()}",
            )
            return null
        }

        acceptedLockRequestToken = requestToken
        return mapOf(
            "showLockOverlay" to true,
            "lockedPackage" to payload.packageName,
            "requiredCorrectAnswers" to payload.requiredCorrectAnswers,
            "relockIntervalMinutes" to payload.relockIntervalMinutes,
            "quizTypes" to payload.quizTypes,
            "sourceFiles" to payload.sourceFiles,
            "lockRequestToken" to requestToken,
        )
    }

    private fun maybeClearPendingLockPayload(
        requestToken: String?,
        packageName: String?,
    ) {
        val activePayload = pendingLockPayload ?: return
        val pendingToken = (activePayload["lockRequestToken"] as? String)?.trim().orEmpty()
        val pendingPackage = (activePayload["lockedPackage"] as? String)?.trim().orEmpty()
        val normalizedToken = requestToken?.trim()?.takeIf { it.isNotEmpty() }
        val normalizedPackage = packageName?.trim()?.takeIf { it.isNotEmpty() }
        val matchesToken = normalizedToken != null && normalizedToken == pendingToken
        val matchesPackage =
            normalizedToken == null &&
                normalizedPackage != null &&
                normalizedPackage == pendingPackage
        if (matchesToken || matchesPackage) {
            pendingLockPayload = null
        }
    }

    private fun reportLockOverlayLaunchEvent(
        args: Map<*, *>?,
        result: MethodChannel.Result,
    ) {
        val event = (args?.get("event") as? String)?.trim().orEmpty()
        if (event.isBlank()) {
            result.success(false)
            return
        }

        val packageName = (args?.get("packageName") as? String)?.trim()
            ?.takeIf { it.isNotEmpty() }
        val requestToken = (args?.get("requestToken") as? String)?.trim()
            ?.takeIf { it.isNotEmpty() }
        val detail = (args?.get("detail") as? String)?.trim()
            ?.takeIf { it.isNotEmpty() }

        LockLaunchCoordinator.reportFlutterLaunchEvent(
            event = event,
            packageName = packageName,
            requestToken = requestToken,
            detail = detail,
        )

        if (event.equals("route_displayed", ignoreCase = true) ||
            event.equals("route_dismissed", ignoreCase = true) ||
            event.equals("route_launch_failed", ignoreCase = true)
        ) {
            maybeClearPendingLockPayload(
                requestToken = requestToken,
                packageName = packageName,
            )
        }

        result.success(true)
    }

    private fun logRejectedLockIntent(failure: LockIntentSecurity.ValidationFailure?) {
        val reason = failure?.name ?: "UNKNOWN"
        Log.w(securityLogTag, "Rejected lock intent payload: $reason")
    }

    private fun toStringKeyMap(map: Map<*, *>): Map<String, Any?> {
        return map.entries.associate { (key, value) -> key.toString() to value }
    }

    private fun buildStabilityChecks(): Map<String, Any?> {
        val hasAll = PermissionUtils.hasAllRequiredPermissions(this)
        val powerManager = getSystemService(POWER_SERVICE) as PowerManager
        val batteryOptimizationIgnored = powerManager.isIgnoringBatteryOptimizations(packageName)
        return mapOf(
            "permissions_healthy" to hasAll,
            "battery_optimization_ignored" to batteryOptimizationIgnored,
            "device_manufacturer" to Build.MANUFACTURER,
            "device_model" to Build.MODEL,
            "boot_receiver_enabled" to false,
            "monitor_start_allowed" to hasAll,
            "force_stop_requires_manual_restart" to true
        )
    }

    private fun buildMonetizationRuntimeConfig(): Map<String, Any?> {
        return mapOf(
            "admobAndroidAppId" to BuildConfig.ADMOB_ANDROID_APP_ID,
            "bannerAdUnitId" to BuildConfig.ADMOB_ANDROID_BANNER_AD_UNIT_ID,
            "rewardedAdUnitId" to BuildConfig.ADMOB_ANDROID_REWARDED_AD_UNIT_ID,
            "appOpenAdUnitId" to BuildConfig.ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID,
            "nativeAdUnitId" to BuildConfig.ADMOB_ANDROID_NATIVE_AD_UNIT_ID,
            "removeAdsProductId" to BuildConfig.REMOVE_ADS_PRODUCT_ID,
            "billingBackendBaseUrl" to BuildConfig.BILLING_BACKEND_BASE_URL,
            "billingBackendSigningPublicKeyB64" to BuildConfig.BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64,
            "billingBackendTlsPins" to BuildConfig.BILLING_BACKEND_TLS_PINS,
            "playIntegrityCloudProjectNumber" to BuildConfig.PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER,
            "expectedReleaseSigningCertSha256" to BuildConfig.EXPECTED_RELEASE_SIGNING_CERT_SHA256,
            "appVersionCode" to resolveAppVersionCode(),
        )
    }

    private fun resolveAppVersionCode(): Long {
        return try {
            val packageInfo =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    packageManager.getPackageInfo(
                        packageName,
                        PackageManager.PackageInfoFlags.of(0),
                    )
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.getPackageInfo(packageName, 0)
                }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageInfo.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                packageInfo.versionCode.toLong()
            }
        } catch (_: Exception) {
            0L
        }
    }

    private fun buildBillingSecurityPosture(): Map<String, Any?> {
        val debuggable =
            (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val installSource = resolveInstallSource()
        val installerPackage = installSource.installerPackage
        val trustedInstaller = installSource.trusted
        val signingDigests = resolveSigningCertificateDigests()
        val expectedSigningDigest = BuildConfig.EXPECTED_RELEASE_SIGNING_CERT_SHA256
            .trim()
            .lowercase()
        val signingTrusted = expectedSigningDigest.isBlank() ||
            signingDigests.any { it.equals(expectedSigningDigest, ignoreCase = true) }
        val adbEnabled = readGlobalSetting(Settings.Global.ADB_ENABLED)
        val developerOptionsEnabled =
            readGlobalSetting(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED)
        val emulatorLikely = isProbablyEmulator()
        val rootLikely = hasRootIndicators()
        val hookFrameworkLikely = hasKnownHookPackagesInstalled()
        val testKeysLikely = (Build.TAGS ?: "").contains("test-keys", ignoreCase = true)
        val deviceBindingHash = resolveDeviceBindingHash()

        return mapOf(
            "packageName" to packageName,
            "installerPackage" to installerPackage,
            "storeInstallerTrusted" to trustedInstaller,
            "installSourcePackages" to installSource.packages,
            "installSourceTrustedPackage" to installSource.trustedInstallerPackage,
            "installingPackage" to installSource.installingPackage,
            "initiatingPackage" to installSource.initiatingPackage,
            "originatingPackage" to installSource.originatingPackage,
            "updateOwnerPackage" to installSource.updateOwnerPackage,
            "packageSource" to installSource.packageSource,
            "packageSourceIsStore" to
                (installSource.packageSource == PackageInstaller.PACKAGE_SOURCE_STORE),
            "packageSourceName" to packageSourceName(installSource.packageSource),
            "signingCertSha256" to signingDigests,
            "signingCertTrusted" to signingTrusted,
            "appDebuggable" to debuggable,
            "adbEnabled" to adbEnabled,
            "developerOptionsEnabled" to developerOptionsEnabled,
            "emulatorLikely" to emulatorLikely,
            "rootLikely" to rootLikely,
            "hookFrameworkLikely" to hookFrameworkLikely,
            "testKeysLikely" to testKeysLikely,
            "sdkInt" to Build.VERSION.SDK_INT,
            "deviceManufacturer" to Build.MANUFACTURER,
            "deviceModel" to Build.MODEL,
            "deviceBindingHash" to deviceBindingHash,
        )
    }

    private fun resolveDeviceBindingHash(): String {
        return try {
            val androidId = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                ?.trim()
                ?.lowercase()
                .orEmpty()
            if (androidId.isBlank() || androidId == "9774d56d682e549c") {
                return ""
            }
            val material = "${packageName.lowercase()}|$androidId"
            sha256Hex(material.toByteArray(Charsets.UTF_8))
        } catch (_: Exception) {
            ""
        }
    }

    private fun packageSourceName(packageSource: Int?): String? {
        return when (packageSource) {
            null -> null
            PackageInstaller.PACKAGE_SOURCE_UNSPECIFIED -> "unspecified"
            PackageInstaller.PACKAGE_SOURCE_STORE -> "store"
            PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE -> "local_file"
            PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE -> "downloaded_file"
            PackageInstaller.PACKAGE_SOURCE_OTHER -> "other"
            else -> "unknown"
        }
    }

    private fun resolveLegacyInstallerPackage(): String? {
        return try {
            @Suppress("DEPRECATION")
            packageManager.getInstallerPackageName(packageName)
                ?.trim()
                ?.takeIf { it.isNotBlank() }
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveInstallSource(): InstallSourceSnapshot {
        val legacyInstallerPackage = resolveLegacyInstallerPackage()
        val trustedLegacyInstallerPackage = legacyInstallerPackage?.takeIf {
            trustedInstallerPackages.contains(it)
        }
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val installSourceInfo = packageManager.getInstallSourceInfo(packageName)
                val installingPackage = installSourceInfo.installingPackageName
                    ?.trim()
                    ?.takeIf { it.isNotBlank() }
                val initiatingPackage = installSourceInfo.initiatingPackageName
                    ?.trim()
                    ?.takeIf { it.isNotBlank() }
                val originatingPackage = installSourceInfo.originatingPackageName
                    ?.trim()
                    ?.takeIf { it.isNotBlank() }
                val updateOwnerPackage =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        installSourceInfo.updateOwnerPackageName
                            ?.trim()
                            ?.takeIf { it.isNotBlank() }
                    } else {
                        null
                    }
                val packageSource =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        installSourceInfo.packageSource
                    } else {
                        null
                    }
                val packages = listOfNotNull(
                    installingPackage,
                    initiatingPackage,
                    originatingPackage,
                    updateOwnerPackage,
                    legacyInstallerPackage,
                ).distinct()
                val trustedInstallerPackage = packages.firstOrNull {
                    trustedInstallerPackages.contains(it)
                }
                InstallSourceSnapshot(
                    installerPackage = trustedInstallerPackage ?: legacyInstallerPackage ?: packages.firstOrNull(),
                    installingPackage = installingPackage,
                    initiatingPackage = initiatingPackage,
                    originatingPackage = originatingPackage,
                    updateOwnerPackage = updateOwnerPackage,
                    packageSource = packageSource,
                    packages = packages,
                    trustedInstallerPackage = trustedInstallerPackage,
                )
            } else {
                InstallSourceSnapshot(
                    installerPackage = trustedLegacyInstallerPackage ?: legacyInstallerPackage,
                    installingPackage = legacyInstallerPackage,
                    initiatingPackage = null,
                    originatingPackage = null,
                    updateOwnerPackage = null,
                    packageSource = null,
                    packages = listOfNotNull(legacyInstallerPackage),
                    trustedInstallerPackage = trustedLegacyInstallerPackage,
                )
            }
        } catch (_: Exception) {
            InstallSourceSnapshot(
                installerPackage = trustedLegacyInstallerPackage ?: legacyInstallerPackage,
                installingPackage = legacyInstallerPackage,
                initiatingPackage = null,
                originatingPackage = null,
                updateOwnerPackage = null,
                packageSource = null,
                packages = listOfNotNull(legacyInstallerPackage),
                trustedInstallerPackage = trustedLegacyInstallerPackage,
            )
        }
    }

    private fun resolveSigningCertificateDigests(): List<String> {
        return try {
            val packageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.getPackageInfo(
                    packageName,
                    PackageManager.GET_SIGNING_CERTIFICATES,
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
            }

            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val signingInfo = packageInfo.signingInfo ?: return emptyList()
                val current = signingInfo.apkContentsSigners?.toList().orEmpty()
                if (current.isNotEmpty()) current else signingInfo.signingCertificateHistory?.toList().orEmpty()
            } else {
                @Suppress("DEPRECATION")
                packageInfo.signatures?.toList().orEmpty()
            }

            signatures
                .mapNotNull { signature ->
                    val bytes = when (signature) {
                        is android.content.pm.Signature -> signature.toByteArray()
                        else -> null
                    } ?: return@mapNotNull null
                    sha256Hex(bytes)
                }
                .distinct()
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return digest.joinToString(separator = "") { "%02x".format(it) }
    }

    private fun readGlobalSetting(name: String): Boolean {
        return try {
            Settings.Global.getInt(contentResolver, name, 0) == 1
        } catch (_: Exception) {
            false
        }
    }

    private fun isProbablyEmulator(): Boolean {
        val fingerprint = Build.FINGERPRINT ?: ""
        val model = Build.MODEL ?: ""
        val manufacturer = Build.MANUFACTURER ?: ""
        val brand = Build.BRAND ?: ""
        val device = Build.DEVICE ?: ""
        val product = Build.PRODUCT ?: ""
        return fingerprint.startsWith("generic") ||
            fingerprint.contains("emulator", ignoreCase = true) ||
            fingerprint.contains("sdk_gphone", ignoreCase = true) ||
            model.contains("Emulator", ignoreCase = true) ||
            model.contains("Android SDK built for", ignoreCase = true) ||
            manufacturer.contains("Genymotion", ignoreCase = true) ||
            brand.startsWith("generic") && device.startsWith("generic") ||
            product.contains("sdk", ignoreCase = true) ||
            product.contains("simulator", ignoreCase = true)
    }

    private fun hasRootIndicators(): Boolean {
        val hasSuPath = rootIndicatorPaths.any { path -> File(path).exists() }
        if (hasSuPath) {
            return true
        }

        return try {
            Runtime.getRuntime().exec(arrayOf("/system/xbin/which", "su")).inputStream
                .bufferedReader()
                .use { reader -> reader.readLine()?.isNotBlank() == true }
        } catch (_: Exception) {
            false
        }
    }

    private fun hasKnownHookPackagesInstalled(): Boolean {
        return resolveInstalledKnownPackages(knownHookPackages).isNotEmpty()
    }

    private fun resolveInstalledKnownPackages(packages: List<String>): List<String> {
        val installed = mutableListOf<String>()
        packages.forEach { candidate ->
            val packageName = candidate.trim()
            if (packageName.isBlank()) {
                return@forEach
            }
            val exists = try {
                packageManager.getPackageInfo(packageName, 0)
                true
            } catch (_: Exception) {
                false
            }
            if (exists) {
                installed.add(packageName)
            }
        }
        return installed
    }

    private fun normalizeDifficulty(raw: String?): String {
        return when (raw?.trim()?.lowercase()) {
            "easy", "medium", "hard" -> raw.trim().lowercase()
            else -> "medium"
        }
    }

    private fun readSafePath(raw: Any?): String {
        val path = (raw as? String)?.trim().orEmpty()
        if (path.isBlank() || path.length > maxMethodPathLength) {
            return ""
        }
        return path
    }

    private fun clampTargetCount(raw: Any?): Int {
        val requested = (raw as? Number)?.toInt() ?: 12
        return requested.coerceIn(minTargetQuestionCount, maxTargetQuestionCount)
    }

    private fun <T> runAsyncMethod(
        result: MethodChannel.Result,
        dispatcher: CoroutineDispatcher = Dispatchers.IO,
        errorCode: String = "NATIVE_OPERATION_FAILED",
        defaultMessage: String = "Native operation failed.",
        block: suspend () -> T,
    ) {
        nativeScope.launch {
            try {
                val value = withContext(dispatcher) { block() }
                result.success(value)
            } catch (t: Throwable) {
                result.error(errorCode, t.message ?: defaultMessage, null)
            }
        }
    }

    private fun <T> runDedupedHeavyMethod(
        dedupeKey: String,
        throttleBucket: String,
        result: MethodChannel.Result,
        dispatcher: CoroutineDispatcher = Dispatchers.Default,
        errorCode: String,
        defaultMessage: String,
        block: suspend () -> T,
    ) {
        val shouldStart = synchronized(heavyRequestLock) {
            val existing = heavyRequestWaiters[dedupeKey]
            if (existing != null) {
                existing.add(result)
                false
            } else {
                val now = System.currentTimeMillis()
                val lastStartedAt = heavyRequestLastStartMs[throttleBucket] ?: 0L
                if (now - lastStartedAt < heavyRequestMinIntervalMs) {
                    result.error(
                        "REQUEST_THROTTLED",
                        "Too many native requests are being issued. Please wait and retry.",
                        null,
                    )
                    false
                } else {
                    heavyRequestLastStartMs[throttleBucket] = now
                    heavyRequestWaiters[dedupeKey] = mutableListOf(result)
                    true
                }
            }
        }

        if (!shouldStart) {
            return
        }

        nativeScope.launch {
            try {
                val payload = withContext(dispatcher) {
                    heavyRequestSemaphore.withPermit {
                        block()
                    }
                }
                completeHeavyRequestSuccess(dedupeKey, payload)
            } catch (t: Throwable) {
                completeHeavyRequestError(
                    dedupeKey = dedupeKey,
                    errorCode = errorCode,
                    message = t.message ?: defaultMessage,
                )
            }
        }
    }

    private fun completeHeavyRequestSuccess(dedupeKey: String, payload: Any?) {
        val waiters = synchronized(heavyRequestLock) {
            heavyRequestWaiters.remove(dedupeKey)?.toList().orEmpty()
        }
        waiters.forEach { waiter -> waiter.success(payload) }
    }

    private fun completeHeavyRequestError(
        dedupeKey: String,
        errorCode: String,
        message: String,
    ) {
        val waiters = synchronized(heavyRequestLock) {
            heavyRequestWaiters.remove(dedupeKey)?.toList().orEmpty()
        }
        waiters.forEach { waiter -> waiter.error(errorCode, message, null) }
    }

    private fun launchIssueReportEmail(
        args: Map<*, *>?,
        result: MethodChannel.Result,
    ) {
        val recipients = (args?.get("recipients") as? List<*>)
            ?.filterIsInstance<String>()
            ?.map { it.trim() }
            ?.filter { it.isNotBlank() }
            .orEmpty()
        val subject = (args?.get("subject") as? String)?.trim().orEmpty()
        val body = (args?.get("body") as? String)?.trim().orEmpty()
        val attachmentPaths = (args?.get("attachmentPaths") as? List<*>)
            ?.filterIsInstance<String>()
            ?.map { it.trim() }
            ?.filter { it.isNotBlank() }
            .orEmpty()
        val isHtml = (args?.get("isHtml") as? Boolean) == true

        if (recipients.isEmpty()) {
            result.error(
                "invalid_args",
                "At least one email recipient is required.",
                null,
            )
            return
        }

        val text: CharSequence? =
            if (body.isBlank()) {
                null
            } else if (isHtml) {
                HtmlCompat.fromHtml(body, HtmlCompat.FROM_HTML_MODE_LEGACY)
            } else {
                body
            }
        val htmlBody = body.takeIf { isHtml && it.isNotBlank() }
        val attachmentUris = try {
            attachmentPaths.map { path ->
                FileProvider.getUriForFile(
                    this,
                    "$packageName.file_provider",
                    File(path),
                )
            }
        } catch (error: Exception) {
            result.error(
                "activity_launch_failed",
                error.message ?: "Could not prepare the email attachment.",
                null,
            )
            return
        }

        val intent = Intent()
        if (attachmentUris.isEmpty()) {
            intent.action = Intent.ACTION_SENDTO
            intent.data = Uri.parse("mailto:")
        } else {
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (attachmentUris.size == 1) {
                intent.action = Intent.ACTION_SEND
                intent.data = Uri.parse("mailto:")
                intent.putExtra(Intent.EXTRA_STREAM, attachmentUris.first())
                intent.selector = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:"))

                val clipItems = attachmentUris.map { ClipData.Item(it) }
                val clipDescription =
                    ClipDescription("", arrayOf("application/octet-stream"))
                val clipData = ClipData(clipDescription, clipItems.first())
                clipItems.drop(1).forEach { item -> clipData.addItem(item) }
                intent.clipData = clipData
            } else {
                intent.action = Intent.ACTION_SEND_MULTIPLE
                intent.type = "text/plain"
                intent.putParcelableArrayListExtra(
                    Intent.EXTRA_STREAM,
                    ArrayList(attachmentUris),
                )
            }
        }

        if (text != null) {
            intent.putExtra(Intent.EXTRA_TEXT, text)
        }
        if (htmlBody != null) {
            intent.putExtra(Intent.EXTRA_HTML_TEXT, htmlBody)
        }
        if (subject.isNotBlank()) {
            intent.putExtra(Intent.EXTRA_SUBJECT, subject)
        }
        intent.putExtra(Intent.EXTRA_EMAIL, recipients.toTypedArray())

        if (packageManager.resolveActivity(intent, 0) == null) {
            result.error("not_available", "No email clients found!", null)
            return
        }

        try {
            startActivity(intent)
            result.success(true)
        } catch (error: ActivityNotFoundException) {
            result.error(
                "activity_not_found",
                error.message ?: "No email clients found!",
                null,
            )
        } catch (error: Exception) {
            result.error(
                "activity_launch_failed",
                error.message ?: "Could not launch the email client.",
                null,
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PDFBoxResourceLoader.init(applicationContext)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermissions" -> {
                        result.success(PermissionUtils.permissionStatus(this))
                    }
                    "openHttpsUrl" -> {
                        val uri = Uri.parse(call.arguments as? String ?: "")
                        if (uri.scheme != "https" || uri.host.isNullOrBlank() || uri.userInfo != null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        }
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
                        try {
                            try {
                                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            } catch (_: ActivityNotFoundException) {
                                startActivity(Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:$packageName"),
                                ))
                            }
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.error("SETTINGS_UNAVAILABLE", "Open LockIn in Android app settings", null)
                        }
                    }
                    "launchIssueReportEmail" -> {
                        val args = call.arguments as? Map<*, *>
                        launchIssueReportEmail(args, result)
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
                        val wasEnabled = ProtectionSettings.isEnabled(this)
                        if (!ProtectionSettings.setEnabled(this, true)) {
                            result.error("PROTECTION_SAVE_FAILED", "Could not save protection settings", null)
                            return@setMethodCallHandler
                        }
                        ForegroundAppMonitorService.clearStartFailure()
                        try {
                            ContextCompat.startForegroundService(
                                this,
                                Intent(this, ForegroundAppMonitorService::class.java)
                            )
                            result.success(true)
                        } catch (error: RuntimeException) {
                            ProtectionSettings.setEnabled(this, wasEnabled)
                            ForegroundAppMonitorService.recordStartFailure(
                                if (error is SecurityException) "foreground_service_permission_denied"
                                else "foreground_service_start_rejected"
                            )
                            result.error("MONITOR_START_FAILED", "Android rejected the protection service start", null)
                        }
                    }
                    "stopMonitoring" -> {
                        if (!ProtectionSettings.setEnabled(this, false)) {
                            result.error("PROTECTION_SAVE_FAILED", "Could not save protection settings", null)
                            return@setMethodCallHandler
                        }
                        pendingLockPayload = null
                        ForegroundAppMonitorService.clearStartFailure()
                        LockLaunchCoordinator.cancelActiveRequest()
                        stopService(Intent(this, ForegroundAppMonitorService::class.java))
                        channel.invokeMethod("protectionStopped", null)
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
                        val requestHash =
                            (args?.get("requestHash") as? String)?.trim().orEmpty()
                        val projectNumber = when (val raw = args?.get("cloudProjectNumber")) {
                            is Number -> raw.toLong()
                            is String -> raw.toLongOrNull() ?: 0L
                            else -> 0L
                        }

                        if ((nonce.isBlank() && requestHash.isBlank()) || projectNumber <= 0L) {
                            result.error(
                                "PLAY_INTEGRITY_INVALID_ARGS",
                                "Either requestHash or nonce and a cloud project number are required.",
                                null,
                            )
                            return@setMethodCallHandler
                        }

                        if (requestHash.isNotBlank()) {
                            val integrityManager =
                                IntegrityManagerFactory.createStandard(applicationContext)
                            val prepareRequest =
                                StandardIntegrityManager.PrepareIntegrityTokenRequest.builder()
                                    .setCloudProjectNumber(projectNumber)
                                    .build()

                            integrityManager.prepareIntegrityToken(prepareRequest)
                                .addOnSuccessListener { provider ->
                                    val standardRequest =
                                        StandardIntegrityManager.StandardIntegrityTokenRequest
                                            .builder()
                                            .setRequestHash(requestHash)
                                            .build()

                                    provider.request(standardRequest)
                                        .addOnSuccessListener { response ->
                                            result.success(response.token())
                                        }
                                        .addOnFailureListener { error ->
                                            result.error(
                                                "PLAY_INTEGRITY_REQUEST_FAILED",
                                                error.message
                                                    ?: "Play Integrity request failed.",
                                                null,
                                            )
                                        }
                                }
                                .addOnFailureListener { error ->
                                    result.error(
                                        "PLAY_INTEGRITY_PREPARE_FAILED",
                                        error.message ?: "Play Integrity preparation failed.",
                                        null,
                                    )
                                }
                            return@setMethodCallHandler
                        }

                        val integrityManager = IntegrityManagerFactory.create(applicationContext)
                        val request =
                            IntegrityTokenRequest.builder()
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
                    "getMonetizationRuntimeConfig" -> {
                        result.success(buildMonetizationRuntimeConfig())
                    }
                    "getBillingSecurityPosture" -> {
                        result.success(buildBillingSecurityPosture())
                    }
                    "getMonitoringDiagnostics" -> {
                        result.success(MonitoringDiagnostics.snapshot(this))
                    }
                    "getMonitoringHealth" -> {
                        result.success(
                            ForegroundAppMonitorService.currentHealthSnapshot() +
                                ("protection_enabled" to ProtectionSettings.isEnabled(this))
                        )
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

                        LockedAppsStore.saveRules(this, rules)
                        LockedAppsStore.replace(packageNames, rules)
                        result.success(true)
                    }
                    "consumePendingLockRequest" -> {
                        val token = pendingLockPayload?.get("lockRequestToken") as? String
                        if (!ProtectionSettings.canEnforce(this) ||
                            !LockLaunchCoordinator.isCurrentRequest(token)
                        ) {
                            pendingLockPayload = null
                        }
                        result.success(pendingLockPayload)
                    }
                    "reportLockOverlayLaunchEvent" -> {
                        val args = call.arguments as? Map<*, *>
                        reportLockOverlayLaunchEvent(args, result)
                    }
                    "insertNote" -> {
                        val args = call.arguments as? Map<*, *>
                        val note = args?.get("note") as? Map<*, *> ?: emptyMap<String, Any?>()
                        runAsyncMethod(result) {
                            repository.insertNote(toStringKeyMap(note))
                        }
                    }
                    "getNotes" -> {
                        runAsyncMethod(result) { repository.getNotes() }
                    }
                    "deleteNote" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? Number)?.toInt() ?: 0
                        runAsyncMethod(result) {
                            repository.deleteNote(id)
                            true
                        }
                    }
                    "updateNote" -> {
                        val args = call.arguments as? Map<*, *>
                        val note = (args?.get("note") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        runAsyncMethod(result) {
                            repository.updateNote(note)
                        }
                    }
                    "insertQuestions" -> {
                        val args = call.arguments as? Map<*, *>
                        val questions = (args?.get("questions") as? List<*>)
                            ?.mapNotNull { it as? Map<*, *> }
                            ?.map { toStringKeyMap(it) }
                            ?: emptyList()
                        runAsyncMethod(result) {
                            repository.insertQuestions(questions)
                            true
                        }
                    }
                    "getQuestions" -> {
                        val args = call.arguments as? Map<*, *>
                        val noteId = (args?.get("noteId") as? Number)?.toInt()
                        val difficulty =
                            (args?.get("difficulty") as? String)
                                ?.trim()
                                ?.lowercase()
                                ?.takeIf { it.isNotEmpty() }
                        val sourceFile = args?.get("sourceFile") as? String
                        runAsyncMethod(result) {
                            repository.getQuestions(noteId, difficulty, sourceFile)
                        }
                    }
                    "getQuestionsBySourceFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val sourceFile = (args?.get("sourceFile") as? String)?.trim().orEmpty()
                        if (sourceFile.isBlank()) {
                            result.success(emptyList<Map<String, Any?>>())
                            return@setMethodCallHandler
                        }
                        runAsyncMethod(result) {
                            repository.getQuestionsBySourceFile(sourceFile)
                        }
                    }
                    "updateQuestion" -> {
                        val args = call.arguments as? Map<*, *>
                        val question = (args?.get("question") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        runAsyncMethod(result) {
                            repository.updateQuestion(question)
                        }
                    }
                    "deleteQuestionById" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? Number)?.toInt() ?: 0
                        runAsyncMethod(result) {
                            repository.deleteQuestionById(id)
                        }
                    }
                    "deleteQuestionsBySourceFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val sourceFile = (args?.get("sourceFile") as? String)?.trim().orEmpty()
                        runAsyncMethod(result) {
                            repository.deleteQuestionsBySourceFile(sourceFile)
                            true
                        }
                    }
                    "insertStudyFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val studyFile = (args?.get("studyFile") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        runAsyncMethod(result) {
                            repository.insertStudyFile(studyFile)
                        }
                    }
                    "getStudyFiles" -> {
                        runAsyncMethod(result) {
                            repository.getStudyFiles()
                        }
                    }
                    "updateStudyFileQuizSet" -> {
                        val args = call.arguments as? Map<*, *>
                        val studyFile = (args?.get("studyFile") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        runAsyncMethod(result) {
                            repository.updateStudyFileQuizSet(studyFile)
                        }
                    }
                    "deleteSourceFileQuizSet" -> {
                        val args = call.arguments as? Map<*, *>
                        val fileName = (args?.get("fileName") as? String)?.trim().orEmpty()
                        if (fileName.isBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        runAsyncMethod(result) {
                            repository.deleteSourceFileQuizSet(fileName)
                            true
                        }
                    }
                    "upsertLockedApp" -> {
                        val args = call.arguments as? Map<*, *>
                        val lockedApp = (args?.get("lockedApp") as? Map<*, *>)
                            ?.let { toStringKeyMap(it) }
                            ?: emptyMap<String, Any?>()
                        runAsyncMethod(result) {
                            repository.upsertLockedApp(lockedApp)
                            val pkg = lockedApp["package_name"] as? String
                            val isLocked = (lockedApp["is_locked"] as? Number)?.toInt() == 1
                            if (!pkg.isNullOrBlank()) {
                                LockedAppsStore.setLocked(pkg, isLocked)
                            }
                            true
                        }
                    }
                    "getLockedApps" -> {
                        runAsyncMethod(result) { repository.getLockedApps() }
                    }
                    "setTemporaryUnlock" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageName = (args?.get("packageName") as? String)?.trim().orEmpty()
                        val until = args?.get("until") as? String
                        runAsyncMethod(result) {
                            repository.setTemporaryUnlock(packageName, until)
                            LockedAppsStore.setTemporaryUnlock(packageName, until)
                            true
                        }
                    }
                    "clearTemporaryUnlock" -> {
                        val args = call.arguments as? Map<*, *>
                        val packageName = (args?.get("packageName") as? String)?.trim().orEmpty()
                        runAsyncMethod(result) {
                            repository.setTemporaryUnlock(packageName, null)
                            LockedAppsStore.clearTemporaryUnlock(packageName)
                            true
                        }
                    }
                    "recordStudyStat" -> {
                        val args = call.arguments as? Map<*, *>
                        val correct = args?.get("correct") as? Boolean ?: false
                        runAsyncMethod(result) {
                            repository.recordStudyStat(correct)
                            true
                        }
                    }
                    "recordStudyAttempt" -> {
                        val args = call.arguments as? Map<*, *>
                        val correct = args?.get("correct") as? Boolean ?: false
                        val difficulty = normalizeDifficulty(args?.get("difficulty") as? String)
                        val sourceFile = (args?.get("sourceFile") as? String)?.trim()
                        runAsyncMethod(result) {
                            repository.recordStudyAttempt(correct, difficulty, sourceFile)
                            true
                        }
                    }
                    "recordQuizSessionDuration" -> {
                        val args = call.arguments as? Map<*, *>
                        val startedAt = args?.get("startedAt") as? String
                        val endedAt = args?.get("endedAt") as? String
                        runAsyncMethod(result) {
                            repository.recordQuizSessionDuration(startedAt, endedAt)
                            true
                        }
                    }
                    "getDifficultyAnalytics" -> {
                        runAsyncMethod(result) {
                            repository.getDifficultyAnalytics()
                        }
                    }
                    "getTodayStats" -> {
                        runAsyncMethod(result) {
                            repository.getTodayStats()
                        }
                    }
                    "getStudyStatsRange" -> {
                        val args = call.arguments as? Map<*, *>
                        val days = ((args?.get("days") as? Number)?.toInt() ?: 7)
                            .coerceIn(1, 365)
                        runAsyncMethod(result) {
                            repository.getStudyStatsRange(days)
                        }
                    }
                    "extractTextFromFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val path = readSafePath(args?.get("path"))
                        if (path.isBlank()) {
                            result.error(
                                "EXTRACT_TEXT_INVALID_ARGS",
                                "A valid file path is required.",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        val fileNameHint =
                            (args?.get("fileNameHint") as? String)?.trim()?.takeIf { it.isNotBlank() }
                        val dedupeKey = "extract-text:$path:${fileNameHint ?: ""}"
                        runDedupedHeavyMethod(
                            dedupeKey = dedupeKey,
                            throttleBucket = "extract-text",
                            result = result,
                            dispatcher = Dispatchers.IO,
                            errorCode = "EXTRACT_TEXT_FAILED",
                            defaultMessage = "Failed to extract text from file.",
                        ) {
                            DocumentTextExtractor.extract(path, fileNameHint)
                        }
                    }
                    "extractTextFromFileDetailed" -> {
                        val args = call.arguments as? Map<*, *>
                        val path = readSafePath(args?.get("path"))
                        if (path.isBlank()) {
                            result.error(
                                "EXTRACT_TEXT_DETAILED_INVALID_ARGS",
                                "A valid file path is required.",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        val fileNameHint =
                            (args?.get("fileNameHint") as? String)?.trim()?.takeIf { it.isNotBlank() }
                        val dedupeKey = "extract-text-detailed:$path:${fileNameHint ?: ""}"
                        runDedupedHeavyMethod(
                            dedupeKey = dedupeKey,
                            throttleBucket = "extract-text-detailed",
                            result = result,
                            dispatcher = Dispatchers.IO,
                            errorCode = "EXTRACT_TEXT_DETAILED_FAILED",
                            defaultMessage = "Failed to extract detailed text from file.",
                        ) {
                            DocumentTextExtractor.extractDetailed(path, fileNameHint)
                        }
                    }
                    "extractImagesFromFile" -> {
                        val args = call.arguments as? Map<*, *>
                        val path = readSafePath(args?.get("path"))
                        if (path.isBlank()) {
                            result.error(
                                "EXTRACT_IMAGES_INVALID_ARGS",
                                "A valid file path is required.",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        val fileNameHint =
                            (args?.get("fileNameHint") as? String)?.trim()?.takeIf { it.isNotBlank() }
                        val sourceFileName =
                            (args?.get("sourceFileName") as? String)?.trim()?.takeIf { it.isNotBlank() }
                        val dedupeKey =
                            "extract-images:$path:${sourceFileName ?: ""}:${fileNameHint ?: ""}"
                        runDedupedHeavyMethod(
                            dedupeKey = dedupeKey,
                            throttleBucket = "extract-images",
                            result = result,
                            dispatcher = Dispatchers.IO,
                            errorCode = "EXTRACT_IMAGES_FAILED",
                            defaultMessage = "Failed to extract images from file.",
                        ) {
                            DocumentTextExtractor.extractImages(
                                path = path,
                                outputRootPath = filesDir.absolutePath,
                                sourceFileName = sourceFileName,
                                fileNameHint = fileNameHint,
                            )
                        }
                    }
                    "generateQuestionsFromText" -> {
                        val args = call.arguments as? Map<*, *>
                        val noteId = ((args?.get("noteId") as? Number)?.toInt() ?: 0)
                            .coerceAtLeast(0)
                        val noteText = (args?.get("noteText") as? String ?: "")
                            .take(maxNoteTextChars)
                        if (noteText.isBlank()) {
                            result.error(
                                "GENERATE_QUESTIONS_INVALID_ARGS",
                                "Note text is required for question generation.",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        val targetCount = clampTargetCount(args?.get("targetCount"))
                        val difficulty = normalizeDifficulty(args?.get("difficulty") as? String)
                        val sourceFile =
                            (args?.get("sourceFile") as? String)?.trim()?.takeIf { it.isNotBlank() }
                        val exactMode = args?.get("exactMode") as? Boolean ?: false
                        val dedupeKey =
                            "generate:$noteId:$targetCount:$difficulty:${sourceFile ?: ""}:$exactMode:${noteText.hashCode()}"
                        runDedupedHeavyMethod(
                            dedupeKey = dedupeKey,
                            throttleBucket = "generate-questions",
                            result = result,
                            dispatcher = Dispatchers.Default,
                            errorCode = "GENERATE_QUESTIONS_FAILED",
                            defaultMessage = "Failed to generate questions from text.",
                        ) {
                            NlpQuestionGenerator.generate(
                                noteId = noteId,
                                noteText = noteText,
                                targetCount = targetCount,
                                difficulty = difficulty,
                                sourceFile = sourceFile,
                                exactMode = exactMode
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
