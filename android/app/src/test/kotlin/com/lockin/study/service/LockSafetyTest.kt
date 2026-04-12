package com.lockin.study.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LockSafetyTest {

    @Test
    fun shouldIgnore_systemAndEmergencyPackages() {
        val appPackage = "com.lockin.study"

        assertTrue(LockSafety.shouldIgnorePackage("android", appPackage))
        assertTrue(LockSafety.shouldIgnorePackage("com.android.systemui", appPackage))
        assertTrue(LockSafety.shouldIgnorePackage("com.google.android.dialer", appPackage))
        assertTrue(LockSafety.shouldIgnorePackage("com.android.deskclock", appPackage))
    }

    @Test
    fun shouldNotIgnore_regularThirdPartyApps() {
        val appPackage = "com.lockin.study"
        assertEquals(false, LockSafety.shouldIgnorePackage("com.instagram.android", appPackage))
        assertEquals(false, LockSafety.shouldIgnorePackage("com.zhiliaoapp.musically", appPackage))
    }
}
