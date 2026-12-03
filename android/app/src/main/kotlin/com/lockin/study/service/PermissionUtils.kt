package com.lockin.study.service

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.AppOpsManager
import android.content.Context
import android.os.Build
import android.provider.Settings
import android.view.accessibility.AccessibilityManager

object PermissionUtils {
    private val criticalPermissionKeys = setOf("usageStats", "overlay")

    fun permissionStatus(context: Context): Map<String, Boolean> {
        return mapOf(
            "usageStats" to hasUsageStatsPermission(context),
            "overlay" to canDrawOverlays(context),
            "accessibility" to isAccessibilityEnabled(context)
        )
    }

    fun missingRequiredPermissions(context: Context): List<String> {
        return permissionStatus(context)
            .filterValues { granted -> !granted }
            .keys
            .filter { key -> key in criticalPermissionKeys }
            .toList()
    }

    fun hasAllRequiredPermissions(context: Context): Boolean =
        hasUsageStatsPermission(context) && canDrawOverlays(context)

    fun permissionStatusFields(context: Context): Map<String, Any?> {
        val status = permissionStatus(context)
        val missing = status
            .filterValues { granted -> !granted }
            .keys
            .filter { key -> key in criticalPermissionKeys }

        return buildMap<String, Any?> {
            status.forEach { (key, granted) ->
                put("permission_$key", granted)
            }
            put("permissions_healthy", missing.isEmpty())
            put(
                "missing_permissions",
                if (missing.isEmpty()) {
                    "none"
                } else {
                    missing.joinToString(",")
                },
            )
        }
    }

    fun hasUsageStatsPermission(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                context.packageName
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                context.packageName
            )
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun canDrawOverlays(context: Context): Boolean {
        return Settings.canDrawOverlays(context)
    }

    fun isAccessibilityEnabled(context: Context): Boolean {
        val manager = context.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
        val enabledServices = manager.getEnabledAccessibilityServiceList(
            AccessibilityServiceInfo.FEEDBACK_ALL_MASK
        )
        return enabledServices.any { it.resolveInfo.serviceInfo.packageName == context.packageName }
    }
}
