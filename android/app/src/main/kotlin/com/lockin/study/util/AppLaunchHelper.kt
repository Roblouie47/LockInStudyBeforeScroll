package com.lockin.study.util

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import java.io.ByteArrayOutputStream

object AppLaunchHelper {
    fun getLaunchableApps(context: Context): List<Map<String, Any?>> {
        val intent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
        }

        val resolveInfos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.queryIntentActivities(
                intent,
                PackageManager.ResolveInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.queryIntentActivities(intent, 0)
        }

        return resolveInfos
            .mapNotNull { resolveInfo ->
                val packageName = resolveInfo.activityInfo?.packageName?.trim().orEmpty()
                if (packageName.isBlank() || packageName == context.packageName) {
                    return@mapNotNull null
                }
                val appName = resolveInfo.loadLabel(context.packageManager)
                    ?.toString()
                    ?.trim()
                    .takeUnless { it.isNullOrBlank() }
                    ?: packageName
                mapOf(
                    "package_name" to packageName,
                    "app_name" to appName,
                )
            }
            .distinctBy { (it["package_name"] as String).lowercase() }
            .sortedWith(
                compareBy<Map<String, Any?>>(
                    { (it["app_name"] as String).lowercase() },
                    { (it["package_name"] as String).lowercase() },
                )
            )
    }

    fun getAppIconBytes(context: Context, packageName: String): ByteArray? {
        val normalized = packageName.trim()
        if (normalized.isEmpty()) {
            return null
        }

        val drawable = runCatching {
            context.packageManager.getApplicationIcon(normalized)
        }.getOrNull() ?: return null

        return drawableToPng(drawable)
    }

    fun launchPackage(context: Context, packageName: String): Boolean {
        val normalized = packageName.trim()
        if (normalized.isEmpty()) {
            return false
        }

        val launchIntent = context.packageManager.getLaunchIntentForPackage(normalized)
            ?: fallbackLaunchIntent(context, normalized)
            ?: return false

        launchIntent.addFlags(
            Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        )

        return runCatching {
            context.startActivity(launchIntent)
            true
        }.getOrDefault(false)
    }

    private fun fallbackLaunchIntent(context: Context, packageName: String): Intent? {
        val intent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
            setPackage(packageName)
        }

        val resolveInfos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.queryIntentActivities(
                intent,
                PackageManager.ResolveInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.queryIntentActivities(intent, 0)
        }

        return if (resolveInfos.isEmpty()) {
            null
        } else {
            intent
        }
    }

    private fun drawableToPng(drawable: Drawable): ByteArray? {
        val bitmap = when (drawable) {
            is BitmapDrawable -> drawable.bitmap
            else -> {
                val width = drawable.intrinsicWidth.takeIf { it > 0 } ?: 128
                val height = drawable.intrinsicHeight.takeIf { it > 0 } ?: 128
                Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap ->
                    val canvas = Canvas(bitmap)
                    drawable.setBounds(0, 0, canvas.width, canvas.height)
                    drawable.draw(canvas)
                }
            }
        } ?: return null

        return ByteArrayOutputStream().use { stream ->
            if (bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)) {
                stream.toByteArray()
            } else {
                null
            }
        }
    }
}
