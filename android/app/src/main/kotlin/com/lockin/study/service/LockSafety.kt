package com.lockin.study.service

object LockSafety {
    private val ignoredPrefixes = listOf(
        "android",
        "com.android.systemui",
        "com.google.android.permissioncontroller",
        "com.android.permissioncontroller",
        "com.android.settings"
    )

    private val emergencyAllowedPackages = setOf(
        "com.android.dialer",
        "com.google.android.dialer",
        "com.samsung.android.incallui",
        "com.android.incallui",
        "com.android.server.telecom",
        "com.android.deskclock",
        "com.google.android.deskclock"
    )

    fun shouldIgnorePackage(packageName: String, appPackage: String): Boolean {
        if (packageName.isBlank()) return true
        if (packageName == appPackage) return true
        if (ignoredPrefixes.any { packageName.startsWith(it) }) return true
        if (emergencyAllowedPackages.contains(packageName)) return true
        return false
    }
}
