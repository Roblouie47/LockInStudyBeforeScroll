package com.lockin.app.service

import android.content.Context
import android.content.Intent
import com.lockin.app.MainActivity

object OverlayLockService {
    fun show(context: Context, packageName: String) {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("show_lock_overlay", true)
            putExtra("required_correct_answers", 3)
            putExtra("locked_package", packageName)
        }
        context.startActivity(intent)
    }
}
