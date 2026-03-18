package com.lockin.app.overlay

import android.app.Activity
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.View
import android.widget.Button
import android.widget.TextView
import android.widget.Toast
import com.lockin.app.R
import com.lockin.app.data.LockInRepository
import com.lockin.app.service.LockedAppsStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import java.time.Instant
import kotlin.random.Random
import kotlin.concurrent.thread

class LockOverlayActivity : Activity() {
    private data class Challenge(
        val prompt: String,
        val options: List<String>,
        val correctIndex: Int,
    )

    private lateinit var packageNameTarget: String
    private var requiredCorrectAnswers: Int = 1
    private var relockIntervalMinutes: Int = 2
    private var quizType: String = "true_false"
    private var quizTypes: List<String> = listOf("true_false")
    private var sourceFiles: List<String> = emptyList()
    private var correctCount: Int = 0
    @Volatile
    private var unlockInProgress: Boolean = false

    private lateinit var questionText: TextView
    private lateinit var progressText: TextView
    private lateinit var answerA: Button
    private lateinit var answerB: Button
    private lateinit var answerC: Button
    private var currentChallenge: Challenge? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setFinishOnTouchOutside(false)
        setContentView(R.layout.activity_lock_overlay)

        packageNameTarget = intent.getStringExtra("locked_package") ?: ""
        requiredCorrectAnswers = intent.getIntExtra("required_correct_answers", 1).coerceIn(1, 10)
        relockIntervalMinutes = intent.getIntExtra("relock_interval_minutes", 2).coerceIn(1, 60)
        quizType = (intent.getStringExtra("quiz_type") ?: "true_false").trim().lowercase()
        val selectedTypes = intent.getStringArrayListExtra("quiz_types")
            ?.map { it.trim().lowercase() }
            ?.filter { it.isNotBlank() }
            ?.distinct()
            ?: emptyList()
        quizTypes = if (selectedTypes.isEmpty()) listOf(quizType) else selectedTypes
        sourceFiles = intent.getStringArrayListExtra("source_files")
            ?.map { it.trim() }
            ?.filter { it.isNotBlank() }
            ?.distinct()
            ?: emptyList()

        questionText = findViewById(R.id.questionText)
        progressText = findViewById(R.id.progressText)
        answerA = findViewById(R.id.answerA)
        answerB = findViewById(R.id.answerB)
        answerC = findViewById(R.id.answerC)

        val targetLabel = resolveTargetLabel()
        findViewById<TextView>(R.id.lockMessage).text =
            getString(R.string.lock_overlay_message, targetLabel, requiredCorrectAnswers)

        bindChallenge(nextChallengeByType())
        updateProgressText()

        findViewById<Button>(R.id.backButton).setOnClickListener {
            if (unlockInProgress) {
                return@setOnClickListener
            }
            finish()
        }

        answerA.setOnClickListener { checkAnswer(0) }
        answerB.setOnClickListener { checkAnswer(1) }
        answerC.setOnClickListener { checkAnswer(2) }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // Keep the lock overlay active until the challenge flow decides completion.
    }

    private fun nextChallengeMath(): Challenge {
        val left = Random.nextInt(2, 16)
        val right = Random.nextInt(2, 12)
        val useMultiply = Random.nextBoolean()
        val prompt = if (useMultiply) {
            "What is $left x $right?"
        } else {
            "What is $left + $right?"
        }
        val correct = if (useMultiply) left * right else left + right

        val delta1 = Random.nextInt(1, 4)
        val delta2 = Random.nextInt(4, 8)
        val wrong1 = (correct + delta1)
        val wrong2 = (correct - delta2).coerceAtLeast(0)
        val choices = listOf(correct, wrong1, wrong2).shuffled()
        val correctIndex = choices.indexOf(correct)
        return Challenge(
            prompt = prompt,
            options = choices.map { it.toString() },
            correctIndex = correctIndex,
        )
    }

    private fun nextChallengeTrueFalse(): Challenge {
        val left = Random.nextInt(2, 16)
        val right = Random.nextInt(2, 12)
        val expected = left + right
        val shown = if (Random.nextBoolean()) expected else expected + Random.nextInt(1, 4)
        val isTrue = shown == expected
        return Challenge(
            prompt = "True or False: $left + $right = $shown",
            options = listOf("True", "False"),
            correctIndex = if (isTrue) 0 else 1,
        )
    }

    private fun nextChallengeIdentification(): Challenge {
        val left = Random.nextInt(4, 15)
        val right = Random.nextInt(2, 10)
        val total = left + right
        val prompt = "Identify the missing value: $left + ? = $total"
        val correct = right
        val options = listOf(
            correct,
            (correct + Random.nextInt(1, 3)).coerceAtMost(20),
            (correct - Random.nextInt(1, 3)).coerceAtLeast(1),
        ).shuffled()
        return Challenge(
            prompt = prompt,
            options = options.map { it.toString() },
            correctIndex = options.indexOf(correct),
        )
    }

    private fun nextChallengeEvaluation(): Challenge {
        val prompt = "Evaluation: What is the best next step when you open a locked distractor app?"
        val options = listOf(
            "Answer the unlock quiz first",
            "Keep scrolling and ignore study goals",
            "Disable lock protection immediately",
        )
        return Challenge(prompt = prompt, options = options, correctIndex = 0)
    }

    private fun nextChallengeFlashcard(): Challenge {
        val prompt = "Flashcard: Which choice best matches 'streak' in LockIn?"
        val options = listOf(
            "Consecutive days with study activity",
            "The number of installed apps",
            "How bright the screen is",
        )
        return Challenge(prompt = prompt, options = options, correctIndex = 0)
    }

    private fun nextChallengeByType(): Challenge {
        val selectedType = if (quizTypes.isEmpty()) {
            quizType
        } else {
            quizTypes[Random.nextInt(quizTypes.size)]
        }
        return when (selectedType) {
            "true_false" -> nextChallengeTrueFalse()
            "identification" -> nextChallengeIdentification()
            "evaluation" -> nextChallengeEvaluation()
            "flashcard" -> nextChallengeFlashcard()
            else -> nextChallengeMath()
        }
    }

    private fun bindChallenge(challenge: Challenge) {
        currentChallenge = challenge
        questionText.text = challenge.prompt
        answerA.text = challenge.options[0]
        answerB.text = challenge.options[1]
        if (challenge.options.size >= 3) {
            answerC.visibility = View.VISIBLE
            answerC.text = challenge.options[2]
        } else {
            answerC.visibility = View.GONE
        }
    }

    private fun checkAnswer(selectedIndex: Int) {
        if (unlockInProgress) {
            return
        }

        val challenge = currentChallenge ?: return
        if (selectedIndex == challenge.correctIndex) {
            correctCount += 1
            if (correctCount >= requiredCorrectAnswers) {
                grantTemporaryUnlockAsync()
                return
            }

            updateProgressText()
            Toast.makeText(this, "Correct. Keep going!", Toast.LENGTH_SHORT).show()
            bindChallenge(nextChallengeByType())
            return
        }

        Toast.makeText(this, "Not quite. Try one more.", Toast.LENGTH_SHORT).show()
        bindChallenge(nextChallengeByType())
    }

    private fun updateProgressText() {
        progressText.text = getString(
            R.string.lock_overlay_progress,
            correctCount,
            requiredCorrectAnswers,
        )
    }

    private fun grantTemporaryUnlockAsync() {
        if (packageNameTarget.isBlank()) {
            Toast.makeText(this, getString(R.string.lock_overlay_unlock_failed), Toast.LENGTH_SHORT)
                .show()
            return
        }

        unlockInProgress = true
        setAnswersEnabled(false)

        thread(start = true, isDaemon = true) {
            val untilIso = Instant.now().plusSeconds(relockIntervalMinutes * 60L).toString()
            val success = runCatching {
                runBlocking(Dispatchers.IO) {
                    LockInRepository(this@LockOverlayActivity)
                        .setTemporaryUnlock(packageNameTarget, untilIso)
                }
                LockedAppsStore.setTemporaryUnlock(packageNameTarget, untilIso)
            }.isSuccess

            runOnUiThread {
                unlockInProgress = false
                setAnswersEnabled(true)

                if (success) {
                    Toast.makeText(
                        this,
                        getString(R.string.lock_overlay_unlocked_for_minutes, relockIntervalMinutes),
                        Toast.LENGTH_SHORT,
                    ).show()
                    finish()
                } else {
                    Toast.makeText(
                        this,
                        getString(R.string.lock_overlay_unlock_failed),
                        Toast.LENGTH_SHORT,
                    ).show()
                }
            }
        }
    }

    private fun setAnswersEnabled(enabled: Boolean) {
        answerA.isEnabled = enabled
        answerB.isEnabled = enabled
        answerC.isEnabled = enabled
        findViewById<Button>(R.id.backButton).isEnabled = enabled
    }

    private fun resolveTargetLabel(): String {
        if (packageNameTarget.isBlank()) {
            return getString(R.string.lock_overlay_unknown_app)
        }

        return try {
            val info = packageManager.getApplicationInfo(packageNameTarget, 0)
            packageManager.getApplicationLabel(info)?.toString()?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?: packageNameTarget
        } catch (_: PackageManager.NameNotFoundException) {
            packageNameTarget
        }
    }
}
