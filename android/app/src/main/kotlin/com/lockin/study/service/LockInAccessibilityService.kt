package com.lockin.study.service

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import android.os.SystemClock

class LockInAccessibilityService : AccessibilityService() {
    private var lastPackageName: String? = null
    private var lastTriggerTimeMs: Long = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (!ProtectionSettings.canPresentQuiz(this)) return
        val eventType = event?.eventType ?: return
        if (!shouldHandleEventType(eventType)) {
            return
        }

        val packageName = event.packageName?.toString()?.trim().orEmpty()
        if (packageName.isEmpty()) {
            return
        }

        // Ignore system and emergency contexts (dialer/alarms/settings) to avoid deceptive lock behavior.
        if (LockSafety.shouldIgnorePackage(packageName, applicationContext.packageName)) {
            return
        }

        // Accessibility emits duplicate state changes rapidly; debounce them.
        val now = SystemClock.elapsedRealtime()
        val isDuplicatePackage = packageName == lastPackageName
        val isWithinDebounceWindow = now - lastTriggerTimeMs < 1200L
        if (isDuplicatePackage && isWithinDebounceWindow) {
            return
        }

        if (LockedAppsStore.isCurrentlyLocked(packageName)) {
            lastPackageName = packageName
            lastTriggerTimeMs = now
            MonitoringDiagnostics.recordLockLaunchEvent(
                event = "app_detected",
                fields = mapOf(
                    "source" to "accessibility",
                    "package_name_hash" to packageName.hashCode().toString(),
                ),
            )
            MonitoringDiagnostics.recordLockLaunchEvent(
                event = "lock_match",
                fields = mapOf(
                    "source" to "accessibility",
                    "package_name_hash" to packageName.hashCode().toString(),
                    "protection_active" to true,
                ),
            )
            OverlayLockService.show(
                context = this,
                packageName = packageName,
                triggerSource = "accessibility",
            )
        }
    }

    override fun onInterrupt() {
        // Accessibility can be interrupted by system changes. Reset debounce state and rely on usage monitor fallback.
        lastPackageName = null
        lastTriggerTimeMs = 0L
    }

    private fun shouldHandleEventType(eventType: Int): Boolean {
        return eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED ||
            eventType == AccessibilityEvent.TYPE_WINDOWS_CHANGED
    }
}
