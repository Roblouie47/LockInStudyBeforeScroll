package com.lockin.study.service

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId

object LockedAppsStore {
    data class LockRule(
        val requiredCorrectAnswers: Int,
        val relockIntervalMinutes: Int,
        val quizType: String,
        val quizTypes: List<String>,
        val sourceFiles: List<String>,
    )

    private const val DEFAULT_REQUIRED_ANSWERS = 1
    private const val DEFAULT_RELOCK_INTERVAL_MINUTES = 2
    private const val DEFAULT_QUIZ_TYPE = "true_false"

    private val lockedPackages: MutableSet<String> = mutableSetOf()
    private val temporaryUnlockUntilIso: MutableMap<String, String> = mutableMapOf()
    private val lockRulesByPackage: MutableMap<String, LockRule> = mutableMapOf()

    private fun defaultRule(): LockRule {
        return LockRule(
            requiredCorrectAnswers = DEFAULT_REQUIRED_ANSWERS,
            relockIntervalMinutes = DEFAULT_RELOCK_INTERVAL_MINUTES,
            quizType = DEFAULT_QUIZ_TYPE,
            quizTypes = listOf(DEFAULT_QUIZ_TYPE),
            sourceFiles = emptyList(),
        )
    }

    @Synchronized
    fun lockedCount(): Int {
        return lockedPackages.size
    }

    @Synchronized
    fun hasAnyLockedApps(): Boolean {
        return lockedPackages.isNotEmpty()
    }

    @Synchronized
    fun replace(packages: List<String>, rules: Map<String, LockRule> = emptyMap()) {
        lockedPackages.clear()
        lockedPackages.addAll(packages)

        lockRulesByPackage.clear()
        lockedPackages.forEach { pkg ->
            lockRulesByPackage[pkg] = rules[pkg] ?: defaultRule()
        }
    }

    fun saveRules(context: Context, rules: Map<String, LockRule>) {
        val saved = JSONObject()
        rules.forEach { (name, rule) ->
            saved.put(name, JSONObject()
                .put("answers", rule.requiredCorrectAnswers)
                .put("minutes", rule.relockIntervalMinutes)
                .put("type", rule.quizType)
                .put("types", JSONArray(rule.quizTypes))
                .put("files", JSONArray(rule.sourceFiles)))
        }
        context.getSharedPreferences("lockin_app_rules", Context.MODE_PRIVATE)
            .edit().putString("rules", saved.toString()).apply()
    }

    fun readSavedRules(context: Context): Map<String, LockRule> {
        val encoded = context.getSharedPreferences("lockin_app_rules", Context.MODE_PRIVATE)
            .getString("rules", null) ?: return emptyMap()
        val saved = runCatching { JSONObject(encoded) }.getOrElse { return emptyMap() }
        return buildMap {
            saved.keys().forEach { name ->
                val rule = saved.optJSONObject(name) ?: return@forEach
                val type = rule.optString("type", DEFAULT_QUIZ_TYPE)
                put(name, LockRule(
                    requiredCorrectAnswers = rule.optInt("answers", DEFAULT_REQUIRED_ANSWERS),
                    relockIntervalMinutes = rule.optInt("minutes", DEFAULT_RELOCK_INTERVAL_MINUTES),
                    quizType = type,
                    quizTypes = rule.optJSONArray("types").readStrings().ifEmpty { listOf(type) },
                    sourceFiles = rule.optJSONArray("files").readStrings(),
                ))
            }
        }
    }

    private fun JSONArray?.readStrings(): List<String> = when (this) {
        null -> emptyList()
        else -> List(length()) { optString(it) }.filter { it.isNotBlank() }
    }

    @Synchronized
    fun contains(packageName: String): Boolean {
        return lockedPackages.contains(packageName)
    }

    @Synchronized
    fun setLocked(packageName: String, isLocked: Boolean) {
        if (isLocked) {
            lockedPackages.add(packageName)
            if (!lockRulesByPackage.containsKey(packageName)) {
                lockRulesByPackage[packageName] = defaultRule()
            }
            return
        }
        lockedPackages.remove(packageName)
    }

    @Synchronized
    fun setRule(packageName: String, rule: LockRule) {
        lockRulesByPackage[packageName] = rule
    }

    @Synchronized
    fun getRule(packageName: String): LockRule {
        return lockRulesByPackage[packageName] ?: defaultRule()
    }

    @Synchronized
    fun setTemporaryUnlock(packageName: String, untilIso: String?) {
        if (untilIso.isNullOrBlank()) {
            temporaryUnlockUntilIso.remove(packageName)
            return
        }
        temporaryUnlockUntilIso[packageName] = untilIso
    }

    @Synchronized
    fun clearTemporaryUnlock(packageName: String) {
        temporaryUnlockUntilIso.remove(packageName)
    }

    @Synchronized
    fun isCurrentlyLocked(packageName: String): Boolean {
        if (!lockedPackages.contains(packageName)) {
            return false
        }
        val untilIso = temporaryUnlockUntilIso[packageName] ?: return true
        return try {
            val until = parseUnlockInstant(untilIso)
            val now = Instant.now()
            val stillUnlocked = now.isBefore(until)
            if (!stillUnlocked) {
                temporaryUnlockUntilIso.remove(packageName)
            }
            !stillUnlocked
        } catch (_: Exception) {
            true
        }
    }

    private fun parseUnlockInstant(untilIso: String): Instant {
        return runCatching { Instant.parse(untilIso) }
            .recoverCatching { OffsetDateTime.parse(untilIso).toInstant() }
            .recoverCatching {
                LocalDateTime.parse(untilIso)
                    .atZone(ZoneId.systemDefault())
                    .toInstant()
            }
            .getOrThrow()
    }
}
