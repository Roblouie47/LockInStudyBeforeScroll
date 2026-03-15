package com.lockin.app.receiver

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import com.lockin.app.service.ForegroundAppMonitorService
import com.lockin.app.service.PermissionUtils

class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) {
            return
        }
        if (!PermissionUtils.hasAllRequiredPermissions(context)) {
            return
        }
        ContextCompat.startForegroundService(
            context,
            Intent(context, ForegroundAppMonitorService::class.java)
        )
    }
}
