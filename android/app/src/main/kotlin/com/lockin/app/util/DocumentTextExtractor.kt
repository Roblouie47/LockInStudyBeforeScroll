package com.lockin.app.util

import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import org.apache.poi.hslf.extractor.PowerPointExtractor
import org.apache.poi.hslf.usermodel.HSLFSlideShow
import org.apache.poi.hwpf.HWPFDocument
import org.apache.poi.hwpf.extractor.WordExtractor
import org.apache.poi.xslf.usermodel.XSLFGroupShape
import org.apache.poi.xslf.usermodel.XSLFShape
import org.apache.poi.xslf.usermodel.XSLFTextParagraph
import org.apache.poi.xslf.usermodel.XSLFTextShape
import org.apache.poi.xslf.usermodel.XMLSlideShow
import org.apache.poi.xwpf.usermodel.XWPFDocument
import org.apache.poi.xwpf.usermodel.XWPFParagraph
import org.apache.poi.xwpf.usermodel.XWPFTable
import java.io.File
import java.io.FileInputStream
import java.nio.charset.Charset
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.zip.ZipException

object DocumentTextExtractor {
    private const val MAX_PLAIN_TEXT_BYTES = 5 * 1024 * 1024
    private const val MAX_BINARY_DOC_BYTES = 20 * 1024 * 1024

    fun extract(path: String, fileNameHint: String? = null): String {
        return try {
            val file = File(path)
            if (!file.exists() || !file.isFile) {
                return ""
            }

            val ext = resolveExtension(file, fileNameHint)
            if ((ext == "pdf" || ext == "docx" || ext == "docm" || ext == "doc" || ext == "pptx" || ext == "pptm" || ext == "ppt") && file.length() > MAX_BINARY_DOC_BYTES) {
                return ""
            }
            when (ext) {
                "txt", "md" -> extractPlainText(file)
                "pdf" -> extractPdf(file)
                "docx" -> extractDocx(file)
                "docm" -> extractDocx(file)
                "doc" -> extractDoc(file)
                "pptx" -> extractPptx(file)
                "pptm" -> extractPptx(file)
                "ppt" -> extractPpt(file)
                else -> extractPlainText(file)
            }.sanitize()
        } catch (_: Throwable) {
            ""
        }
    }

    private fun resolveExtension(file: File, fileNameHint: String?): String {
        val direct = file.extension.lowercase(Locale.US)
        if (direct.isNotBlank()) {
            return direct
        }
        val hint = fileNameHint?.trim().orEmpty()
        if (hint.isBlank()) {
            return ""
        }
        val dot = hint.lastIndexOf('.')
        if (dot < 0 || dot == hint.lastIndex) {
            return ""
        }
        return hint.substring(dot + 1).lowercase(Locale.US)
    }

    private fun extractPlainText(file: File): String {
        return try {
            if (file.length() > MAX_PLAIN_TEXT_BYTES) {
                ""
            } else {
                val bytes = file.readBytes()
                val candidates = listOf(
                    StandardCharsets.UTF_8,
                    StandardCharsets.UTF_16,
                    StandardCharsets.UTF_16LE,
                    StandardCharsets.UTF_16BE,
                    Charset.forName("windows-1252"),
                    StandardCharsets.ISO_8859_1
                )
                candidates
                    .mapNotNull { charset ->
                        runCatching { bytes.toString(charset).trim() }.getOrNull()
                    }
                    .maxByOrNull { it.length }
                    ?: ""
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractPdf(file: File): String {
        return try {
            PDDocument.load(file).use { doc ->
                PDFTextStripper().apply {
                    sortByPosition = true
                    lineSeparator = "\n"
                    paragraphEnd = "\n\n"
                }.getText(doc)
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractDocx(file: File): String {
        return try {
            FileInputStream(file).use { input ->
                XWPFDocument(input).use { doc ->
                    buildString {
                        appendStructuredParagraphs(doc.paragraphs)
                        appendStructuredTables(doc.tables)
                        appendStructuredParagraphs(doc.headerList.flatMap { it.paragraphs })
                        appendStructuredParagraphs(doc.footerList.flatMap { it.paragraphs })
                    }
                }
            }
        } catch (_: ZipException) {
            ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractDoc(file: File): String {
        return try {
            FileInputStream(file).use { input ->
                HWPFDocument(input).use { doc ->
                    WordExtractor(doc).use { extractor ->
                        extractor.text ?: ""
                    }
                }
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractPptx(file: File): String {
        return try {
            FileInputStream(file).use { input ->
                XMLSlideShow(input).use { slideshow ->
                    buildString {
                        slideshow.slides.forEachIndexed { index, slide ->
                            val lines = slide.shapes
                                .flatMap { shape -> extractShapeTexts(shape) }
                                .map { it.trim() }
                                .filter { it.isNotBlank() }
                            if (lines.isEmpty()) {
                                return@forEachIndexed
                            }
                            if (index > 0 && isNotEmpty()) {
                                appendLine()
                            }
                            lines.forEach { appendLine(it) }
                        }
                    }
                }
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractPpt(file: File): String {
        return try {
            FileInputStream(file).use { input ->
                HSLFSlideShow(input).use { slideshow ->
                    PowerPointExtractor(slideshow).use { extractor ->
                        extractor.text ?: ""
                    }
                }
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractShapeTexts(shape: XSLFShape): List<String> {
        return when (shape) {
            is XSLFTextShape -> shape.textParagraphs
                .mapNotNull { paragraph -> paragraphText(paragraph) }
            is XSLFGroupShape -> shape.shapes.flatMap { extractShapeTexts(it) }
            else -> emptyList()
        }
    }

    private fun paragraphText(paragraph: XSLFTextParagraph): String? {
        val text = paragraph.text
            ?.replace(Regex("\\s+"), " ")
            ?.trim()
            .orEmpty()
        if (text.isEmpty()) {
            return null
        }
        return if (paragraph.isBullet && !text.startsWith("\u2022") && !text.startsWith("-")) {
            "\u2022 $text"
        } else {
            text
        }
    }

    private fun StringBuilder.appendStructuredParagraphs(paragraphs: List<XWPFParagraph>) {
        paragraphs
            .mapNotNull { paragraphToLine(it) }
            .forEach { appendLine(it) }
    }

    private fun StringBuilder.appendStructuredTables(tables: List<XWPFTable>) {
        tables.forEach { table ->
            table.rows.forEach { row ->
                val line = row.tableCells
                    .mapNotNull { cell ->
                        cell.text
                            ?.replace(Regex("\\s+"), " ")
                            ?.trim()
                            ?.takeIf { it.isNotEmpty() }
                    }
                    .joinToString(" | ")
                if (line.isNotBlank()) {
                    appendLine(line)
                }
            }
        }
    }

    private fun paragraphToLine(paragraph: XWPFParagraph): String? {
        val text = paragraph.text
            ?.replace(Regex("\\s+"), " ")
            ?.trim()
            .orEmpty()
        if (text.isEmpty()) {
            return null
        }
        val style = paragraph.style.orEmpty()
        val isList = paragraph.numID != null ||
            style.contains("list", ignoreCase = true) ||
            style.contains("bullet", ignoreCase = true)
        return if (isList && !text.startsWith("\u2022") && !text.startsWith("-")) {
            "\u2022 $text"
        } else {
            text
        }
    }

    private fun String.sanitize(): String {
        return replace("\u00E2\u20AC\u00A2", "\u2022")
            .replace("\u00E2\u20AC\u201C", "\u2013")
            .replace("\u00E2\u20AC\u201D", "\u2014")
            .replace("\u0000", "")
            .replace(Regex("[\\t\\x0B\\f\\r ]+"), " ")
            .replace(Regex("\\n{3,}"), "\n\n")
            .trim()
    }
}
