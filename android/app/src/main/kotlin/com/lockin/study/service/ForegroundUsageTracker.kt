package com.lockin.study.service

/** Reduces overlapping UsageStats queries to the latest observed foreground activity. */
internal class ForegroundUsageTracker(startTimeMs: Long) {
    data class Event(
        val atMs: Long,
        val packageName: String,
        val activityName: String?,
        val resumed: Boolean,
    )

    private var lastEventTimeMs = startTimeMs
    private val eventsAtLastTimestamp = HashSet<Event>()
    private var foreground: Event? = null

    val foregroundPackage: String?
        get() = foreground?.packageName

    fun observe(event: Event): Boolean {
        if (event.atMs < lastEventTimeMs) return false
        if (event.atMs > lastEventTimeMs) {
            eventsAtLastTimestamp.clear()
            lastEventTimeMs = event.atMs
        }
        if (!eventsAtLastTimestamp.add(event)) return false

        val current = foreground
        if (event.resumed) {
            foreground = event
        } else if (current?.packageName == event.packageName &&
            (current.activityName == null || event.activityName == null ||
                current.activityName == event.activityName)
        ) {
            foreground = null
        }
        return true
    }
}
