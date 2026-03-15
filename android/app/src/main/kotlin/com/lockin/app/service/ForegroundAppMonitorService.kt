package com.lockin.app.service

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
import com.lockin.app.R
import com.lockin.app.data.LockInRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking

class ForegroundAppMonitorService : Service() {
    companion object {
        private const val CHANNEL_ID = "lockin_monitor_channel"
        private const val NOTIFICATION_ID = 1001
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val repository by lazy { LockInRepository(this) }
    private var lastEventTime = 0L
    private var lastDetectedPackage: String? = null
    private var lastDetectedTime: Long = 0L
    private var pollDelayMs: Long = 700L

    override fun onCreate() {
        super.onCreate()
        hydrateLockStore()
        startAsForegroundService()
        lastEventTime = System.currentTimeMillis() - 1000L
        scope.launch {
            while (isActive) {
                detectForegroundApp()
                MonitoringDiagnostics.recordLoop(pollDelayMs)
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
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .build()
        startForeground(NOTIFICATION_ID, notification)
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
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
        val events = manager.queryEvents(lastEventTime, now)
        var currentPackage: String? = null
        val event = UsageEvents.Event()

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            if (event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND) {
                currentPackage = event.packageName
            }
        }
        lastEventTime = now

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
                OverlayLockService.show(this, packageName)
            } else {
                pollDelayMs = if (LockedAppsStore.hasAnyLockedApps()) 700L else 1800L
            }
        } ?: run {
            pollDelayMs = if (LockedAppsStore.hasAnyLockedApps()) 900L else 2200L
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
