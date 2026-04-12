package com.lockin.study.service

import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

class LockedAppsStoreTest {
    private val packageName = "com.example.locked.test"

    @After
    fun tearDown() {
        LockedAppsStore.clearTemporaryUnlock(packageName)
        LockedAppsStore.setLocked(packageName, false)
    }

    @Test
    fun `temporary unlock accepts UTC ISO timestamps`() {
        LockedAppsStore.setLocked(packageName, true)
        LockedAppsStore.setTemporaryUnlock(
            packageName,
            java.time.Instant.now().plusSeconds(120).toString(),
        )

        assertFalse(LockedAppsStore.isCurrentlyLocked(packageName))
    }

    @Test
    fun `temporary unlock accepts legacy local ISO timestamps`() {
        LockedAppsStore.setLocked(packageName, true)
        val localFutureIso = LocalDateTime.now(ZoneId.systemDefault())
            .plusMinutes(2)
            .toString()
        LockedAppsStore.setTemporaryUnlock(packageName, localFutureIso)

        assertFalse(LockedAppsStore.isCurrentlyLocked(packageName))
    }

    @Test
    fun `expired temporary unlock relocks the package`() {
        LockedAppsStore.setLocked(packageName, true)
        val expiredIso = LocalDateTime.now(ZoneId.systemDefault())
            .minusMinutes(2)
            .toString()
        LockedAppsStore.setTemporaryUnlock(packageName, expiredIso)

        assertTrue(LockedAppsStore.isCurrentlyLocked(packageName))
    }
}
