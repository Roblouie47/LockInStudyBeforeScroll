package com.lockin.app.service

import android.content.Context
import android.content.Intent
import com.lockin.app.MainActivity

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

        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("show_lock_overlay", true)
            putExtra("locked_package", packageName)
            putExtra("required_correct_answers", rule.requiredCorrectAnswers)
            putExtra("relock_interval_minutes", rule.relockIntervalMinutes)
            putExtra("quiz_type", rule.quizType)
            putStringArrayListExtra("quiz_types", ArrayList(rule.quizTypes))
            putStringArrayListExtra("source_files", ArrayList(rule.sourceFiles))
        }
        context.startActivity(intent)
    }
}
