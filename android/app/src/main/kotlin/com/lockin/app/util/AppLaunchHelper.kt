package com.lockin.app.util

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

object AppLaunchHelper {
    fun launchPackage(context: Context, packageName: String): Boolean {
        val normalized = packageName.trim()
        if (normalized.isEmpty()) {
            return false
        }

        val launchIntent = context.packageManager.getLaunchIntentForPackage(normalized)
            ?: fallbackLaunchIntent(context, normalized)
            ?: return false

        launchIntent.addFlags(
            Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        )

        return runCatching {
            context.startActivity(launchIntent)
            true
        }.getOrDefault(false)
    }

    private fun fallbackLaunchIntent(context: Context, packageName: String): Intent? {
        val intent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
            setPackage(packageName)
        }

        val resolveInfos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.queryIntentActivities(
                intent,
                PackageManager.ResolveInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.queryIntentActivities(intent, 0)
        }

        return if (resolveInfos.isEmpty()) {
            null
        } else {
            intent
        }
    }
}
