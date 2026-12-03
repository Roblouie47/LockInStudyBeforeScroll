package com.lockin.study.service

import android.app.KeyguardManager
import android.content.Context
import android.os.PowerManager

object ProtectionSettings {
    private const val PREFERENCES = "lockin_protection"
    private const val ENABLED = "enabled"

    fun isEnabled(context: Context): Boolean =
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .getBoolean(ENABLED, false)

    fun setEnabled(context: Context, enabled: Boolean): Boolean =
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .edit().putBoolean(ENABLED, enabled).commit()

    fun canEnforce(context: Context): Boolean =
        isEnabled(context) && ForegroundAppMonitorService.isRunning &&
            PermissionUtils.hasAllRequiredPermissions(context)

    fun canPresentQuiz(context: Context): Boolean {
        if (!canEnforce(context)) return false
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        return power.isInteractive && !keyguard.isKeyguardLocked
    }
}
