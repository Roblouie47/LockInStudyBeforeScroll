package com.lockin.study.receiver

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import com.lockin.study.service.ForegroundAppMonitorService
import com.lockin.study.service.PermissionUtils

class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action
        val validAction = action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_LOCKED_BOOT_COMPLETED ||
            action == "android.intent.action.QUICKBOOT_POWERON"
        if (!validAction) {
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
