package com.lockin.study.service

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ProtectionSettingsTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun canceledRequestCannotBeReAdoptedFromQueuedIntent() {
        LockLaunchCoordinator.cancelActiveRequest()
        assertFalse(LockLaunchCoordinator.isCurrentRequest("queued-request"))
        assertFalse(LockLaunchCoordinator.onActivityIntentAccepted(
            context = context,
            packageName = "com.example.app",
            requestToken = "queued-request",
        ))
    }

    @Test
    fun savedOffDisablesBothLaunchPreflightsWithoutErasingRules() {
        val previous = ProtectionSettings.isEnabled(context)
        val previousRules = LockedAppsStore.readSavedRules(context)
        val customRule = LockedAppsStore.LockRule(
            requiredCorrectAnswers = 5,
            relockIntervalMinutes = 12,
            quizType = "flashcard",
            quizTypes = listOf("flashcard", "true_false"),
            sourceFiles = listOf("Notes.txt"),
        )
        val rules = mapOf("com.example.app" to customRule)

        try {
            LockedAppsStore.saveRules(context, rules)
            assertTrue(ProtectionSettings.setEnabled(context, true))
            assertTrue(ProtectionSettings.isEnabled(context))
            assertTrue(ProtectionSettings.setEnabled(context, false))
            assertFalse(ProtectionSettings.isEnabled(context))
            assertFalse(ProtectionSettings.canEnforce(context))
            assertEquals(rules, LockedAppsStore.readSavedRules(context))
        } finally {
            ProtectionSettings.setEnabled(context, previous)
            LockedAppsStore.saveRules(context, previousRules)
        }
    }
}
