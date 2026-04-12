package com.lockin.study.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DocumentTextExtractorTest {

    @Test
    fun structuredSourceOrderKey_prioritizesDocxBodyBeforeHeaderFooter() {
        val paragraphKey = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest(
                "DOCX paragraph 2 run 1 image 1",
            )
        val tableKey = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest(
                "DOCX table 3 row 1 cell 1 paragraph 1 image 1",
            )
        val headerKey = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest(
                "DOCX header 1 paragraph 1 image 1",
            )
        val footerKey = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest(
                "DOCX footer 1 paragraph 1 image 1",
            )

        requireNotNull(paragraphKey)
        requireNotNull(tableKey)
        requireNotNull(headerKey)
        requireNotNull(footerKey)

        assertTrue(paragraphKey < tableKey)
        assertTrue(tableKey < headerKey)
        assertTrue(headerKey < footerKey)
    }

    @Test
    fun structuredSourceOrderKey_keepsPdfAndPptSlideOrderStable() {
        val pdfPage2 = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest("PDF page 2 image 1")
        val pdfRendered = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest("PDF page 2 rendered page")
        val slide1 = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest("PPTX slide 1 image 1")
        val slide2 = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest("PPTX slide 2 image 1")

        requireNotNull(pdfPage2)
        requireNotNull(pdfRendered)
        requireNotNull(slide1)
        requireNotNull(slide2)

        assertTrue(pdfPage2 < pdfRendered)
        assertTrue(slide1 < slide2)
    }

    @Test
    fun resolveOpenXmlTargetPath_normalizesRelativeOfficeMediaTargets() {
        val slideTarget = DocumentTextExtractor.debugResolveOpenXmlTargetPathForTest(
            "ppt/slides/slide2.xml",
            "../media/image3.png",
        )
        val docTarget = DocumentTextExtractor.debugResolveOpenXmlTargetPathForTest(
            "word/document.xml",
            "media/image1.jpeg",
        )
        val rootedTarget = DocumentTextExtractor.debugResolveOpenXmlTargetPathForTest(
            "word/header1.xml",
            "/word/media/image9.png",
        )

        assertEquals("ppt/media/image3.png", slideTarget)
        assertEquals("word/media/image1.jpeg", docTarget)
        assertEquals("word/media/image9.png", rootedTarget)
    }

    @Test
    fun sourceTagAnchorIndex_prefersMostSpecificExplicitAnchorHint() {
        val baseLines = listOf(
            "Intro paragraph",
            "Table row one",
            "Table row two",
            "Table row three",
            "Footer note",
        )
        val anchor = DocumentTextExtractor.debugResolveSourceTagAnchorIndexForTest(
            baseLines = baseLines,
            sourceTag = "DOCX table 2 row 3 cell 1 paragraph 1 image 1",
            anchorLineIndexes = mapOf(
                "docx table 2" to 1,
                "docx table 2 row 3" to 3,
            ),
        )

        assertEquals(3, anchor)
    }

    @Test
    fun sanitizeExtractedText_keepsReadableXmlTextButDropsMarkupArtifacts() {
        val cleaned = DocumentTextExtractor.debugSanitizeExtractedTextForTest(
            """
            Lesson Overview
            <w:t>Definition:</w:t>
            <w:t>Atoms are the basic unit of matter.</w:t>
            <?xml version="1.0" encoding="UTF-8"?>
            <svg viewBox="0 0 100 100"><text>Hidden vector text</text><path d="M0 0 L10 10"/></svg>
            xmlns="http://schemas.openxmlformats.org/drawingml/2006/main" viewBox="0 0 100 100"
            """.trimIndent(),
            "docx",
        )

        assertTrue(cleaned.contains("Lesson Overview"))
        assertTrue(cleaned.contains("Definition:"))
        assertTrue(cleaned.contains("Atoms are the basic unit of matter."))
        assertTrue(!cleaned.contains("<?xml"))
        assertTrue(!cleaned.contains("<svg"))
        assertTrue(!cleaned.contains("<path"))
        assertTrue(!cleaned.contains("Hidden vector text"))
        assertTrue(!cleaned.contains("xmlns="))
    }

    @Test
    fun sanitizeExtractedText_removesVectorCoordinateBlobsForStructuredDocs() {
        val cleaned = DocumentTextExtractor.debugSanitizeExtractedTextForTest(
            """
            Motion Review
            d="M 12 18 24 30 36 42 48 54 60 66"
            10 20 30 40 50 60 70 80 90 100 110 120
            Acceleration is the rate of change of velocity.
            """.trimIndent(),
            "pdf",
        )

        assertTrue(cleaned.contains("Motion Review"))
        assertTrue(cleaned.contains("Acceleration is the rate of change of velocity."))
        assertTrue(!cleaned.contains("M 12 18"))
        assertTrue(!cleaned.contains("10 20 30 40"))
    }
}
