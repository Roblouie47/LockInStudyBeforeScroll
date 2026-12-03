package com.lockin.study.service

import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Intent
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import com.lockin.study.MainActivity
import com.lockin.study.data.LockInRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.runBlocking
import java.time.Instant
import java.util.concurrent.atomic.AtomicLong

class ForegroundAppMonitorService : Service() {
    companion object {
        private const val CHANNEL_ID = "lockin_monitor_channel"
        private const val NOTIFICATION_ID = 1001
        private const val STOP_ACTION = "com.lockin.study.STOP_PROTECTION"

        @Volatile
        var isRunning: Boolean = false
            private set

        private val lastHeartbeatAtMs = AtomicLong(0L)
        @Volatile private var monitorFailure: String? = null

        fun recordStartFailure(reason: String) {
            monitorFailure = reason
            MonitoringDiagnostics.recordLockLaunchEvent("monitor_start_failed", mapOf("blocked_reason" to reason))
        }

        fun clearStartFailure() {
            monitorFailure = null
        }

        fun currentHealthSnapshot(): Map<String, Any?> {
            val heartbeat = lastHeartbeatAtMs.get()
            return mapOf(
                "is_running" to isRunning,
                "last_heartbeat_at_ms" to heartbeat,
                "monitor_failure" to monitorFailure,
            )
        }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val repository by lazy { LockInRepository(this) }
    private var lastEventTime = 0L
    private lateinit var usageTracker: ForegroundUsageTracker
    private var lastDetectionState: String? = null
    private var lastLockAttemptAtMs = -1_000L
    private var lastLockAttemptPackage: String? = null
    private val power by lazy { getSystemService(POWER_SERVICE) as PowerManager }
    private val keyguard by lazy { getSystemService(KEYGUARD_SERVICE) as KeyguardManager }
    private var pollDelayMs: Long = 700L
    private var activeUnlockedPackage: String? = null
    private var activeUnlockedStartedAtMs: Long = 0L

    override fun onCreate() {
        super.onCreate()
        if (!ProtectionSettings.isEnabled(this) || !PermissionUtils.hasAllRequiredPermissions(this)) {
            stopSelf()
            return
        }
        try {
            startAsForegroundService()
        } catch (error: RuntimeException) {
            recordStartFailure(if (error is SecurityException) {
                "foreground_service_permission_denied"
            } else {
                "foreground_service_start_rejected"
            })
            stopSelf()
            return
        }
        lastEventTime = System.currentTimeMillis()
        usageTracker = ForegroundUsageTracker(lastEventTime)
        scope.launch {
            try {
                hydrateLockStore()
            } catch (error: android.database.SQLException) {
                Log.w("LockInMonitor", "Could not load saved app rules", error)
                recordStartFailure("lock_rules_load_failed")
                stopSelf()
                return@launch
            }
            if (!ProtectionSettings.isEnabled(this@ForegroundAppMonitorService)) {
                stopSelf()
                return@launch
            }
            isRunning = true
            MonitoringDiagnostics.recordLockLaunchEvent("monitor_running")
            while (isActive) {
                if (!ProtectionSettings.canEnforce(this@ForegroundAppMonitorService)) {
                    MonitoringDiagnostics.recordLockLaunchEvent(
                        "monitor_stopped",
                        mapOf("blocked_reason" to if (ProtectionSettings.isEnabled(this@ForegroundAppMonitorService)) {
                            "required_permission_lost"
                        } else {
                            "protection_disabled"
                        }),
                    )
                    stopSelf()
                    break
                }
                try {
                    detectForegroundApp()
                } catch (_: SecurityException) {
                    recordStartFailure("usage_access_denied")
                    stopSelf()
                    break
                }
                MonitoringDiagnostics.recordLoop(pollDelayMs)
                lastHeartbeatAtMs.set(System.currentTimeMillis())
                delay(pollDelayMs)
            }
        }
    }

    private suspend fun hydrateLockStore() {
        val rows = withContext(Dispatchers.IO) { repository.getLockedApps() }
        val lockedPackages = rows
            .filter { (it["is_locked"] as? Number)?.toInt() == 1 }
            .mapNotNull { it["package_name"] as? String }
        LockedAppsStore.replace(lockedPackages, LockedAppsStore.readSavedRules(this))
        rows.forEach {
            val packageName = it["package_name"] as? String ?: return@forEach
            LockedAppsStore.setTemporaryUnlock(packageName, it["temporary_unlock_until"] as? String)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP_ACTION) {
            if (ProtectionSettings.setEnabled(this, false)) {
                clearStartFailure()
                LockLaunchCoordinator.cancelActiveRequest()
                MonitoringDiagnostics.recordLockLaunchEvent(
                    "monitor_stopped",
                    mapOf("blocked_reason" to "notification_stop"),
                )
                stopSelf()
            }
            return START_NOT_STICKY
        }
        if (!ProtectionSettings.isEnabled(this) || !PermissionUtils.hasAllRequiredPermissions(this)) {
            MonitoringDiagnostics.recordLockLaunchEvent(
                event = "monitor_stopped",
                fields = PermissionUtils.permissionStatusFields(this) + mapOf(
                    "blocked_reason" to "missing_required_permissions",
                ),
            )
            stopSelf()
            return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    private fun startAsForegroundService() {
        createNotificationChannel()
        val launch = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, ForegroundAppMonitorService::class.java).setAction(STOP_ACTION),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("LockIn protection is active")
            .setContentText("Blocking distracting apps until quiz unlock")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentIntent(launch)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Stop protection", stop)
            .setOngoing(true)
            .build()
        startForeground(NOTIFICATION_ID, notification)
    }

    private fun createNotificationChannel() {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) {
            return
        }
        val channel = NotificationChannel(
            CHANNEL_ID,
            "LockIn Monitor",
            NotificationManager.IMPORTANCE_LOW
        )
        channel.description = "Keeps app lock monitoring active in background"
        manager.createNotificationChannel(channel)
    }

    @Suppress("DEPRECATION") // MOVE_TO_* values also represent ACTIVITY_RESUMED/PAUSED on Android 10+.
    private fun detectForegroundApp() {
        val now = System.currentTimeMillis()
        if (!power.isInteractive || keyguard.isKeyguardLocked || now < lastEventTime) {
            usageTracker = ForegroundUsageTracker(now)
            lastEventTime = now
            flushUnlockedUsageSession(now)
            reportDetectionState("screen_or_clock_transition")
            pollDelayMs = 900L
            return
        }
        val manager = getSystemService(USAGE_STATS_SERVICE) as UsageStatsManager
        val queryStart = (lastEventTime - 1500L).coerceAtLeast(now - 12_000L)
        val events = manager.queryEvents(queryStart, now)
        if (events == null) {
            usageTracker = ForegroundUsageTracker(now)
            lastEventTime = now
            flushUnlockedUsageSession(now)
            reportDetectionState("usage_events_unavailable")
            return
        }
        val event = UsageEvents.Event()
        var newestResumeAt = 0L
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val resumed = when (event.eventType) {
                UsageEvents.Event.MOVE_TO_FOREGROUND -> true
                UsageEvents.Event.MOVE_TO_BACKGROUND -> false
                else -> continue
            }
            val packageName = event.packageName ?: continue
            val observed = usageTracker.observe(
                ForegroundUsageTracker.Event(event.timeStamp, packageName, event.className, resumed),
            )
            if (observed && resumed) newestResumeAt = event.timeStamp
        }
        lastEventTime = now
        val packageName = usageTracker.foregroundPackage
        if (newestResumeAt > 0L && packageName != null && packageName != applicationContext.packageName) {
            LockLaunchCoordinator.onForegroundObserved(packageName, newestResumeAt)
        }
        if (packageName == null || LockSafety.shouldIgnorePackage(packageName, applicationContext.packageName)) {
            flushUnlockedUsageSession(now)
            reportDetectionState(if (packageName == null) "no_foreground_activity" else "excluded_context")
            pollDelayMs = if (LockedAppsStore.hasAnyLockedApps()) 700L else 1800L
            return
        }

        if (!LockedAppsStore.contains(packageName)) {
            flushUnlockedUsageSession(now)
            reportDetectionState("no_matching_lock_rule")
            pollDelayMs = if (LockedAppsStore.hasAnyLockedApps()) 700L else 1800L
            return
        }

        updateUnlockedUsageSession(packageName, now)
        if (!LockedAppsStore.isCurrentlyLocked(packageName)) {
            reportDetectionState("temporary_unlock_active")
            pollDelayMs = 600L
            return
        }

        flushUnlockedUsageSession(now)
        reportDetectionState("matching_lock_rule")
        pollDelayMs = 450L
        val elapsed = SystemClock.elapsedRealtime()
        if (lastLockAttemptPackage == packageName && elapsed - lastLockAttemptAtMs < 1200L) return
        lastLockAttemptPackage = packageName
        lastLockAttemptAtMs = elapsed
        MonitoringDiagnostics.recordTrigger()
        OverlayLockService.show(this, packageName, triggerSource = "usage_stats")
    }

    private fun reportDetectionState(reason: String) {
        if (reason == lastDetectionState) return
        lastDetectionState = reason
        MonitoringDiagnostics.recordLockLaunchEvent(
            "usage_detection_state",
            mapOf("source" to "usage_stats", "detection_state" to reason),
        )
    }

    private fun updateUnlockedUsageSession(currentPackage: String, now: Long) {
        if (activeUnlockedPackage != null && currentPackage != activeUnlockedPackage) {
            flushUnlockedUsageSession(now)
        }

        if (!LockedAppsStore.contains(currentPackage)) {
            return
        }

        if (LockedAppsStore.isCurrentlyLocked(currentPackage)) {
            return
        }

        if (activeUnlockedPackage == currentPackage) {
            return
        }

        activeUnlockedPackage = currentPackage
        activeUnlockedStartedAtMs = now
    }

    private fun flushUnlockedUsageSession(now: Long = System.currentTimeMillis()) {
        val packageName = activeUnlockedPackage ?: return
        val startedAtMs = activeUnlockedStartedAtMs
        activeUnlockedPackage = null
        activeUnlockedStartedAtMs = 0L

        if (startedAtMs <= 0L || now <= startedAtMs) {
            return
        }

        runBlocking(Dispatchers.IO) {
            repository.recordUnlockedAppUsageDuration(
                packageName = packageName,
                startedAt = Instant.ofEpochMilli(startedAtMs).toString(),
                endedAt = Instant.ofEpochMilli(now).toString(),
            )
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        isRunning = false
        lastHeartbeatAtMs.set(0L)
        LockLaunchCoordinator.cancelActiveRequest()
        scope.cancel()
        flushUnlockedUsageSession()
        super.onDestroy()
    }
}
