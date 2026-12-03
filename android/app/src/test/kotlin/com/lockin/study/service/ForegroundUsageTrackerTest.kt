package com.lockin.study.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ForegroundUsageTrackerTest {
    private val tracker = ForegroundUsageTracker(100)
    private val selectedResume = ForegroundUsageTracker.Event(110, "selected", "Feed", true)

    @Test
    fun eventsBeforeProtectionStartsAreIgnored() {
        assertFalse(tracker.observe(selectedResume.copy(atMs = 99)))
        assertNull(tracker.foregroundPackage)
    }

    @Test
    fun overlappingPollsDoNotReplayThePreviousApp() {
        val otherResume = ForegroundUsageTracker.Event(112, "other", "Home", true)
        assertTrue(tracker.observe(selectedResume))
        assertTrue(tracker.observe(otherResume))
        assertFalse(tracker.observe(selectedResume))
        assertFalse(tracker.observe(otherResume))
        assertEquals("other", tracker.foregroundPackage)
    }

    @Test
    fun pauseClearsCurrentAppEvenWithoutTheNextResume() {
        tracker.observe(selectedResume)
        val pause = selectedResume.copy(atMs = 120, resumed = false)
        assertTrue(tracker.observe(pause))
        assertFalse(tracker.observe(selectedResume))
        assertNull(tracker.foregroundPackage)
    }

    @Test
    fun latePauseFromAnotherActivityDoesNotClearForeground() {
        tracker.observe(selectedResume)
        tracker.observe(selectedResume.copy(atMs = 111, activityName = "Detail"))
        tracker.observe(selectedResume.copy(atMs = 112, resumed = false))
        assertEquals("selected", tracker.foregroundPackage)
    }

    @Test
    fun distinctEventsAtTheSameTimestampAreAppliedOnce() {
        tracker.observe(selectedResume)
        val pause = selectedResume.copy(resumed = false)
        assertTrue(tracker.observe(pause))
        assertFalse(tracker.observe(selectedResume))
        assertFalse(tracker.observe(pause))
        assertNull(tracker.foregroundPackage)
    }

    @Test
    fun emptyPollKeepsForegroundForTimedRelock() {
        tracker.observe(selectedResume)
        assertEquals("selected", tracker.foregroundPackage)
    }
}
