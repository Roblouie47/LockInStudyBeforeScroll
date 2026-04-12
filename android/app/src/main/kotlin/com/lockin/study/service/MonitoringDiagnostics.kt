package com.lockin.study.service

import android.content.Context
import android.os.BatteryManager
import android.os.Debug
import java.time.Instant
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

object MonitoringDiagnostics {
    private val loopCount = AtomicLong(0)
    private val totalLoopDelayMs = AtomicLong(0)
    private val triggerCount = AtomicLong(0)
    private val lastTriggerMillis = AtomicLong(0)
    private val processPssKb = AtomicInteger(0)

    @Volatile
    private var usedHeapMb: Double = 0.0

    @Synchronized
    fun recordLoop(delayMs: Long) {
        loopCount.incrementAndGet()
        totalLoopDelayMs.addAndGet(delayMs)

        // Sample memory occasionally to avoid overhead.
        if (loopCount.get() % 30L == 0L) {
            val rt = Runtime.getRuntime()
            val usedBytes = rt.totalMemory() - rt.freeMemory()
            usedHeapMb = usedBytes / (1024.0 * 1024.0)
            processPssKb.set(Debug.getPss().toInt())
        }
    }

    @Synchronized
    fun recordTrigger() {
        triggerCount.incrementAndGet()
        lastTriggerMillis.set(System.currentTimeMillis())
    }

    fun snapshot(context: Context): Map<String, Any?> {
        val loops = loopCount.get()
        val avgDelay = if (loops == 0L) 0.0 else totalLoopDelayMs.get().toDouble() / loops.toDouble()
        val battery = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val batteryPct = battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)

        val profile = when {
            avgDelay <= 550.0 -> "high-sensitivity"
            avgDelay <= 1000.0 -> "balanced"
            else -> "battery-saver"
        }

        return mapOf(
            "loop_count" to loops,
            "avg_poll_delay_ms" to avgDelay,
            "lock_triggers" to triggerCount.get(),
            "last_trigger_at" to lastTriggerMillis.get().takeIf { it > 0L }?.let { Instant.ofEpochMilli(it).toString() },
            "used_heap_mb" to usedHeapMb,
            "process_pss_mb" to (processPssKb.get().toDouble() / 1024.0),
            "battery_percent" to batteryPct,
            "monitor_profile" to profile
        )
    }
}
