package com.lockin.app.util

import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import org.apache.poi.xslf.usermodel.XSLFTextShape
import org.apache.poi.xslf.usermodel.XMLSlideShow
import org.apache.poi.xwpf.usermodel.XWPFDocument
import java.io.File
import java.io.FileInputStream
import java.util.Locale
import java.util.zip.ZipException

object DocumentTextExtractor {
    fun extract(path: String): String {
        val file = File(path)
        if (!file.exists()) {
            return ""
        }

        val ext = file.extension.lowercase(Locale.US)
        return when (ext) {
            "txt", "md" -> file.readText()
            "pdf" -> extractPdf(file)
            "docx" -> extractDocx(file)
            "pptx" -> extractPptx(file)
            else -> file.readText()
        }.sanitize()
    }

    private fun extractPdf(file: File): String {
        return try {
            PDDocument.load(file).use { doc ->
                PDFTextStripper().getText(doc)
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractDocx(file: File): String {
        return try {
            FileInputStream(file).use { input ->
                XWPFDocument(input).use { doc ->
                    doc.paragraphs.joinToString("\n") { it.text }
                }
            }
        } catch (_: ZipException) {
            ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun extractPptx(file: File): String {
        return try {
            FileInputStream(file).use { input ->
                XMLSlideShow(input).use { slideshow ->
                    slideshow.slides.joinToString("\n") { slide ->
                        slide.shapes.joinToString("\n") { shape ->
                            (shape as? XSLFTextShape)?.text ?: ""
                        }
                    }
                }
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun String.sanitize(): String {
        return replace("\u0000", "")
            .replace(Regex("\\s+"), " ")
            .trim()
    }
}
