package com.lockin.app.overlay

import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.View
import android.view.animation.AccelerateDecelerateInterpolator
import android.widget.Button
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import com.lockin.app.R
import com.lockin.app.data.LockInRepository
import com.lockin.app.service.LockedAppsStore
import com.lockin.app.util.AppLaunchHelper
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import java.time.Instant
import kotlin.concurrent.thread
import kotlin.random.Random

class LockOverlayActivity : Activity() {
    private data class Challenge(
        val prompt: String,
        val options: List<String>,
        val correctIndex: Int,
    )

    private lateinit var packageNameTarget: String
    private lateinit var targetLabel: String
    private var requiredCorrectAnswers: Int = 1
    private var relockIntervalMinutes: Int = 2
    private var quizType: String = "true_false"
    private var quizTypes: List<String> = listOf("true_false")
    private var sourceFiles: List<String> = emptyList()
    private var correctCount: Int = 0

    @Volatile
    private var unlockInProgress: Boolean = false

    @Volatile
    private var sessionRecorded: Boolean = false

    private val sessionStartedAt: Instant = Instant.now()
    private val repository by lazy { LockInRepository(this) }

    private lateinit var questionText: TextView
    private lateinit var questionLabel: TextView
    private lateinit var progressText: TextView
    private lateinit var progressBar: ProgressBar
    private lateinit var feedbackText: TextView
    private lateinit var sessionHintText: TextView
    private lateinit var answerA: Button
    private lateinit var answerB: Button
    private lateinit var answerC: Button
    private lateinit var backButton: Button
    private var currentChallenge: Challenge? = null

    private val defaultAnswerFill = Color.parseColor("#F5F4FA")
    private val defaultAnswerStroke = Color.parseColor("#1F274A")
    private val correctFill = Color.parseColor("#D7F6DE")
    private val correctStroke = Color.parseColor("#23A55B")
    private val wrongFill = Color.parseColor("#FBE0E4")
    private val wrongStroke = Color.parseColor("#D24A68")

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

        targetLabel = resolveTargetLabel()

        questionLabel = findViewById(R.id.questionLabel)
        questionText = findViewById(R.id.questionText)
        progressText = findViewById(R.id.progressText)
        progressBar = findViewById(R.id.progressBar)
        feedbackText = findViewById(R.id.feedbackText)
        sessionHintText = findViewById(R.id.sessionHintText)
        answerA = findViewById(R.id.answerA)
        answerB = findViewById(R.id.answerB)
        answerC = findViewById(R.id.answerC)
        backButton = findViewById(R.id.backButton)

        findViewById<TextView>(R.id.lockMessage).text = getString(
            R.string.lock_overlay_message,
            targetLabel,
        )
        sessionHintText.text = getString(
            R.string.lock_overlay_tip,
            requiredCorrectAnswers,
            relockIntervalMinutes,
        )

        progressBar.max = requiredCorrectAnswers
        updateProgressText()
        bindChallenge(nextChallengeByType(), animate = false)

        backButton.setOnClickListener {
            if (!unlockInProgress) {
                finish()
            }
        }

        answerA.setOnClickListener { checkAnswer(0) }
        answerB.setOnClickListener { checkAnswer(1) }
        answerC.setOnClickListener { checkAnswer(2) }

        animateIntro()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // Keep the lock overlay active until the challenge flow decides completion.
    }

    override fun onDestroy() {
        recordQuizSessionIfNeeded()
        super.onDestroy()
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
        val wrong1 = correct + delta1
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

    private fun bindChallenge(challenge: Challenge, animate: Boolean = true) {
        currentChallenge = challenge
        questionLabel.text = if (sourceFiles.isEmpty()) {
            getString(R.string.lock_overlay_question_label)
        } else {
            "${getString(R.string.lock_overlay_question_label)} - ${sourceFiles.first()}"
        }
        questionText.text = challenge.prompt
        feedbackText.visibility = View.GONE
        feedbackText.text = ""

        val buttons = listOf(answerA, answerB, answerC)
        challenge.options.forEachIndexed { index, option ->
            val button = buttons[index]
            button.visibility = View.VISIBLE
            button.text = buildOptionLabel(index, option)
            resetAnswerStyle(button)
        }
        for (index in challenge.options.size until buttons.size) {
            buttons[index].visibility = View.GONE
        }

        if (animate) {
            animateQuestionSwap(buttons.filter { it.visibility == View.VISIBLE })
        }
    }

    private fun checkAnswer(selectedIndex: Int) {
        if (unlockInProgress) {
            return
        }

        val challenge = currentChallenge ?: return
        if (selectedIndex !in challenge.options.indices) {
            return
        }

        setAnswersEnabled(false)
        val selectedButton = buttonForIndex(selectedIndex)
        selectedButton.animate()
            .scaleX(0.98f)
            .scaleY(0.98f)
            .setDuration(90L)
            .withEndAction {
                selectedButton.animate().scaleX(1f).scaleY(1f).setDuration(90L).start()
            }
            .start()

        val isCorrect = selectedIndex == challenge.correctIndex
        if (isCorrect) {
            applyAnswerStyle(selectedButton, correctFill, correctStroke)
            correctCount += 1
            updateProgressText()
            showFeedback(
                if (correctCount >= requiredCorrectAnswers) {
                    getString(R.string.lock_overlay_feedback_unlocking, targetLabel)
                } else {
                    getString(R.string.lock_overlay_feedback_correct)
                },
                color = correctStroke,
            )

            if (correctCount >= requiredCorrectAnswers) {
                questionText.postDelayed({ grantTemporaryUnlockAsync() }, 340L)
                return
            }

            questionText.postDelayed({
                bindChallenge(nextChallengeByType())
                setAnswersEnabled(true)
            }, 420L)
            return
        }

        applyAnswerStyle(selectedButton, wrongFill, wrongStroke)
        showFeedback(
            getString(R.string.lock_overlay_feedback_retry),
            color = wrongStroke,
        )
        questionText.postDelayed({
            bindChallenge(nextChallengeByType())
            setAnswersEnabled(true)
        }, 460L)
    }

    private fun updateProgressText() {
        progressText.text = getString(
            R.string.lock_overlay_progress,
            correctCount,
            requiredCorrectAnswers,
        )
        progressBar.progress = correctCount.coerceAtMost(requiredCorrectAnswers)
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
                    repository.setTemporaryUnlock(packageNameTarget, untilIso)
                }
                LockedAppsStore.setTemporaryUnlock(packageNameTarget, untilIso)
                recordQuizSessionIfNeeded()
            }.isSuccess

            runOnUiThread {
                unlockInProgress = false
                if (!success) {
                    setAnswersEnabled(true)
                    Toast.makeText(
                        this,
                        getString(R.string.lock_overlay_unlock_failed),
                        Toast.LENGTH_SHORT,
                    ).show()
                    return@runOnUiThread
                }

                val launched = AppLaunchHelper.launchPackage(this, packageNameTarget)
                if (!launched) {
                    Toast.makeText(
                        this,
                        getString(R.string.lock_overlay_unlocked_for_minutes, relockIntervalMinutes),
                        Toast.LENGTH_SHORT,
                    ).show()
                }
                finish()
            }
        }
    }

    private fun animateIntro() {
        val buttons = listOf(answerA, answerB, answerC, backButton)
        buttons.forEachIndexed { index, button ->
            button.alpha = 0f
            button.translationY = 18f
            button.animate()
                .alpha(1f)
                .translationY(0f)
                .setStartDelay(70L * index)
                .setDuration(280L)
                .setInterpolator(AccelerateDecelerateInterpolator())
                .start()
        }
    }

    private fun animateQuestionSwap(visibleButtons: List<Button>) {
        questionText.alpha = 0f
        questionText.translationY = 18f
        questionText.animate()
            .alpha(1f)
            .translationY(0f)
            .setDuration(260L)
            .setInterpolator(AccelerateDecelerateInterpolator())
            .start()

        visibleButtons.forEachIndexed { index, button ->
            button.alpha = 0f
            button.translationY = 14f
            button.animate()
                .alpha(1f)
                .translationY(0f)
                .setStartDelay(40L * index)
                .setDuration(220L)
                .setInterpolator(AccelerateDecelerateInterpolator())
                .start()
        }
    }

    private fun showFeedback(message: String, color: Int) {
        feedbackText.text = message
        feedbackText.setTextColor(color)
        feedbackText.visibility = View.VISIBLE
        feedbackText.alpha = 0f
        feedbackText.animate().alpha(1f).setDuration(180L).start()
    }

    private fun setAnswersEnabled(enabled: Boolean) {
        answerA.isEnabled = enabled
        answerB.isEnabled = enabled
        answerC.isEnabled = enabled
        backButton.isEnabled = enabled
    }

    private fun buttonForIndex(index: Int): Button {
        return when (index) {
            0 -> answerA
            1 -> answerB
            else -> answerC
        }
    }

    private fun buildOptionLabel(index: Int, option: String): String {
        val badge = ('A'.code + index).toChar()
        return "$badge  $option"
    }

    private fun resetAnswerStyle(button: Button) {
        button.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(22f)
            setColor(defaultAnswerFill)
            setStroke(dpInt(1f), defaultAnswerStroke)
        }
        button.setTextColor(Color.parseColor("#201B38"))
    }

    private fun applyAnswerStyle(button: Button, fillColor: Int, strokeColor: Int) {
        button.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(22f)
            setColor(fillColor)
            setStroke(dpInt(1.5f), strokeColor)
        }
        button.setTextColor(Color.parseColor("#201B38"))
    }

    private fun dp(value: Float): Float {
        return resources.displayMetrics.density * value
    }

    private fun dpInt(value: Float): Int {
        return dp(value).toInt()
    }

    private fun recordQuizSessionIfNeeded() {
        if (sessionRecorded) {
            return
        }
        sessionRecorded = true
        thread(start = true, isDaemon = true) {
            runCatching {
                runBlocking(Dispatchers.IO) {
                    repository.recordQuizSessionDuration(
                        startedAt = sessionStartedAt.toString(),
                        endedAt = Instant.now().toString(),
                    )
                }
            }
        }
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
