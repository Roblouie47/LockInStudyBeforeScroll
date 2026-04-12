package com.lockin.study.service

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom

object LockIntentSecurity {
    const val EXTRA_SHOW_LOCK_OVERLAY = "show_lock_overlay"
    const val EXTRA_LOCKED_PACKAGE = "locked_package"
    const val EXTRA_REQUIRED_CORRECT_ANSWERS = "required_correct_answers"
    const val EXTRA_RELOCK_INTERVAL_MINUTES = "relock_interval_minutes"
    const val EXTRA_QUIZ_TYPE = "quiz_type"
    const val EXTRA_QUIZ_TYPES = "quiz_types"
    const val EXTRA_SOURCE_FILES = "source_files"
    const val EXTRA_LOCK_NONCE = "lock_nonce"

    private const val PREFS_NAME = "lock_intent_nonce_store_v1"
    private const val KEY_PENDING_NONCES_JSON = "pending_nonces_json_v1"
    private const val KEY_CONSUMED_NONCES_JSON = "consumed_nonces_json_v1"

    private const val DEFAULT_REQUIRED_CORRECT_ANSWERS = 3
    private const val MIN_REQUIRED_CORRECT_ANSWERS = 1
    private const val MAX_REQUIRED_CORRECT_ANSWERS = 100

    private const val DEFAULT_RELOCK_INTERVAL_MINUTES = 10
    private const val MIN_RELOCK_INTERVAL_MINUTES = 1
    private const val MAX_RELOCK_INTERVAL_MINUTES = 240

    private const val DEFAULT_QUIZ_TYPE = "true_false"
    private const val MAX_QUIZ_TYPES = 8
    private const val MAX_SOURCE_FILES = 40
    private const val MAX_SOURCE_FILE_LENGTH = 240
    private const val MAX_PACKAGE_NAME_LENGTH = 255

    private const val PENDING_NONCE_TTL_MS = 30_000L
    private const val CONSUMED_NONCE_RETENTION_MS = 15 * 60_000L

    private val packageNamePattern = Regex("^[a-zA-Z0-9._]{3,255}$")
    private val allowedQuizTypes = setOf(
        "identification",
        "evaluation",
        "true_false",
        "flashcard",
        "multiple_choice",
        "fill_in_the_blanks",
        "matching",
        "multiple_response",
    )
    private val secureRandom = SecureRandom()
    private val stateLock = Any()

    data class LockPayload(
        val packageName: String,
        val requiredCorrectAnswers: Int,
        val relockIntervalMinutes: Int,
        val quizTypes: List<String>,
        val sourceFiles: List<String>,
    )

    data class LockRequest(
        val nonce: String,
        val payload: LockPayload?,
    )

    data class IssuedLockIntent(
        val nonce: String,
        val payload: LockPayload,
    )

    enum class ValidationFailure {
        MISSING_NONCE,
        INVALID_NONCE,
        EXPIRED_NONCE,
        NONCE_ALREADY_USED,
        INVALID_PAYLOAD,
        PAYLOAD_MISMATCH,
    }

    data class ValidationResult(
        val payload: LockPayload? = null,
        val failure: ValidationFailure? = null,
    )

    private data class StoredNonceRecord(
        val nonceHash: String,
        val packageName: String,
        val requiredCorrectAnswers: Int,
        val relockIntervalMinutes: Int,
        val quizTypes: List<String>,
        val sourceFiles: List<String>,
        val issuedAtMs: Long,
        val expiresAtMs: Long,
    ) {
        fun toPayload(): LockPayload {
            return LockPayload(
                packageName = packageName,
                requiredCorrectAnswers = requiredCorrectAnswers,
                relockIntervalMinutes = relockIntervalMinutes,
                quizTypes = quizTypes,
                sourceFiles = sourceFiles,
            )
        }

        fun toJson(): JSONObject {
            return JSONObject()
                .put("nonceHash", nonceHash)
                .put("packageName", packageName)
                .put("requiredCorrectAnswers", requiredCorrectAnswers)
                .put("relockIntervalMinutes", relockIntervalMinutes)
                .put("quizTypes", JSONArray(quizTypes))
                .put("sourceFiles", JSONArray(sourceFiles))
                .put("issuedAtMs", issuedAtMs)
                .put("expiresAtMs", expiresAtMs)
        }

        companion object {
            fun fromJson(json: JSONObject): StoredNonceRecord? {
                val nonceHash = json.optString("nonceHash").trim()
                val packageName = json.optString("packageName").trim()
                if (nonceHash.isEmpty() || packageName.isEmpty()) {
                    return null
                }

                return StoredNonceRecord(
                    nonceHash = nonceHash,
                    packageName = packageName,
                    requiredCorrectAnswers =
                        json.optInt("requiredCorrectAnswers", DEFAULT_REQUIRED_CORRECT_ANSWERS)
                            .coerceIn(
                                MIN_REQUIRED_CORRECT_ANSWERS,
                                MAX_REQUIRED_CORRECT_ANSWERS,
                            ),
                    relockIntervalMinutes =
                        json.optInt("relockIntervalMinutes", DEFAULT_RELOCK_INTERVAL_MINUTES)
                            .coerceIn(
                                MIN_RELOCK_INTERVAL_MINUTES,
                                MAX_RELOCK_INTERVAL_MINUTES,
                            ),
                    quizTypes = sanitizeQuizTypes(jsonArrayToStrings(json.optJSONArray("quizTypes"))),
                    sourceFiles = sanitizeSourceFiles(
                        jsonArrayToStrings(json.optJSONArray("sourceFiles")),
                    ),
                    issuedAtMs = json.optLong("issuedAtMs", 0L),
                    expiresAtMs = json.optLong("expiresAtMs", 0L),
                )
            }
        }
    }

    fun issueLockIntent(
        context: Context,
        packageName: String,
        requiredCorrectAnswers: Int,
        relockIntervalMinutes: Int,
        quizTypes: List<String>,
        sourceFiles: List<String>,
    ): IssuedLockIntent? {
        val payload = sanitizePayload(
            packageName = packageName,
            requiredCorrectAnswers = requiredCorrectAnswers,
            relockIntervalMinutes = relockIntervalMinutes,
            quizTypes = quizTypes,
            sourceFiles = sourceFiles,
        ) ?: return null

        val nonce = generateNonce()
        val nonceHash = sha256Hex(nonce)
        val nowMs = System.currentTimeMillis()
        val record = StoredNonceRecord(
            nonceHash = nonceHash,
            packageName = payload.packageName,
            requiredCorrectAnswers = payload.requiredCorrectAnswers,
            relockIntervalMinutes = payload.relockIntervalMinutes,
            quizTypes = payload.quizTypes,
            sourceFiles = payload.sourceFiles,
            issuedAtMs = nowMs,
            expiresAtMs = nowMs + PENDING_NONCE_TTL_MS,
        )

        synchronized(stateLock) {
            val prefs = prefs(context)
            val pendingRecords = readPendingRecords(prefs).toMutableList()
            val consumedNonces = readConsumedNonces(prefs).toMutableMap()

            pendingRecords.add(record)
            persistState(
                prefs = prefs,
                nowMs = nowMs,
                pendingRecords = pendingRecords,
                consumedNonces = consumedNonces,
            )
        }

        return IssuedLockIntent(nonce = nonce, payload = payload)
    }

    fun extractLockRequest(intent: Intent?): LockRequest? {
        if (intent == null || !intent.getBooleanExtra(EXTRA_SHOW_LOCK_OVERLAY, false)) {
            return null
        }

        val nonce = readStringExtra(intent, EXTRA_LOCK_NONCE)
            ?.trim()
            .orEmpty()
        val packageName = readStringExtra(intent, EXTRA_LOCKED_PACKAGE)
            ?.trim()
            .orEmpty()
        val requiredCorrectAnswers = readIntExtra(
            intent = intent,
            key = EXTRA_REQUIRED_CORRECT_ANSWERS,
            defaultValue = DEFAULT_REQUIRED_CORRECT_ANSWERS,
        )
        val relockIntervalMinutes = readIntExtra(
            intent = intent,
            key = EXTRA_RELOCK_INTERVAL_MINUTES,
            defaultValue = DEFAULT_RELOCK_INTERVAL_MINUTES,
        )
        val quizTypeCandidates = mutableListOf<String>()
        quizTypeCandidates.addAll(readStringListExtra(intent, EXTRA_QUIZ_TYPES))
        readStringExtra(intent, EXTRA_QUIZ_TYPE)?.let { quizTypeCandidates.add(it) }
        val sourceFiles = readStringListExtra(intent, EXTRA_SOURCE_FILES)

        val payload = sanitizePayload(
            packageName = packageName,
            requiredCorrectAnswers = requiredCorrectAnswers,
            relockIntervalMinutes = relockIntervalMinutes,
            quizTypes = quizTypeCandidates,
            sourceFiles = sourceFiles,
        )

        return LockRequest(
            nonce = nonce,
            payload = payload,
        )
    }

    fun consumeAndValidateLockRequest(
        context: Context,
        request: LockRequest?,
    ): ValidationResult {
        if (request == null) {
            return ValidationResult(failure = ValidationFailure.INVALID_PAYLOAD)
        }
        if (request.nonce.isBlank()) {
            return ValidationResult(failure = ValidationFailure.MISSING_NONCE)
        }
        val payload = request.payload
            ?: return ValidationResult(failure = ValidationFailure.INVALID_PAYLOAD)

        val nonceHash = sha256Hex(request.nonce)
        val nowMs = System.currentTimeMillis()

        synchronized(stateLock) {
            val prefs = prefs(context)
            val pendingRecords = readPendingRecords(prefs).toMutableList()
            val consumedNonces = readConsumedNonces(prefs).toMutableMap()

            val consumedExpiryMs = consumedNonces[nonceHash]
            if (consumedExpiryMs != null && consumedExpiryMs >= nowMs) {
                persistState(
                    prefs = prefs,
                    nowMs = nowMs,
                    pendingRecords = pendingRecords,
                    consumedNonces = consumedNonces,
                )
                return ValidationResult(failure = ValidationFailure.NONCE_ALREADY_USED)
            }

            val matchingRecord = pendingRecords.firstOrNull { it.nonceHash == nonceHash }
            if (matchingRecord == null) {
                persistState(
                    prefs = prefs,
                    nowMs = nowMs,
                    pendingRecords = pendingRecords,
                    consumedNonces = consumedNonces,
                )
                return ValidationResult(failure = ValidationFailure.INVALID_NONCE)
            }

            if (matchingRecord.expiresAtMs < nowMs) {
                pendingRecords.removeAll { it.nonceHash == nonceHash }
                persistState(
                    prefs = prefs,
                    nowMs = nowMs,
                    pendingRecords = pendingRecords,
                    consumedNonces = consumedNonces,
                )
                return ValidationResult(failure = ValidationFailure.EXPIRED_NONCE)
            }

            if (!payloadEquals(matchingRecord.toPayload(), payload)) {
                persistState(
                    prefs = prefs,
                    nowMs = nowMs,
                    pendingRecords = pendingRecords,
                    consumedNonces = consumedNonces,
                )
                return ValidationResult(failure = ValidationFailure.PAYLOAD_MISMATCH)
            }

            pendingRecords.removeAll { it.nonceHash == nonceHash }
            consumedNonces[nonceHash] = nowMs + CONSUMED_NONCE_RETENTION_MS
            persistState(
                prefs = prefs,
                nowMs = nowMs,
                pendingRecords = pendingRecords,
                consumedNonces = consumedNonces,
            )
            return ValidationResult(payload = matchingRecord.toPayload())
        }
    }

    private fun payloadEquals(left: LockPayload, right: LockPayload): Boolean {
        return left.packageName == right.packageName &&
            left.requiredCorrectAnswers == right.requiredCorrectAnswers &&
            left.relockIntervalMinutes == right.relockIntervalMinutes &&
            left.quizTypes == right.quizTypes &&
            left.sourceFiles == right.sourceFiles
    }

    private fun sanitizePayload(
        packageName: String,
        requiredCorrectAnswers: Int,
        relockIntervalMinutes: Int,
        quizTypes: List<String>,
        sourceFiles: List<String>,
    ): LockPayload? {
        val normalizedPackageName = sanitizePackageName(packageName) ?: return null
        val normalizedRequiredCorrectAnswers =
            requiredCorrectAnswers.coerceIn(
                MIN_REQUIRED_CORRECT_ANSWERS,
                MAX_REQUIRED_CORRECT_ANSWERS,
            )
        val normalizedRelockIntervalMinutes =
            relockIntervalMinutes.coerceIn(
                MIN_RELOCK_INTERVAL_MINUTES,
                MAX_RELOCK_INTERVAL_MINUTES,
            )
        val normalizedQuizTypes = sanitizeQuizTypes(quizTypes)
        val normalizedSourceFiles = sanitizeSourceFiles(sourceFiles)

        return LockPayload(
            packageName = normalizedPackageName,
            requiredCorrectAnswers = normalizedRequiredCorrectAnswers,
            relockIntervalMinutes = normalizedRelockIntervalMinutes,
            quizTypes = normalizedQuizTypes,
            sourceFiles = normalizedSourceFiles,
        )
    }

    private fun sanitizePackageName(rawValue: String): String? {
        val normalized = rawValue.trim()
        if (normalized.isBlank() || normalized.length > MAX_PACKAGE_NAME_LENGTH) {
            return null
        }
        if (!normalized.contains('.')) {
            return null
        }
        if (!packageNamePattern.matches(normalized)) {
            return null
        }
        return normalized
    }

    private fun sanitizeQuizTypes(values: List<String>): List<String> {
        val normalized = values
            .map { it.trim().lowercase() }
            .filter { it.isNotBlank() }
            .filter { allowedQuizTypes.contains(it) }
            .distinct()
            .take(MAX_QUIZ_TYPES)
        return if (normalized.isEmpty()) {
            listOf(DEFAULT_QUIZ_TYPE)
        } else {
            normalized
        }
    }

    private fun sanitizeSourceFiles(values: List<String>): List<String> {
        return values
            .map { it.trim() }
            .filter { it.isNotBlank() }
            .map { if (it.length > MAX_SOURCE_FILE_LENGTH) it.take(MAX_SOURCE_FILE_LENGTH) else it }
            .distinct()
            .take(MAX_SOURCE_FILES)
    }

    private fun readStringExtra(intent: Intent, key: String): String? {
        val extras = intent.extras ?: return null
        return when (val raw = extras.get(key)) {
            is String -> raw
            else -> null
        }
    }

    private fun readIntExtra(intent: Intent, key: String, defaultValue: Int): Int {
        val extras = intent.extras ?: return defaultValue
        return when (val raw = extras.get(key)) {
            is Number -> raw.toInt()
            is String -> raw.trim().toIntOrNull() ?: defaultValue
            else -> defaultValue
        }
    }

    private fun readStringListExtra(intent: Intent, key: String): List<String> {
        val extras = intent.extras ?: return emptyList()
        return when (val raw = extras.get(key)) {
            is List<*> -> raw.filterIsInstance<String>()
            is Array<*> -> raw.filterIsInstance<String>()
            is String -> listOf(raw)
            else -> emptyList()
        }
    }

    private fun prefs(context: Context): SharedPreferences {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    private fun readPendingRecords(prefs: SharedPreferences): List<StoredNonceRecord> {
        val raw = prefs.getString(KEY_PENDING_NONCES_JSON, null) ?: return emptyList()
        val jsonArray = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        val records = mutableListOf<StoredNonceRecord>()
        for (index in 0 until jsonArray.length()) {
            val item = jsonArray.opt(index) as? JSONObject ?: continue
            val record = StoredNonceRecord.fromJson(item) ?: continue
            records.add(record)
        }
        return records
    }

    private fun readConsumedNonces(prefs: SharedPreferences): Map<String, Long> {
        val raw = prefs.getString(KEY_CONSUMED_NONCES_JSON, null) ?: return emptyMap()
        val jsonObject = runCatching { JSONObject(raw) }.getOrNull() ?: return emptyMap()
        val consumed = mutableMapOf<String, Long>()
        val keys = jsonObject.keys()
        while (keys.hasNext()) {
            val key = keys.next()?.toString()?.trim().orEmpty()
            if (key.isEmpty()) {
                continue
            }
            val expiry = jsonObject.optLong(key, 0L)
            if (expiry > 0L) {
                consumed[key] = expiry
            }
        }
        return consumed
    }

    private fun persistState(
        prefs: SharedPreferences,
        nowMs: Long,
        pendingRecords: List<StoredNonceRecord>,
        consumedNonces: Map<String, Long>,
    ) {
        val filteredPending = pendingRecords
            .filter { it.expiresAtMs >= nowMs }
            .sortedBy { it.expiresAtMs }
            .takeLast(24)
        val filteredConsumed = consumedNonces
            .filterValues { it >= nowMs }
            .toList()
            .sortedBy { it.second }
            .takeLast(128)
            .associate { it.first to it.second }

        val pendingJson = JSONArray()
        filteredPending.forEach { pendingJson.put(it.toJson()) }

        val consumedJson = JSONObject()
        filteredConsumed.forEach { (nonceHash, expiryMs) ->
            consumedJson.put(nonceHash, expiryMs)
        }

        prefs.edit()
            .putString(KEY_PENDING_NONCES_JSON, pendingJson.toString())
            .putString(KEY_CONSUMED_NONCES_JSON, consumedJson.toString())
            .apply()
    }

    private fun jsonArrayToStrings(values: JSONArray?): List<String> {
        if (values == null) {
            return emptyList()
        }
        val result = mutableListOf<String>()
        for (index in 0 until values.length()) {
            val value = values.opt(index) as? String ?: continue
            result.add(value)
        }
        return result
    }

    private fun generateNonce(): String {
        val bytes = ByteArray(24)
        secureRandom.nextBytes(bytes)
        return Base64.encodeToString(
            bytes,
            Base64.NO_WRAP or Base64.NO_PADDING or Base64.URL_SAFE,
        )
    }

    private fun sha256Hex(value: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
        return digest.joinToString(separator = "") { byte -> "%02x".format(byte) }
    }
}
