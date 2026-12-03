package com.lockin.study.service

import android.content.Context
import android.util.Log

object OverlayLockService {
    private const val logTag = "LockInLockLaunch"

    fun show(
        context: Context,
        packageName: String,
        triggerSource: String = "unknown",
    ) {
        if (!ProtectionSettings.canEnforce(context)) return
        val normalizedPackageName = packageName.trim()
        if (normalizedPackageName.isEmpty()) {
            recordBlockedLaunch(
                source = triggerSource,
                packageName = packageName,
                reason = "blank_package_name",
            )
            return
        }

        val appContext = context.applicationContext
        val permissionFields = PermissionUtils.permissionStatusFields(appContext)
        val baseFields = permissionFields + mapOf(
            "source" to triggerSource,
            "package_name_hash" to normalizedPackageName.hashCode().toString(),
            "protection_active" to LockedAppsStore.hasAnyLockedApps(),
        )
        MonitoringDiagnostics.recordLockLaunchEvent(
            event = "launch_preflight",
            fields = baseFields,
        )
        Log.i(
            logTag,
            "launch_preflight source=$triggerSource package_name_hash=${normalizedPackageName.hashCode()} permissions_healthy=${baseFields["permissions_healthy"]}",
        )

        if (!LockedAppsStore.contains(normalizedPackageName)) {
            recordBlockedLaunch(
                source = triggerSource,
                packageName = normalizedPackageName,
                reason = "package_not_configured",
                extraFields = permissionFields,
            )
            return
        }

        if (!LockedAppsStore.isCurrentlyLocked(normalizedPackageName)) {
            recordBlockedLaunch(
                source = triggerSource,
                packageName = normalizedPackageName,
                reason = "package_not_locked",
                extraFields = permissionFields,
            )
            return
        }

        MonitoringDiagnostics.recordLockLaunchEvent(
            event = "package_matched",
            fields = baseFields,
        )
        Log.i(
            logTag,
            "package_matched source=$triggerSource package_name_hash=${normalizedPackageName.hashCode()}",
        )

        val rule = LockedAppsStore.getRule(normalizedPackageName)
        val requestedQuizTypes = if (rule.quizTypes.isNotEmpty()) {
            rule.quizTypes
        } else {
            listOf(rule.quizType)
        }

        val issuedLockIntent = LockIntentSecurity.issueLockIntent(
            context = appContext,
            packageName = normalizedPackageName,
            requiredCorrectAnswers = rule.requiredCorrectAnswers,
            relockIntervalMinutes = rule.relockIntervalMinutes,
            quizTypes = requestedQuizTypes,
            sourceFiles = rule.sourceFiles,
        ) ?: run {
            recordBlockedLaunch(
                source = triggerSource,
                packageName = normalizedPackageName,
                reason = "lock_intent_not_issued",
            )
            return
        }

        MonitoringDiagnostics.recordLockLaunchEvent(
            event = "session_created",
            fields = permissionFields + mapOf(
                "source" to triggerSource,
                "package_name_hash" to normalizedPackageName.hashCode().toString(),
                "request_token_hash" to issuedLockIntent.nonce.hashCode().toString(),
                "required_correct_answers" to rule.requiredCorrectAnswers,
                "relock_interval_minutes" to rule.relockIntervalMinutes,
            ),
        )
        Log.i(
            logTag,
            "session_created source=$triggerSource package_name_hash=${normalizedPackageName.hashCode()} request_token_hash=${issuedLockIntent.nonce.hashCode()}",
        )

        val launchAccepted = LockLaunchCoordinator.requestLaunch(
            context = appContext,
            source = triggerSource,
            issuedLockIntent = issuedLockIntent,
        )
        if (!launchAccepted) {
            recordBlockedLaunch(
                source = triggerSource,
                packageName = normalizedPackageName,
                reason = "launch_request_rejected",
                extraFields = permissionFields + mapOf(
                    "request_token_hash" to issuedLockIntent.nonce.hashCode().toString(),
                ),
            )
        }
    }

    private fun recordBlockedLaunch(
        source: String,
        packageName: String,
        reason: String,
        extraFields: Map<String, Any?> = emptyMap(),
    ) {
        MonitoringDiagnostics.recordLockLaunchEvent(
            event = "launch_blocked",
            fields = extraFields + mapOf(
                "source" to source,
                "package_name_hash" to packageName.hashCode().toString(),
                "blocked_reason" to reason,
            ),
        )
        Log.w(
            logTag,
            "launch_blocked source=$source package_name_hash=${packageName.hashCode()} blocked_reason=$reason",
        )
    }
}
