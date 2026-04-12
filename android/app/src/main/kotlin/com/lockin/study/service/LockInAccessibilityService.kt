package com.lockin.study.service

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import kotlin.math.abs

class LockInAccessibilityService : AccessibilityService() {
    private var lastPackageName: String? = null
    private var lastTriggerTimeMs: Long = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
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
        val now = System.currentTimeMillis()
        val isDuplicatePackage = packageName == lastPackageName
        val isWithinDebounceWindow = abs(now - lastTriggerTimeMs) < 1200L
        if (isDuplicatePackage && isWithinDebounceWindow) {
            return
        }

        if (LockedAppsStore.isCurrentlyLocked(packageName)) {
            lastPackageName = packageName
            lastTriggerTimeMs = now
            OverlayLockService.show(this, packageName)
        }
    }

    override fun onInterrupt() {
        // Accessibility can be interrupted by system changes. Reset debounce state and rely on usage monitor fallback.
        lastPackageName = null
        lastTriggerTimeMs = 0L
    }
}
