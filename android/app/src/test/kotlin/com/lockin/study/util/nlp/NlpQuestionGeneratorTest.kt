package com.lockin.study.util.nlp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NlpQuestionGeneratorTest {

    private val sampleText = """
        Photosynthesis is the process by which green plants convert light energy into chemical energy.
        Chlorophyll in chloroplasts absorbs sunlight and helps produce glucose from carbon dioxide and water.
        Oxygen is released as a byproduct, which supports aerobic respiration in many organisms.
        The light-dependent reactions occur in the thylakoid membranes and generate ATP and NADPH.
        The Calvin cycle uses ATP and NADPH to fix carbon dioxide into carbohydrates.
        Environmental factors such as light intensity, temperature, and carbon dioxide concentration affect the rate.
        Stomata regulate gas exchange and transpiration in leaves during photosynthesis.
        Plants balance photosynthesis and respiration to maintain energy and growth.
        Producers form the base of food chains by storing solar energy in organic molecules.
        Efficient photosynthesis contributes to biomass production and ecosystem stability.
    """.trimIndent()

    @Test
    fun generate_returnsMinCountAndUniqueQuestions() {
        val out = NlpQuestionGenerator.generate(
            noteId = 1,
            noteText = sampleText,
            targetCount = 10,
            difficulty = "medium",
            sourceFile = "bio.txt",
            exactMode = false
        )

        assertTrue(out.size >= 10)
        val normalized = out.map { (it["question_text"] as String).lowercase().trim() }
        assertEquals(normalized.size, normalized.toSet().size)
    }

    @Test
    fun generate_setsDifficultyLabelConsistently() {
        val out = NlpQuestionGenerator.generate(
            noteId = 1,
            noteText = sampleText,
            targetCount = 10,
            difficulty = "hard",
            sourceFile = "bio.txt",
            exactMode = false
        )

        assertTrue(out.isNotEmpty())
        assertTrue(out.all { (it["difficulty"] as String) == "hard" })
    }
}
