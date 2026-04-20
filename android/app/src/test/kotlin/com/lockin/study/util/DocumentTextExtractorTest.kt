package com.lockin.study.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.FileOutputStream
import java.nio.charset.StandardCharsets
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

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
        val slide2Layout = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest("PPTX slide 2 layout image 1")
        val slide2Master = DocumentTextExtractor
            .debugResolveStructuredSourceOrderKeyForTest("PPTX slide 2 master image 1")

        requireNotNull(pdfPage2)
        requireNotNull(pdfRendered)
        requireNotNull(slide1)
        requireNotNull(slide2)
        requireNotNull(slide2Layout)
        requireNotNull(slide2Master)

        assertTrue(pdfPage2 < pdfRendered)
        assertTrue(slide1 < slide2)
        assertTrue(slide2 < slide2Layout)
        assertTrue(slide2Layout < slide2Master)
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
    fun sourceTagAnchorIndex_usesNearestStructuredAnchorWhenSlideHasNoDigitalText() {
        val anchor = DocumentTextExtractor.debugResolveSourceTagAnchorIndexForTest(
            baseLines = listOf("Slide 1 intro", "Slide 3 summary"),
            sourceTag = "PPTX slide 2 master image 1",
            anchorLineIndexes = mapOf(
                "pptx slide 1" to 0,
                "pptx slide 3" to 1,
            ),
        )

        assertEquals(0, anchor)
    }

    @Test
    fun buildDocxMediaSourceHints_coversHeaderTablesAndLegacyRelationshipIds() {
        val file = createTempZip(
            "docx",
            mapOf(
                "word/document.xml" to """
                    <w:document xmlns:w="w" xmlns:r="r">
                      <w:body>
                        <w:p><w:r><w:drawing><a:blip r:embed="rIdBody1"/></w:drawing></w:r></w:p>
                      </w:body>
                    </w:document>
                """.trimIndent(),
                "word/_rels/document.xml.rels" to """
                    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                      <Relationship Id="rIdBody1" Target="media/image1.png"/>
                    </Relationships>
                """.trimIndent(),
                "word/header1.xml" to """
                    <w:hdr xmlns:w="w" xmlns:r="r" xmlns:v="v">
                      <w:tbl>
                        <w:tr>
                          <w:tc>
                            <w:p><w:r><v:imagedata r:id="rIdHeaderTable"/></w:r></w:p>
                          </w:tc>
                        </w:tr>
                      </w:tbl>
                    </w:hdr>
                """.trimIndent(),
                "word/_rels/header1.xml.rels" to """
                    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                      <Relationship Id="rIdHeaderTable" Target="media/headerTable.png"/>
                    </Relationships>
                """.trimIndent(),
            ),
        )

        val hints = DocumentTextExtractor.debugBuildDocxMediaSourceTagHintsForTest(file)

        assertEquals("DOCX paragraph 1 image 1", hints["word/media/image1.png"])
        assertEquals("DOCX header 1 table 1 image 1", hints["word/media/headertable.png"])
    }

    @Test
    fun buildPptxMediaSourceHints_traversesSlideLayoutsAndMasters() {
        val file = createTempZip(
            "pptx",
            mapOf(
                "ppt/slides/slide1.xml" to """
                    <p:sld xmlns:p="p" xmlns:r="r" xmlns:a="a">
                      <p:cSld>
                        <p:spTree>
                          <p:pic><a:blip r:embed="rIdSlideImg"/></p:pic>
                        </p:spTree>
                      </p:cSld>
                    </p:sld>
                """.trimIndent(),
                "ppt/slides/_rels/slide1.xml.rels" to """
                    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                      <Relationship Id="rIdSlideImg" Target="../media/slide.png"/>
                      <Relationship Id="rIdLayout" Target="../slideLayouts/slideLayout1.xml"/>
                    </Relationships>
                """.trimIndent(),
                "ppt/slideLayouts/slideLayout1.xml" to """
                    <p:sldLayout xmlns:p="p" xmlns:r="r" xmlns:a="a">
                      <p:cSld>
                        <p:bg><p:bgPr><a:blipFill><a:blip r:embed="rIdLayoutImg"/></a:blipFill></p:bgPr></p:bg>
                      </p:cSld>
                    </p:sldLayout>
                """.trimIndent(),
                "ppt/slideLayouts/_rels/slideLayout1.xml.rels" to """
                    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                      <Relationship Id="rIdLayoutImg" Target="../media/layout.png"/>
                      <Relationship Id="rIdMaster" Target="../slideMasters/slideMaster1.xml"/>
                    </Relationships>
                """.trimIndent(),
                "ppt/slideMasters/slideMaster1.xml" to """
                    <p:sldMaster xmlns:p="p" xmlns:r="r" xmlns:a="a">
                      <p:cSld>
                        <p:bg><p:bgPr><a:blipFill><a:blip r:embed="rIdMasterImg"/></a:blipFill></p:bgPr></p:bg>
                      </p:cSld>
                    </p:sldMaster>
                """.trimIndent(),
                "ppt/slideMasters/_rels/slideMaster1.xml.rels" to """
                    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                      <Relationship Id="rIdMasterImg" Target="../media/master.png"/>
                    </Relationships>
                """.trimIndent(),
            ),
        )

        val hints = DocumentTextExtractor.debugBuildPptxMediaSourceTagHintsForTest(file)

        assertEquals("PPTX slide 1 image 1", hints["ppt/media/slide.png"])
        assertEquals("PPTX slide 1 layout image 1", hints["ppt/media/layout.png"])
        assertEquals("PPTX slide 1 master image 1", hints["ppt/media/master.png"])
    }

        @Test
        fun buildDocxMediaSourceHints_recursesRelatedWordPartsWithSingleQuotedRelationships() {
                val file = createTempZip(
                        "docx",
                        mapOf(
                                "word/document.xml" to """
                                        <w:document xmlns:w='w' xmlns:r='r'>
                                            <w:body>
                                                <w:p><w:r><w:t>Body text</w:t></w:r></w:p>
                                            </w:body>
                                        </w:document>
                                """.trimIndent(),
                                "word/_rels/document.xml.rels" to """
                                        <Relationships xmlns='http://schemas.openxmlformats.org/package/2006/relationships'>
                                            <Relationship Target='textbox1.xml' Id='rIdTextboxPart'/>
                                        </Relationships>
                                """.trimIndent(),
                                "word/textbox1.xml" to """
                                        <w:txbxContent xmlns:w='w' xmlns:r='r'>
                                            <w:p><w:r><w:drawing><a:blip r:embed='rIdTextboxImage'/></w:drawing></w:r></w:p>
                                        </w:txbxContent>
                                """.trimIndent(),
                                "word/_rels/textbox1.xml.rels" to """
                                        <Relationships xmlns='http://schemas.openxmlformats.org/package/2006/relationships'>
                                            <Relationship Target='media/textbox.png' Id='rIdTextboxImage'/>
                                        </Relationships>
                                """.trimIndent(),
                        ),
                )

                val hints = DocumentTextExtractor.debugBuildDocxMediaSourceTagHintsForTest(file)

                assertEquals("DOCX textbox1 paragraph 1 image 1", hints["word/media/textbox.png"])
        }

        @Test
        fun buildPptxMediaSourceHints_supportsSingleQuotedEmbedAndRelationshipAttributes() {
                val file = createTempZip(
                        "pptx",
                        mapOf(
                                "ppt/slides/slide1.xml" to """
                                        <p:sld xmlns:p='p' xmlns:r='r' xmlns:a='a'>
                                            <p:cSld>
                                                <p:spTree>
                                                    <p:pic><a:blip r:embed='rIdImage1'/></p:pic>
                                                </p:spTree>
                                            </p:cSld>
                                        </p:sld>
                                """.trimIndent(),
                                "ppt/slides/_rels/slide1.xml.rels" to """
                                        <Relationships xmlns='http://schemas.openxmlformats.org/package/2006/relationships'>
                                            <Relationship Target='../media/singlequote.png' Id='rIdImage1'/>
                                        </Relationships>
                                """.trimIndent(),
                        ),
                )

                val hints = DocumentTextExtractor.debugBuildPptxMediaSourceTagHintsForTest(file)

                assertEquals("PPTX slide 1 image 1", hints["ppt/media/singlequote.png"])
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

    private fun createTempZip(
        suffix: String,
        entries: Map<String, String>,
    ): File {
        val file = File.createTempFile("document-text-extractor-", ".$suffix")
        file.deleteOnExit()
        ZipOutputStream(FileOutputStream(file)).use { output ->
            entries.forEach { (path, content) ->
                output.putNextEntry(ZipEntry(path))
                output.write(content.toByteArray(StandardCharsets.UTF_8))
                output.closeEntry()
            }
        }
        return file
    }
}
