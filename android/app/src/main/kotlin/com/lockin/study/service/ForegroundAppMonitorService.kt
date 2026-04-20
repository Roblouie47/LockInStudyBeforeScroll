package com.lockin.study.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import com.lockin.study.R
import com.lockin.study.data.LockInRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import java.time.Instant
import java.util.concurrent.atomic.AtomicLong

class ForegroundAppMonitorService : Service() {
    companion object {
        private const val CHANNEL_ID = "lockin_monitor_channel"
        private const val NOTIFICATION_ID = 1001

        @Volatile
        var isRunning: Boolean = false
            private set

        private val lastHeartbeatAtMs = AtomicLong(0L)

        fun currentHealthSnapshot(): Map<String, Any?> {
            val heartbeat = lastHeartbeatAtMs.get()
            return mapOf(
                "is_running" to isRunning,
                "last_heartbeat_at_ms" to heartbeat,
            )
        }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val repository by lazy { LockInRepository(this) }
    private var lastEventTime = 0L
    private var lastDetectedPackage: String? = null
    private var lastDetectedTime: Long = 0L
    private var pollDelayMs: Long = 700L
    private var activeUnlockedPackage: String? = null
    private var activeUnlockedStartedAtMs: Long = 0L

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        hydrateLockStore()
        startAsForegroundService()
        lastEventTime = System.currentTimeMillis() - 1000L
        scope.launch {
            while (isActive) {
                detectForegroundApp()
                MonitoringDiagnostics.recordLoop(pollDelayMs)
                lastHeartbeatAtMs.set(System.currentTimeMillis())
                delay(pollDelayMs)
            }
        }
    }

    private fun hydrateLockStore() {
        val rows = runBlocking(Dispatchers.IO) {
            repository.getLockedApps()
        }
        val lockedPackages = rows
            .filter { (it["is_locked"] as? Number)?.toInt() == 1 }
            .mapNotNull { it["package_name"] as? String }
        LockedAppsStore.replace(lockedPackages)
        rows.forEach {
            val packageName = it["package_name"] as? String ?: return@forEach
            LockedAppsStore.setTemporaryUnlock(packageName, it["temporary_unlock_until"] as? String)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!PermissionUtils.hasAllRequiredPermissions(this)) {
            MonitoringDiagnostics.recordLockLaunchEvent(
                event = "monitor_stopped",
                fields = PermissionUtils.permissionStatusFields(this) + mapOf(
                    "blocked_reason" to "missing_required_permissions",
                ),
            )
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    private fun startAsForegroundService() {
        createNotificationChannel()
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("LockIn protection is active")
            .setContentText("Blocking distracting apps until quiz unlock")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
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

    private fun detectForegroundApp() {
        val manager = getSystemService(USAGE_STATS_SERVICE) as UsageStatsManager
        val now = System.currentTimeMillis()
        val queryStart = (lastEventTime - 1500L).coerceAtLeast(now - 12_000L)
        val events = manager.queryEvents(queryStart, now)
        var currentPackage: String? = null
        val event = UsageEvents.Event()

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            if (isForegroundUsageEvent(event)) {
                currentPackage = event.packageName
            }
        }
        lastEventTime = now

        if (currentPackage != null) {
            updateUnlockedUsageSession(currentPackage, now)
        } else {
            maybeRelockUnlockedSession(now)
        }

        currentPackage?.let { packageName ->
            if (LockSafety.shouldIgnorePackage(packageName, applicationContext.packageName)) {
                return
            }
            val sameAsLast = packageName == lastDetectedPackage
            val inDebounce = (now - lastDetectedTime) < 1200L
            if (sameAsLast && inDebounce) {
                pollDelayMs = 1000L
                return
            }

            if (LockedAppsStore.isCurrentlyLocked(packageName)) {
                lastDetectedPackage = packageName
                lastDetectedTime = now
                pollDelayMs = 450L
                MonitoringDiagnostics.recordTrigger()
                MonitoringDiagnostics.recordLockLaunchEvent(
                    event = "app_detected",
                    fields = mapOf(
                        "source" to "usage_stats",
                        "package_name_hash" to packageName.hashCode().toString(),
                    ),
                )
                MonitoringDiagnostics.recordLockLaunchEvent(
                    event = "lock_match",
                    fields = mapOf(
                        "source" to "usage_stats",
                        "package_name_hash" to packageName.hashCode().toString(),
                        "protection_active" to true,
                    ),
                )
                OverlayLockService.show(
                    context = this,
                    packageName = packageName,
                    triggerSource = "usage_stats",
                )
            } else if (LockedAppsStore.contains(packageName)) {
                pollDelayMs = 600L
            } else {
                pollDelayMs = if (LockedAppsStore.hasAnyLockedApps()) 700L else 1800L
            }
        } ?: run {
            pollDelayMs = if (LockedAppsStore.hasAnyLockedApps()) 900L else 2200L
        }
    }

    private fun isForegroundUsageEvent(event: UsageEvents.Event): Boolean {
        if (event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND) {
            return true
        }
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            event.eventType == UsageEvents.Event.ACTIVITY_RESUMED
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

    private fun maybeRelockUnlockedSession(now: Long) {
        val packageName = activeUnlockedPackage ?: return
        if (!LockedAppsStore.isCurrentlyLocked(packageName)) {
            return
        }

        flushUnlockedUsageSession(now)
        lastDetectedPackage = packageName
        lastDetectedTime = now
        pollDelayMs = 450L
        MonitoringDiagnostics.recordTrigger()
        MonitoringDiagnostics.recordLockLaunchEvent(
            event = "app_detected",
            fields = mapOf(
                "source" to "usage_stats",
                "package_name_hash" to packageName.hashCode().toString(),
            ),
        )
        MonitoringDiagnostics.recordLockLaunchEvent(
            event = "lock_match",
            fields = mapOf(
                "source" to "usage_stats",
                "package_name_hash" to packageName.hashCode().toString(),
                "protection_active" to true,
            ),
        )
        OverlayLockService.show(
            context = this,
            packageName = packageName,
            triggerSource = "usage_stats",
        )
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
        flushUnlockedUsageSession()
        scope.cancel()
        super.onDestroy()
    }
}
