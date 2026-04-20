package com.lockin.study.service

import android.app.ActivityManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log

object LockLaunchCoordinator {
    private const val logTag = "LockInLockLaunch"
    private const val pendingIntentRetryDelayMs = 280L
    private const val secondPendingIntentRetryDelayMs = 900L
    private const val directRetryDelayMs = 1_450L
    private const val postDeliveryTaskResumeDelayMs = 700L
    private const val activityDeliveryTimeoutMs = 3_400L
    private const val routeDisplayTimeoutMs = 6_500L
    private const val displayedRouteStateTimeoutMs = 12_000L
    private const val attemptSuppressionWindowMs = 300L

    private enum class LaunchMethod(val id: String) {
        directActivity("direct_activity"),
        pendingIntent("pending_intent"),
        pendingIntentRetry("pending_intent_retry"),
        directActivityRetry("direct_activity_retry"),
        taskResume("task_resume"),
    }

    private sealed class LaunchResolution {
        data class NewRequest(val request: ActiveLaunchRequest) : LaunchResolution()

        data class ReuseActiveRequest(
            val request: ActiveLaunchRequest,
            val method: LaunchMethod,
        ) : LaunchResolution()
    }

    private data class ActiveLaunchRequest(
        val packageName: String,
        val requestToken: String,
        val source: String,
        val intentFactory: () -> Intent,
        val createdAtMs: Long,
        var attemptCount: Int = 0,
        var lastAttemptAtMs: Long = 0L,
        var activityDeliveredAtMs: Long = 0L,
        var routeDisplayedAtMs: Long = 0L,
        var lastLaunchMethodId: String? = null,
        var postDeliveryFallbackScheduled: Boolean = false,
    )

    private val handler = Handler(Looper.getMainLooper())
    private val stateLock = Any()

    @Volatile
    private var activeRequest: ActiveLaunchRequest? = null

    fun requestLaunch(
        context: Context,
        source: String,
        issuedLockIntent: LockIntentSecurity.IssuedLockIntent,
    ): Boolean {
        val packageName = issuedLockIntent.payload.packageName.trim()
        val requestToken = issuedLockIntent.nonce.trim()
        if (packageName.isEmpty() || requestToken.isEmpty()) {
            recordEvent(
                "launch_blocked",
                fields = mapOf(
                    "source" to source,
                    "blocked_reason" to "invalid_request",
                ),
                priority = Log.WARN,
            )
            return false
        }

        val appContext = context.applicationContext
        val now = System.currentTimeMillis()
        val resolution = synchronized(stateLock) {
            clearStaleRequestLocked(now, reason = "before_request")
            val existing = activeRequest
            if (existing != null) {
                val samePackage = existing.packageName == packageName
                val sameRequestToken = existing.requestToken == requestToken

                if (samePackage && sameRequestToken &&
                    (now - existing.lastAttemptAtMs) < attemptSuppressionWindowMs
                ) {
                    recordEventLocked(
                        "launch_blocked",
                        fields = mapOf(
                            "source" to source,
                            "package_name_hash" to packageHash(packageName),
                            "request_token_hash" to tokenHash(requestToken),
                            "blocked_reason" to "attempt_suppressed",
                        ),
                        priority = Log.DEBUG,
                    )
                    return@synchronized null
                }

                if (samePackage) {
                    val launchMethod = if (existing.routeDisplayedAtMs > 0L ||
                        existing.activityDeliveredAtMs > 0L
                    ) {
                        LaunchMethod.taskResume
                    } else {
                        LaunchMethod.pendingIntentRetry
                    }
                    recordEventLocked(
                        "launch_reuse_requested",
                        fields = requestFields(existing) + mapOf(
                            "requested_source" to source,
                            "requested_request_token_hash" to tokenHash(requestToken),
                            "launch_method" to launchMethod.id,
                        ),
                        priority = Log.INFO,
                    )
                    return@synchronized LaunchResolution.ReuseActiveRequest(
                        request = existing,
                        method = launchMethod,
                    )
                }

                clearActiveRequestLocked(
                    request = existing,
                    reason = "superseded_by_new_package",
                    blockedReason = "superseded_by_new_package",
                    priority = Log.INFO,
                )
            }

            val nextRequest = ActiveLaunchRequest(
                packageName = packageName,
                requestToken = requestToken,
                source = source,
                intentFactory = { buildLaunchIntent(appContext, issuedLockIntent) },
                createdAtMs = now,
            )
            activeRequest = nextRequest
            LaunchResolution.NewRequest(nextRequest)
        } ?: return false

        return when (resolution) {
            is LaunchResolution.NewRequest -> {
                val request = resolution.request
                recordEvent(
                    "launch_requested",
                    fields = requestFields(request),
                    priority = Log.INFO,
                )
                attemptLaunch(appContext, request.requestToken, LaunchMethod.directActivity)
                scheduleRetry(
                    context = appContext,
                    requestToken = request.requestToken,
                    delayMs = pendingIntentRetryDelayMs,
                    method = LaunchMethod.pendingIntent,
                )
                scheduleRetry(
                    context = appContext,
                    requestToken = request.requestToken,
                    delayMs = secondPendingIntentRetryDelayMs,
                    method = LaunchMethod.pendingIntentRetry,
                )
                scheduleRetry(
                    context = appContext,
                    requestToken = request.requestToken,
                    delayMs = directRetryDelayMs,
                    method = LaunchMethod.directActivityRetry,
                )
                scheduleTimeout(
                    requestToken = request.requestToken,
                    delayMs = activityDeliveryTimeoutMs,
                    blockedReason = "activity_not_delivered",
                    requireDeliveredActivity = false,
                )
                scheduleTimeout(
                    requestToken = request.requestToken,
                    delayMs = routeDisplayTimeoutMs,
                    blockedReason = "route_not_displayed",
                    requireDeliveredActivity = true,
                )
                true
            }
            is LaunchResolution.ReuseActiveRequest -> {
                attemptLaunch(
                    context = appContext,
                    requestToken = resolution.request.requestToken,
                    method = resolution.method,
                )
                true
            }
        }
    }

    fun onActivityIntentAccepted(
        context: Context,
        packageName: String,
        requestToken: String,
    ): Boolean {
        val now = System.currentTimeMillis()
        var postDeliveryFallbackToken: String? = null
        val (accepted, eventName, fields) = synchronized(stateLock) {
            val active = activeRequest
            when {
                active == null -> Triple(
                    true,
                    "activity_intent_received",
                    mapOf(
                        "package_name_hash" to packageHash(packageName),
                        "request_token_hash" to tokenHash(requestToken),
                        "delivery_match" to false,
                        "active_request_present" to false,
                    ),
                )
                active.packageName == packageName &&
                    active.requestToken == requestToken -> {
                    active.activityDeliveredAtMs = now
                    if (!active.postDeliveryFallbackScheduled) {
                        active.postDeliveryFallbackScheduled = true
                        postDeliveryFallbackToken = active.requestToken
                    }
                    Triple(
                        true,
                        "activity_intent_received",
                        requestFields(active),
                    )
                }
                active.packageName == packageName &&
                    active.activityDeliveredAtMs == 0L &&
                    active.routeDisplayedAtMs == 0L -> {
                    val adoptedRequest = active.copy(
                        requestToken = requestToken,
                        activityDeliveredAtMs = now,
                        postDeliveryFallbackScheduled = true,
                    )
                    activeRequest = adoptedRequest
                    postDeliveryFallbackToken = adoptedRequest.requestToken
                    Triple(
                        true,
                        "activity_intent_adopted",
                        requestFields(adoptedRequest) + mapOf(
                            "delivery_match" to false,
                            "previous_request_token_hash" to tokenHash(active.requestToken),
                        ),
                    )
                }
                else -> Triple(
                    false,
                    "activity_intent_rejected",
                    mapOf(
                        "package_name_hash" to packageHash(packageName),
                        "request_token_hash" to tokenHash(requestToken),
                        "delivery_match" to false,
                        "blocked_reason" to "superseded_by_active_request",
                        "active_package_name_hash" to packageHash(active.packageName),
                        "active_request_token_hash" to tokenHash(active.requestToken),
                        "active_route_displayed" to (active.routeDisplayedAtMs > 0L),
                    ),
                )
            }
        }

        recordEvent(
            eventName,
            fields = fields,
            priority = if (accepted) Log.INFO else Log.WARN,
        )
        postDeliveryFallbackToken?.let { requestTokenToResume ->
            schedulePostDeliveryTaskResume(
                context = context.applicationContext,
                requestToken = requestTokenToResume,
            )
        }
        return accepted
    }

    fun reportFlutterLaunchEvent(
        event: String,
        packageName: String?,
        requestToken: String?,
        detail: String? = null,
    ) {
        val normalizedEvent = event.trim().lowercase()
        if (normalizedEvent.isEmpty()) {
            return
        }

        val now = System.currentTimeMillis()
        val fields = synchronized(stateLock) {
            val active = activeRequest
            if (active != null &&
                packageName != null &&
                requestToken != null &&
                active.packageName == packageName &&
                active.requestToken == requestToken
            ) {
                when (normalizedEvent) {
                    "route_displayed" -> active.routeDisplayedAtMs = now
                    "route_dismissed" -> activeRequest = null
                }
                requestFields(active).toMutableMap().apply {
                    if (!detail.isNullOrBlank()) {
                        put("detail", detail)
                    }
                }
            } else {
                buildMap<String, Any?> {
                    if (!packageName.isNullOrBlank()) {
                        put("package_name_hash", packageHash(packageName))
                    }
                    if (!requestToken.isNullOrBlank()) {
                        put("request_token_hash", tokenHash(requestToken))
                    }
                    put("launch_match", false)
                    if (!detail.isNullOrBlank()) {
                        put("detail", detail)
                    }
                }
            }
        }

        recordEvent(
            "flutter_$normalizedEvent",
            fields = fields,
            priority = Log.INFO,
        )
    }

    private fun attemptLaunch(
        context: Context,
        requestToken: String,
        method: LaunchMethod,
    ) {
        val request = synchronized(stateLock) {
            val active = activeRequest ?: return@synchronized null
            if (active.requestToken != requestToken) {
                return@synchronized null
            }
            if (method != LaunchMethod.taskResume && active.routeDisplayedAtMs > 0L) {
                return@synchronized null
            }
            if (method == LaunchMethod.taskResume &&
                active.activityDeliveredAtMs == 0L &&
                active.routeDisplayedAtMs == 0L
            ) {
                return@synchronized null
            }
            active.attemptCount += 1
            active.lastAttemptAtMs = System.currentTimeMillis()
            active.lastLaunchMethodId = method.id
            active
        } ?: return

        val dispatchResult = when (method) {
            LaunchMethod.directActivity,
            LaunchMethod.directActivityRetry -> dispatchDirectActivity(
                context = context,
                intent = request.intentFactory(),
            )
            LaunchMethod.pendingIntent,
            LaunchMethod.pendingIntentRetry -> dispatchPendingIntent(
                context = context,
                intent = request.intentFactory(),
                requestToken = request.requestToken,
            )
            LaunchMethod.taskResume -> dispatchTaskResume(context)
        }

        val eventName = if (dispatchResult.isSuccess) {
            "launch_dispatched"
        } else {
            "launch_dispatch_failed"
        }
        val detail = dispatchResult.exceptionOrNull()?.message?.trim()
        val eventFields = requestFields(request).toMutableMap()
        eventFields["launch_method"] = method.id
        if (!detail.isNullOrBlank()) {
            eventFields["blocked_reason"] = detail
        }
        recordEvent(
            eventName,
            fields = eventFields,
            priority = if (dispatchResult.isSuccess) Log.INFO else Log.WARN,
        )
    }

    private fun dispatchDirectActivity(
        context: Context,
        intent: Intent,
    ): Result<Unit> {
        return runCatching {
            context.startActivity(intent)
        }
    }

    private fun dispatchPendingIntent(
        context: Context,
        intent: Intent,
        requestToken: String,
    ): Result<Unit> {
        return runCatching {
            val pendingIntent = PendingIntent.getActivity(
                context,
                requestToken.hashCode(),
                intent,
                PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            pendingIntent.send(
                context,
                0,
                null,
                null,
                null,
                null,
                buildBackgroundStartOptions(),
            )
        }
    }

    private fun dispatchTaskResume(context: Context): Result<Unit> {
        return runCatching {
            val activityManager =
                context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val existingTask = activityManager.appTasks.firstOrNull()
            if (existingTask != null) {
                runCatching {
                    existingTask.moveToFront()
                }.getOrElse {
                    context.startActivity(buildTaskResumeIntent(context))
                }
            } else {
                context.startActivity(buildTaskResumeIntent(context))
            }
        }
    }

    private fun scheduleRetry(
        context: Context,
        requestToken: String,
        delayMs: Long,
        method: LaunchMethod,
    ) {
        recordEvent(
            "launch_retry_scheduled",
            fields = mapOf(
                "request_token_hash" to tokenHash(requestToken),
                "launch_method" to method.id,
                "delay_ms" to delayMs,
            ),
            priority = Log.DEBUG,
        )
        handler.postDelayed(
            {
                if (!shouldRetry(requestToken)) {
                    return@postDelayed
                }
                attemptLaunch(context, requestToken, method)
            },
            delayMs,
        )
    }

    private fun schedulePostDeliveryTaskResume(
        context: Context,
        requestToken: String,
    ) {
        recordEvent(
            "launch_retry_scheduled",
            fields = mapOf(
                "request_token_hash" to tokenHash(requestToken),
                "launch_method" to LaunchMethod.taskResume.id,
                "delay_ms" to postDeliveryTaskResumeDelayMs,
                "retry_phase" to "post_delivery",
            ),
            priority = Log.DEBUG,
        )
        handler.postDelayed(
            {
                if (!shouldAttemptTaskResume(requestToken)) {
                    return@postDelayed
                }
                attemptLaunch(context, requestToken, LaunchMethod.taskResume)
            },
            postDeliveryTaskResumeDelayMs,
        )
    }

    private fun scheduleTimeout(
        requestToken: String,
        delayMs: Long,
        blockedReason: String,
        requireDeliveredActivity: Boolean,
    ) {
        handler.postDelayed(
            {
                val clearedFields = synchronized(stateLock) {
                    val active = activeRequest ?: return@synchronized null
                    if (active.requestToken != requestToken || active.routeDisplayedAtMs > 0L) {
                        return@synchronized null
                    }
                    val activityDelivered = active.activityDeliveredAtMs > 0L
                    if (requireDeliveredActivity != activityDelivered) {
                        return@synchronized null
                    }

                    activeRequest = null
                    requestFields(active).toMutableMap().apply {
                        put("blocked_reason", blockedReason)
                    }
                }

                if (clearedFields != null) {
                    recordEvent(
                        "launch_timeout",
                        fields = clearedFields,
                        priority = Log.WARN,
                    )
                }
            },
            delayMs,
        )
    }

    private fun shouldRetry(requestToken: String): Boolean {
        return synchronized(stateLock) {
            val active = activeRequest ?: return@synchronized false
            active.requestToken == requestToken &&
                active.activityDeliveredAtMs == 0L &&
                active.routeDisplayedAtMs == 0L
        }
    }

    private fun shouldAttemptTaskResume(requestToken: String): Boolean {
        return synchronized(stateLock) {
            val active = activeRequest ?: return@synchronized false
            active.requestToken == requestToken &&
                active.activityDeliveredAtMs > 0L &&
                active.routeDisplayedAtMs == 0L
        }
    }

    private fun clearStaleRequestLocked(now: Long, reason: String) {
        val active = activeRequest ?: return
        val ageMs = now - active.createdAtMs
        val hasDeliveredActivity = active.activityDeliveredAtMs > 0L
        val hasDisplayedRoute = active.routeDisplayedAtMs > 0L
        val staleWithoutDeliveredActivity =
            !hasDeliveredActivity && ageMs >= activityDeliveryTimeoutMs
        val staleWithoutDisplayedRoute =
            hasDeliveredActivity &&
                !hasDisplayedRoute &&
                ageMs >= routeDisplayTimeoutMs
        val staleDisplayedRouteState =
            hasDisplayedRoute && isDisplayedRouteStateStale(active, now)
        if (!staleWithoutDeliveredActivity &&
            !staleWithoutDisplayedRoute &&
            !staleDisplayedRouteState
        ) {
            return
        }

        clearActiveRequestLocked(
            request = active,
            reason = reason,
            blockedReason = when {
                staleDisplayedRouteState -> "displayed_route_state_stale"
                staleWithoutDisplayedRoute -> "route_not_displayed"
                else -> "activity_not_delivered"
            },
            priority = Log.WARN,
        )
    }

    private fun clearActiveRequestLocked(
        request: ActiveLaunchRequest,
        reason: String,
        blockedReason: String,
        priority: Int,
    ) {
        if (activeRequest?.requestToken == request.requestToken) {
            activeRequest = null
        }
        recordEventLocked(
            "launch_state_cleared",
            fields = requestFields(request) + mapOf(
                "reason" to reason,
                "blocked_reason" to blockedReason,
            ),
            priority = priority,
        )
    }

    private fun isDisplayedRouteStateStale(
        request: ActiveLaunchRequest,
        now: Long,
    ): Boolean {
        return request.routeDisplayedAtMs > 0L &&
            (now - request.routeDisplayedAtMs) >= displayedRouteStateTimeoutMs
    }

    private fun buildLaunchIntent(
        context: Context,
        issuedLockIntent: LockIntentSecurity.IssuedLockIntent,
    ): Intent {
        val payload = issuedLockIntent.payload
        return Intent(context, com.lockin.study.MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
            putExtra(LockIntentSecurity.EXTRA_SHOW_LOCK_OVERLAY, true)
            putExtra(LockIntentSecurity.EXTRA_LOCKED_PACKAGE, payload.packageName)
            putExtra(
                LockIntentSecurity.EXTRA_REQUIRED_CORRECT_ANSWERS,
                payload.requiredCorrectAnswers,
            )
            putExtra(
                LockIntentSecurity.EXTRA_RELOCK_INTERVAL_MINUTES,
                payload.relockIntervalMinutes,
            )
            putExtra(
                LockIntentSecurity.EXTRA_QUIZ_TYPE,
                payload.quizTypes.firstOrNull() ?: "true_false",
            )
            putStringArrayListExtra(
                LockIntentSecurity.EXTRA_QUIZ_TYPES,
                ArrayList(payload.quizTypes),
            )
            putStringArrayListExtra(
                LockIntentSecurity.EXTRA_SOURCE_FILES,
                ArrayList(payload.sourceFiles),
            )
            putExtra(LockIntentSecurity.EXTRA_LOCK_NONCE, issuedLockIntent.nonce)
        }
    }

    private fun buildTaskResumeIntent(context: Context): Intent {
        return Intent(context, com.lockin.study.MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
        }
    }

    private fun buildBackgroundStartOptions(): Bundle? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return null
        }

        return runCatching {
            val optionsClass = Class.forName("android.app.ActivityOptions")
            val makeBasicMethod = optionsClass.getMethod("makeBasic")
            val options = makeBasicMethod.invoke(null)
            val allowedMode = resolveAllowedBackgroundStartMode(optionsClass)

            optionsClass.methods.firstOrNull { method ->
                method.name == "setPendingIntentBackgroundActivityStartMode" &&
                    method.parameterTypes.size == 1
            }?.invoke(options, allowedMode)

            optionsClass.methods.firstOrNull { method ->
                method.name == "setPendingIntentCreatorBackgroundActivityStartMode" &&
                    method.parameterTypes.size == 1
            }?.invoke(options, allowedMode)

            optionsClass.getMethod("toBundle").invoke(options) as? Bundle
        }.getOrNull()
    }

    private fun resolveAllowedBackgroundStartMode(optionsClass: Class<*>): Int {
        val preferredFieldNames = listOf(
            "MODE_BACKGROUND_ACTIVITY_START_ALLOW_ALWAYS",
            "MODE_BACKGROUND_ACTIVITY_START_ALLOWED",
        )
        for (fieldName in preferredFieldNames) {
            val value = runCatching {
                optionsClass.getField(fieldName).getInt(null)
            }.getOrNull()
            if (value != null) {
                return value
            }
        }
        return 1
    }

    private fun requestFields(request: ActiveLaunchRequest): Map<String, Any?> {
        return mapOf(
            "package_name_hash" to packageHash(request.packageName),
            "request_token_hash" to tokenHash(request.requestToken),
            "source" to request.source,
            "attempt_count" to request.attemptCount,
            "launch_method" to (request.lastLaunchMethodId ?: "none"),
            "activity_delivered" to (request.activityDeliveredAtMs > 0L),
            "route_displayed" to (request.routeDisplayedAtMs > 0L),
        )
    }

    private fun packageHash(packageName: String): String {
        return packageName.hashCode().toString()
    }

    private fun tokenHash(requestToken: String): String {
        return requestToken.hashCode().toString()
    }

    private fun recordEvent(
        event: String,
        fields: Map<String, Any?> = emptyMap(),
        priority: Int = Log.DEBUG,
    ) {
        MonitoringDiagnostics.recordLockLaunchEvent(
            event = event,
            fields = fields,
        )
        val message = buildString {
            append(event)
            if (fields.isNotEmpty()) {
                append(" ")
                append(fields.entries.joinToString(", ") { "${it.key}=${it.value}" })
            }
        }
        Log.println(priority, logTag, message)
    }

    private fun recordEventLocked(
        event: String,
        fields: Map<String, Any?> = emptyMap(),
        priority: Int = Log.DEBUG,
    ) {
        recordEvent(event = event, fields = fields, priority = priority)
    }
}
