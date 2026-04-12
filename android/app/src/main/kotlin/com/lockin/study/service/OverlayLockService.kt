package com.lockin.study.service

import android.content.Context
import android.content.Intent
import com.lockin.study.MainActivity

object OverlayLockService {
    @Volatile
    private var lastPackageShown: String? = null

    @Volatile
    private var lastShownAtMs: Long = 0L

    @Synchronized
    private fun shouldLaunch(packageName: String): Boolean {
        val now = System.currentTimeMillis()
        val samePackage = packageName == lastPackageShown
        val tooSoon = (now - lastShownAtMs) < 900L
        if (samePackage && tooSoon) {
            return false
        }
        lastPackageShown = packageName
        lastShownAtMs = now
        return true
    }

    fun show(context: Context, packageName: String) {
        if (!shouldLaunch(packageName)) {
            return
        }

        val rule = LockedAppsStore.getRule(packageName)
        val requestedQuizTypes = if (rule.quizTypes.isNotEmpty()) {
            rule.quizTypes
        } else {
            listOf(rule.quizType)
        }
        val issuedLockIntent = LockIntentSecurity.issueLockIntent(
            context = context,
            packageName = packageName,
            requiredCorrectAnswers = rule.requiredCorrectAnswers,
            relockIntervalMinutes = rule.relockIntervalMinutes,
            quizTypes = requestedQuizTypes,
            sourceFiles = rule.sourceFiles,
        ) ?: return
        val payload = issuedLockIntent.payload

        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(LockIntentSecurity.EXTRA_SHOW_LOCK_OVERLAY, true)
            putExtra(LockIntentSecurity.EXTRA_LOCKED_PACKAGE, payload.packageName)
            putExtra(
                LockIntentSecurity.EXTRA_REQUIRED_CORRECT_ANSWERS,
                payload.requiredCorrectAnswers,
            )
            putExtra(
                LockIntentSecurity.EXTRA_RELOCK_INTERVAL_MINUTES,
                payload.relockIntervalMinutes,
            )
            putExtra(
                LockIntentSecurity.EXTRA_QUIZ_TYPE,
                payload.quizTypes.firstOrNull() ?: "true_false",
            )
            putStringArrayListExtra(
                LockIntentSecurity.EXTRA_QUIZ_TYPES,
                ArrayList(payload.quizTypes),
            )
            putStringArrayListExtra(
                LockIntentSecurity.EXTRA_SOURCE_FILES,
                ArrayList(payload.sourceFiles),
            )
            putExtra(LockIntentSecurity.EXTRA_LOCK_NONCE, issuedLockIntent.nonce)
        }
        context.startActivity(intent)
    }
}
