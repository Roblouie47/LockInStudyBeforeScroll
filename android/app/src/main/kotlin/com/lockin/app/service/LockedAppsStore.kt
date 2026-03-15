package com.lockin.app.service

import java.time.Instant

object LockedAppsStore {
    private val lockedPackages: MutableSet<String> = mutableSetOf()
    private val temporaryUnlockUntilIso: MutableMap<String, String> = mutableMapOf()

    @Synchronized
    fun lockedCount(): Int {
        return lockedPackages.size
    }

    @Synchronized
    fun hasAnyLockedApps(): Boolean {
        return lockedPackages.isNotEmpty()
    }

    @Synchronized
    fun replace(packages: List<String>) {
        lockedPackages.clear()
        lockedPackages.addAll(packages)
    }

    @Synchronized
    fun contains(packageName: String): Boolean {
        return lockedPackages.contains(packageName)
    }

    @Synchronized
    fun setLocked(packageName: String, isLocked: Boolean) {
        if (isLocked) {
            lockedPackages.add(packageName)
            return
        }
        lockedPackages.remove(packageName)
    }

    @Synchronized
    fun setTemporaryUnlock(packageName: String, untilIso: String?) {
        if (untilIso.isNullOrBlank()) {
            temporaryUnlockUntilIso.remove(packageName)
            return
        }
        temporaryUnlockUntilIso[packageName] = untilIso
    }

    @Synchronized
    fun clearTemporaryUnlock(packageName: String) {
        temporaryUnlockUntilIso.remove(packageName)
    }

    @Synchronized
    fun isCurrentlyLocked(packageName: String): Boolean {
        if (!lockedPackages.contains(packageName)) {
            return false
        }
        val untilIso = temporaryUnlockUntilIso[packageName] ?: return true
        return try {
            val until = Instant.parse(untilIso)
            val now = Instant.now()
            val stillUnlocked = now.isBefore(until)
            if (!stillUnlocked) {
                temporaryUnlockUntilIso.remove(packageName)
            }
            !stillUnlocked
        } catch (_: Exception) {
            true
        }
    }
}
