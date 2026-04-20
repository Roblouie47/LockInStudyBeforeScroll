package com.lockin.study.util

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.pdf.PdfRenderer
import android.media.ExifInterface
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import com.caverock.androidsvg.SVG
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.tom_roush.pdfbox.cos.COSName
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDResources
import com.tom_roush.pdfbox.pdmodel.graphics.form.PDFormXObject
import com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
import com.tom_roush.pdfbox.text.PDFTextStripper
import org.apache.poi.hslf.extractor.PowerPointExtractor
import org.apache.poi.hslf.usermodel.HSLFGroupShape
import org.apache.poi.hslf.usermodel.HSLFPictureShape
import org.apache.poi.hslf.usermodel.HSLFShape
import org.apache.poi.hslf.usermodel.HSLFSlideShow
import org.apache.poi.hwpf.HWPFDocument
import org.apache.poi.hwpf.extractor.WordExtractor
import org.apache.poi.xslf.usermodel.XSLFGroupShape
import org.apache.poi.xslf.usermodel.XSLFPictureShape
import org.apache.poi.xslf.usermodel.XSLFShape
import org.apache.poi.xslf.usermodel.XSLFTextParagraph
import org.apache.poi.xslf.usermodel.XSLFTextShape
import org.apache.poi.xslf.usermodel.XMLSlideShow
import org.apache.poi.xwpf.usermodel.XWPFDocument
import org.apache.poi.xwpf.usermodel.XWPFParagraph
import org.apache.poi.xwpf.usermodel.XWPFRun
import org.apache.poi.xwpf.usermodel.XWPFTable
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.StandardCharsets
import java.util.LinkedHashMap
import java.util.LinkedHashSet
import java.util.Locale
import java.util.concurrent.TimeUnit
import java.util.zip.ZipException
import java.util.zip.ZipFile
import kotlin.math.max
import kotlin.math.min

object DocumentTextExtractor {
    private const val TAG = "DocumentTextExtractor"
    private const val MAX_PLAIN_TEXT_BYTES = 5 * 1024 * 1024
    private const val MAX_BINARY_DOC_BYTES = 20 * 1024 * 1024
    private const val MAX_EMBEDDED_IMAGE_BYTES = 24 * 1024 * 1024
    private const val MAX_TOTAL_EMBEDDED_IMAGE_BYTES = 160 * 1024 * 1024
    private const val MAX_EMBEDDED_IMAGES = 200
    private const val OCR_TIMEOUT_SECONDS = 8L
    private const val OCR_TARGET_LONG_SIDE = 1600
    private const val OCR_MAX_LONG_SIDE = 2200
    private const val OCR_MIN_LONG_SIDE = 420
    private const val OCR_MIN_QUALITY_SCORE = 0.58
    private const val OCR_FORMULA_MIN_QUALITY_SCORE = 0.74
    private const val OCR_DUPLICATE_WITH_DIGITAL_THRESHOLD = 0.84
    private const val OCR_ROTATION_RETRY_THRESHOLD = 0.70
    private const val OCR_MAX_ACCEPTED_SOURCE_DIAGNOSTICS = 20
    private const val OCR_MAX_REJECTED_SOURCE_DIAGNOSTICS = 24
    private const val MAX_PDF_RESOURCE_DEPTH = 5
    private const val MAX_OPEN_XML_RELATIONSHIP_DEPTH = 6

    private fun logStage(stage: String, details: Map<String, Any?> = emptyMap()) {
        val suffix = if (details.isEmpty()) {
            ""
        } else {
            details.entries.joinToString(
                separator = " ",
                prefix = " ",
            ) { entry -> "${entry.key}=${entry.value}" }
        }
        Log.d(TAG, "stage=$stage$suffix")
    }

    private fun sourceTagLogDetails(sourceTag: String): Map<String, Any?> {
        val normalized = sourceTag.lowercase(Locale.US)
        val details = LinkedHashMap<String, Any?>()
        when {
            normalized.startsWith("pdf") -> details["file_type"] = "pdf"
            normalized.startsWith("docx") -> details["file_type"] = "docx"
            normalized.startsWith("doc ") -> details["file_type"] = "doc"
            normalized.startsWith("pptx") -> details["file_type"] = "pptx"
            normalized.startsWith("ppt ") -> details["file_type"] = "ppt"
        }

        Regex("pdf page\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
            ?.let { details["page_index"] = it }
        Regex("pptx? slide\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
            ?.let { details["slide_index"] = it }
        Regex("docx header\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
            ?.let { details["header_index"] = it }
        Regex("docx footer\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
            ?.let { details["footer_index"] = it }
        Regex("docx paragraph\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
            ?.let { details["body_paragraph_index"] = it }
        Regex("docx table\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
            ?.let { details["body_table_index"] = it }
        return details
    }

    private fun logEmbeddedImageCandidateFound(
        image: EmbeddedImage,
        sourceLocation: String? = null,
        extraDetails: Map<String, Any?> = emptyMap(),
    ) {
        val details = LinkedHashMap<String, Any?>()
        details.putAll(sourceTagLogDetails(image.sourceTag))
        details["source_tag"] = image.sourceTag
        details["image_format"] = image.mimeType
        details["image_width"] = image.width
        details["image_height"] = image.height
        details["image_bytes"] = image.bytes.size
        if (!sourceLocation.isNullOrBlank()) {
            details["source_path"] = sourceLocation
        }
        details.putAll(extraDetails)
        logStage("embedded_image_candidate_found", details)
    }

    private fun logEmbeddedImageCandidateSkipped(
        sourceTag: String,
        reason: String,
        mimeType: String? = null,
        width: Int? = null,
        height: Int? = null,
        sourceLocation: String? = null,
        extraDetails: Map<String, Any?> = emptyMap(),
    ) {
        val details = LinkedHashMap<String, Any?>()
        details.putAll(sourceTagLogDetails(sourceTag))
        details["source_tag"] = sourceTag
        details["reason"] = reason
        if (!mimeType.isNullOrBlank()) {
            details["image_format"] = mimeType
        }
        if (width != null) {
            details["image_width"] = width
        }
        if (height != null) {
            details["image_height"] = height
        }
        if (!sourceLocation.isNullOrBlank()) {
            details["source_path"] = sourceLocation
        }
        details.putAll(extraDetails)
        logStage("embedded_image_candidate_skipped", details)
    }

    private val standaloneImageExtensions = setOf(
        "png",
        "jpg",
        "jpeg",
        "webp",
        "bmp",
        "gif",
        "tif",
        "tiff",
    )

    private val structuredDocumentExtensions = setOf(
        "pdf",
        "doc",
        "docx",
        "docm",
        "ppt",
        "pptx",
        "pptm",
    )

    private val structuredXmlDeclarationRegex = Regex(
        "<\\?(?:xml|mso-application)[\\s\\S]*?\\?>",
        RegexOption.IGNORE_CASE,
    )
    private val structuredXmlCommentRegex = Regex("<!--[\\s\\S]*?-->")
    private val structuredDoctypeRegex = Regex(
        "<!DOCTYPE[\\s\\S]*?>",
        RegexOption.IGNORE_CASE,
    )
    private val structuredCdataBoundaryRegex = Regex(
        "<!\\[CDATA\\[|\\]\\]>",
        RegexOption.IGNORE_CASE,
    )
    private val structuredSvgBlockRegex = Regex(
        "<svg\\b.*?</svg>",
        setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL),
    )
    private val structuredXmlTagRegex = Regex(
        "</?[A-Za-z_][\\w:.-]*(?:\\s[^<>]*)?>",
        RegexOption.IGNORE_CASE,
    )
    private val structuredResidualMarkupRegex = Regex(
        "<\\s*/?\\s*[A-Za-z_!?][^>]*>",
        RegexOption.IGNORE_CASE,
    )
    private val structuredAttributeRegex = Regex(
        "\\b(?:xmlns(?:\\:\\w+)?|viewBox|preserveAspectRatio|fill(?:-opacity|-rule)?|stroke(?:-width|-linecap|-linejoin|-miterlimit|-dasharray|-dashoffset|-opacity)?|transform|clip-path|xlink:href|font-family|font-size|font-weight|opacity|gradientUnits|gradientTransform|spreadMethod|marker-(?:start|mid|end)|patternUnits|patternTransform|baseProfile|version)\\s*=",
        RegexOption.IGNORE_CASE,
    )
    private val structuredCoordinateBlobRegex = Regex(
        "(?:[-+]?\\d*\\.?\\d+(?:e[-+]?\\d+)?[, ]+){6,}[-+]?\\d*\\.?\\d+(?:e[-+]?\\d+)?",
        RegexOption.IGNORE_CASE,
    )
    private val structuredNaturalWordRegex = Regex("\\b[A-Za-z]{2,}[A-Za-z0-9'/-]*\\b")
    private val structuredPackageMetadataRegex = Regex(
        "(?:\\[content_types\\]\\.xml|_rels/|docprops/|openxmlformats\\.org|officedocument/2006/relationships|word/media/|ppt/media/)",
        RegexOption.IGNORE_CASE,
    )
    private val structuredVectorOnlyRegex = Regex("^[MmLlHhVvCcSsQqTtAaZz0-9,\\.\\-\\s]+$")
    private val structuredVectorCommandRegex = Regex("[MmLlHhVvCcSsQqTtAaZz]")
    private val structuredDigitRegex = Regex("\\d")
    private val structuredXmlEntityRegex = Regex(
        "&(?:nbsp|amp|lt|gt|quot|apos);|&#x?[0-9A-Fa-f]+;",
        RegexOption.IGNORE_CASE,
    )
    private val structuredWhitespaceRegex = Regex("\\s+")

    private val ocrReadableCharRegex = Regex(
        "[A-Za-z0-9\\s\\.,;:!\\?\\-\\(\\)/\\[\\]\"'\\u2022\\u2013\\u2014=+%]",
    )

    private val ocrTokenRegex = Regex("\\b[A-Za-z][A-Za-z0-9]{1,}\\b")

    private val formulaSignalRegex = Regex(
        "(?:[=<>±∑√ΔμΩπ]|\\b[A-Za-z]\\s*=|\\b\\d+(?:\\.\\d+)?\\s*(?:mm|cm|m|km|mg|g|kg|ml|l|s|ms|h|hz|khz|mhz|v|a|w|j|n|pa|kpa|mpa|ohm|mol|°c|°f|k)\\b)",
        RegexOption.IGNORE_CASE,
    )

    private data class EmbeddedImage(
        val bytes: ByteArray,
        val mimeType: String,
        val width: Int,
        val height: Int,
        val sourceTag: String,
    )

    private data class EmbeddedImageBuildResult(
        val image: EmbeddedImage? = null,
        val reason: String? = null,
        val mimeType: String? = null,
        val width: Int? = null,
        val height: Int? = null,
        val sourceLocation: String? = null,
    )

    private enum class AddEmbeddedImageResult {
        ADDED,
        DUPLICATE,
        IMAGE_LIMIT_REACHED,
        TOTAL_BYTES_LIMIT_REACHED,
    }

    private data class OpenXmlRelationship(
        val id: String,
        val targetPath: String,
    )

    private data class OcrContext(
        val headingCandidates: List<String>,
        val headingTokens: Map<String, Set<String>>,
        val baseTokens: Set<String>,
        val normalizedBaseText: String,
    )

    private data class OcrQuality(
        val cleanedText: String,
        val score: Double,
        val useful: Boolean,
        val readableRatio: Double,
        val noiseRatio: Double,
        val brokenRatio: Double,
        val lineCoherence: Double,
        val wordCompleteness: Double,
        val confusionPenalty: Double,
        val headingMatchScore: Double,
        val contextHeading: String?,
        val formulaSensitive: Boolean,
        val rejectionReason: String?,
    )

    private data class OcrBlock(
        val sourceTag: String,
        val contextHeading: String?,
        val qualityScore: Double,
        val headingMatchScore: Double,
        val formulaSensitive: Boolean,
        val text: String,
    )

    private data class OcrExtractionResult(
        val blocks: List<OcrBlock>,
        val diagnostics: Map<String, Any?>,
    )

    private data class BaseTextExtractionResult(
        val text: String,
        val anchorLineIndexes: Map<String, Int> = emptyMap(),
    )

    fun extract(path: String, fileNameHint: String? = null): String {
        val detailed = extractDetailed(path, fileNameHint)
        return (detailed["text"] as? String).orEmpty()
    }

    fun extractDetailed(path: String, fileNameHint: String? = null): Map<String, Any?> {
        return try {
            val file = File(path)
            if (!file.exists() || !file.isFile) {
                return mapOf(
                    "text" to "",
                    "ocr_diagnostics" to mapOf(
                        "failure_reason" to "file_missing",
                        "stage_normal_text_extraction_used" to false,
                        "stage_embedded_image_extraction_used" to false,
                    ),
                )
            }

            val ext = resolveExtension(file, fileNameHint)
            logStage(
                "file_type_detected",
                mapOf(
                    "path" to file.absolutePath,
                    "ext" to ext,
                    "file_name_hint" to fileNameHint,
                ),
            )
            if ((ext == "pdf" || ext == "docx" || ext == "docm" || ext == "doc" || ext == "pptx" || ext == "pptm" || ext == "ppt") && file.length() > MAX_BINARY_DOC_BYTES) {
                return mapOf(
                    "text" to "",
                    "ocr_diagnostics" to mapOf(
                        "failure_reason" to "file_too_large",
                        "file_extension" to ext,
                        "stage_normal_text_extraction_used" to false,
                        "stage_embedded_image_extraction_used" to false,
                    ),
                )
            }
            val baseExtraction = when (ext) {
                "txt", "md" -> BaseTextExtractionResult(extractPlainText(file))
                "pdf" -> extractPdfBase(file)
                "docx" -> extractDocxBase(file)
                "docm" -> extractDocxBase(file)
                "doc" -> BaseTextExtractionResult(extractDoc(file))
                "pptx" -> extractPptxBase(file)
                "pptm" -> extractPptxBase(file)
                "ppt" -> BaseTextExtractionResult(extractPpt(file))
                in standaloneImageExtensions -> BaseTextExtractionResult("")
                else -> BaseTextExtractionResult(extractPlainText(file))
            }

            val sanitizedBaseText = baseExtraction.text.sanitize(ext)
            logStage(
                "normal_text_extraction_completed",
                mapOf(
                    "ext" to ext,
                    "digital_text_chars" to sanitizedBaseText.length,
                    "anchor_count" to baseExtraction.anchorLineIndexes.size,
                ),
            )
            val ocrResult = extractOcrBlocks(file, ext, sanitizedBaseText)
            logStage(
                "embedded_image_ocr_completed",
                mapOf(
                    "ext" to ext,
                    "images_total" to (ocrResult.diagnostics["images_total"] ?: 0),
                    "images_with_usable_ocr" to (ocrResult.diagnostics["images_with_usable_ocr"] ?: 0),
                    "pdf_pages_rendered_for_ocr" to (ocrResult.diagnostics["pdf_pages_rendered_for_ocr"] ?: 0),
                ),
            )
            val mergedText = mergeDigitalAndOcrText(
                sanitizedBaseText,
                ocrResult.blocks,
                baseExtraction.anchorLineIndexes,
            ).sanitize(ext)
            logStage(
                "merge_deduplication_completed",
                mapOf(
                    "ext" to ext,
                    "digital_text_chars" to sanitizedBaseText.length,
                    "ocr_blocks" to ocrResult.blocks.size,
                    "final_text_chars" to mergedText.length,
                ),
            )
            val diagnostics = LinkedHashMap<String, Any?>().apply {
                putAll(ocrResult.diagnostics)
                put("file_extension", ext)
                put("stage_normal_text_extraction_used", true)
                put(
                    "stage_embedded_image_extraction_used",
                    ext == "pdf" ||
                        ext == "doc" ||
                        ext == "docx" ||
                        ext == "docm" ||
                        ext == "ppt" ||
                        ext == "pptx" ||
                        ext == "pptm" ||
                        ext in standaloneImageExtensions,
                )
                put("stage_merge_digital_and_ocr", true)
                put("digital_text_chars", sanitizedBaseText.length)
                put("ocr_blocks_accepted", ocrResult.blocks.size)
                put("final_text_chars", mergedText.length)
            }
            if (mergedText.isBlank()) {
                val failureReason = when {
                    sanitizedBaseText.isBlank() && ocrResult.blocks.isEmpty() ->
                        "no_selectable_text_and_no_usable_ocr"
                    sanitizedBaseText.isBlank() ->
                        "merge_failure_after_ocr"
                    ocrResult.blocks.isEmpty() ->
                        "no_usable_ocr_blocks"
                    else ->
                        "merge_failure"
                }
                diagnostics["failure_reason"] = failureReason
                logStage(
                    "final_text_unavailable",
                    mapOf(
                        "ext" to ext,
                        "failure_reason" to failureReason,
                    ),
                )
            } else {
                logStage(
                    "final_text_ready",
                    mapOf(
                        "ext" to ext,
                        "final_text_chars" to mergedText.length,
                    ),
                )
            }
            mapOf(
                "text" to mergedText,
                "ocr_diagnostics" to diagnostics,
            )
        } catch (error: Throwable) {
            mapOf(
                "text" to "",
                "ocr_diagnostics" to mapOf(
                    "failure_reason" to "unexpected_extraction_exception",
                    "exception_class" to (error::class.java.simpleName ?: "Throwable"),
                    "exception_message" to (error.message ?: ""),
                    "stage_normal_text_extraction_used" to false,
                    "stage_embedded_image_extraction_used" to false,
                ),
            )
        }
    }

    fun extractImages(
        path: String,
        outputRootPath: String,
        sourceFileName: String? = null,
        fileNameHint: String? = null,
    ): List<Map<String, Any?>> {
        return try {
            val file = File(path)
            if (!file.exists() || !file.isFile) {
                return emptyList()
            }

            val ext = resolveExtension(file, fileNameHint)
            if ((ext == "pdf" || ext == "docx" || ext == "docm" || ext == "doc" || ext == "pptx" || ext == "pptm" || ext == "ppt") && file.length() > MAX_BINARY_DOC_BYTES) {
                return emptyList()
            }

            val images = when (ext) {
                "pdf" -> extractPdfImages(file)
                "docx", "docm" -> extractDocxImages(file)
                "doc" -> extractDocImages(file)
                "pptx", "pptm" -> extractPptxImages(file)
                "ppt" -> extractPptImages(file)
                in standaloneImageExtensions -> extractStandaloneImage(file, ext)
                else -> emptyList()
            }
            logStage(
                "embedded_image_enumeration_completed",
                mapOf(
                    "path" to file.absolutePath,
                    "ext" to ext,
                    "embedded_image_count_found" to images.size,
                ),
            )

            if (images.isEmpty()) {
                return emptyList()
            }

            val sourceLabel = sourceFileName?.trim().orEmpty().ifBlank {
                file.name
            }
            val outputDir = prepareOutputDirectory(
                outputRootPath = outputRootPath,
                sourceFileName = sourceLabel,
                sourcePath = file.absolutePath,
            )

            images.mapIndexed { index, image ->
                val extForImage = extensionForMimeType(image.mimeType)
                val imageFile = File(
                    outputDir,
                    "img_${(index + 1).toString().padStart(3, '0')}.$extForImage",
                )
                imageFile.writeBytes(image.bytes)
                mapOf(
                    "path" to imageFile.absolutePath,
                    "source_file_name" to sourceLabel,
                    "mime_type" to image.mimeType,
                    "width" to image.width,
                    "height" to image.height,
                    "ocr_source_tag" to image.sourceTag,
                )
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun extractStandaloneImage(file: File, ext: String): List<EmbeddedImage> {
        return try {
            val bytes = file.readBytes()
            val images = mutableListOf<EmbeddedImage>()
            appendEmbeddedImageCandidate(
                sink = images,
                data = bytes,
                preferredMimeType = mimeTypeForStandaloneExtension(ext),
                sourceTag = "standalone image: ${file.name}",
                sourceLocation = file.absolutePath,
            )
            images
        } catch (error: Throwable) {
            logStage(
                "standalone_image_enumeration_failed",
                mapOf(
                    "path" to file.absolutePath,
                    "ext" to ext,
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
            emptyList()
        }
    }

    private fun mimeTypeForStandaloneExtension(ext: String): String? {
        return when (ext.lowercase(Locale.US)) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "bmp" -> "image/bmp"
            "gif" -> "image/gif"
            "tif", "tiff" -> "image/tiff"
            else -> null
        }
    }

    private fun extractPdfImages(file: File): List<EmbeddedImage> {
        val images = mutableListOf<EmbeddedImage>()
        var rendererDescriptor: ParcelFileDescriptor? = null
        var renderer: PdfRenderer? = null

        try {
            try {
                rendererDescriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                renderer = PdfRenderer(rendererDescriptor)
            } catch (error: Throwable) {
                logStage(
                    "pdf_renderer_open_failed",
                    mapOf(
                        "path" to file.absolutePath,
                        "error" to (error.message ?: error::class.java.simpleName),
                    ),
                )
                renderer = null
                try {
                    rendererDescriptor?.close()
                } catch (_: Throwable) {
                    // Ignore descriptor close failures.
                }
                rendererDescriptor = null
            }

            try {
                PDDocument.load(file).use { document ->
                    val pageTextStripper = PDFTextStripper().apply {
                        sortByPosition = true
                        lineSeparator = "\n"
                        paragraphEnd = "\n\n"
                    }
                    val pages = document.pages
                    for ((pageIndex, page) in pages.withIndex()) {
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            break
                        }

                        val pageNumber = pageIndex + 1
                        val beforePageCount = images.size
                        collectPdfResourceImages(
                            resources = page.resources,
                            sink = images,
                            depth = 0,
                            sourcePrefix = "PDF page $pageNumber",
                        )
                        val embeddedPageImageCount = max(0, images.size - beforePageCount)
                        val hasEmbeddedPageImage = embeddedPageImageCount > 0

                        val pageText = extractSinglePdfPageText(document, pageTextStripper, pageNumber)
                        val pageHasMeaningfulDigitalText = pageHasMeaningfulDigitalText(pageText)
                        val normalizedPageTextLength = pageText
                            .replace(Regex("\\s+"), " ")
                            .trim()
                            .length
                        val shouldRenderPageForOcr = renderer != null && images.size < MAX_EMBEDDED_IMAGES
                        logStage(
                            "pdf_page_scan_completed",
                            mapOf(
                                "path" to file.absolutePath,
                                "page_index" to pageNumber,
                                "embedded_image_count_found" to embeddedPageImageCount,
                                "has_embedded_images" to hasEmbeddedPageImage,
                                "digital_text_chars" to normalizedPageTextLength,
                                "has_meaningful_digital_text" to pageHasMeaningfulDigitalText,
                                "page_render_requested" to shouldRenderPageForOcr,
                                "page_render_reason" to "always_render_page_for_mixed_content_ocr",
                            ),
                        )

                        if (shouldRenderPageForOcr) {
                            val renderedPage = renderPdfPageAsEmbeddedImage(
                                renderer = renderer,
                                pageIndex = pageIndex,
                                sourceTag = "PDF page $pageNumber rendered page",
                            )
                            if (renderedPage != null) {
                                when (addEmbeddedImage(images, renderedPage)) {
                                    AddEmbeddedImageResult.ADDED -> {
                                        logEmbeddedImageCandidateFound(
                                            renderedPage,
                                            extraDetails = mapOf(
                                                "source_path" to file.absolutePath,
                                                "launch_method" to "pdf_page_render",
                                            ),
                                        )
                                    }

                                    AddEmbeddedImageResult.DUPLICATE -> {
                                        logEmbeddedImageCandidateSkipped(
                                            sourceTag = renderedPage.sourceTag,
                                            reason = "duplicate_image_bytes",
                                            mimeType = renderedPage.mimeType,
                                            width = renderedPage.width,
                                            height = renderedPage.height,
                                            sourceLocation = file.absolutePath,
                                        )
                                    }

                                    AddEmbeddedImageResult.IMAGE_LIMIT_REACHED -> {
                                        logEmbeddedImageCandidateSkipped(
                                            sourceTag = renderedPage.sourceTag,
                                            reason = "embedded_image_count_limit_reached",
                                            mimeType = renderedPage.mimeType,
                                            width = renderedPage.width,
                                            height = renderedPage.height,
                                            sourceLocation = file.absolutePath,
                                        )
                                    }

                                    AddEmbeddedImageResult.TOTAL_BYTES_LIMIT_REACHED -> {
                                        logEmbeddedImageCandidateSkipped(
                                            sourceTag = renderedPage.sourceTag,
                                            reason = "embedded_image_total_bytes_limit_reached",
                                            mimeType = renderedPage.mimeType,
                                            width = renderedPage.width,
                                            height = renderedPage.height,
                                            sourceLocation = file.absolutePath,
                                        )
                                    }
                                }
                            } else {
                                logStage(
                                    "pdf_page_render_failed",
                                    mapOf(
                                        "path" to file.absolutePath,
                                        "page_index" to pageNumber,
                                        "reason" to "render_to_embedded_image_failed",
                                    ),
                                )
                            }
                        }
                    }
                }
            } catch (error: Throwable) {
                logStage(
                    "pdfbox_image_extraction_failed",
                    mapOf(
                        "path" to file.absolutePath,
                        "error" to (error.message ?: error::class.java.simpleName),
                    ),
                )
                if (renderer != null) {
                    val rendererPageCount = try {
                        renderer.pageCount
                    } catch (_: Throwable) {
                        0
                    }
                    for (pageIndex in 0 until rendererPageCount) {
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            break
                        }
                        val renderedPage = renderPdfPageAsEmbeddedImage(
                            renderer = renderer,
                            pageIndex = pageIndex,
                            sourceTag = "PDF page ${pageIndex + 1} rendered page",
                        )
                        if (renderedPage != null) {
                            when (addEmbeddedImage(images, renderedPage)) {
                                AddEmbeddedImageResult.ADDED -> {
                                    logEmbeddedImageCandidateFound(
                                        renderedPage,
                                        sourceLocation = file.absolutePath,
                                        extraDetails = mapOf(
                                            "launch_method" to "pdf_page_render_fallback",
                                        ),
                                    )
                                }

                                AddEmbeddedImageResult.DUPLICATE -> {
                                    logEmbeddedImageCandidateSkipped(
                                        sourceTag = renderedPage.sourceTag,
                                        reason = "duplicate_image_bytes",
                                        mimeType = renderedPage.mimeType,
                                        width = renderedPage.width,
                                        height = renderedPage.height,
                                        sourceLocation = file.absolutePath,
                                    )
                                }

                                AddEmbeddedImageResult.IMAGE_LIMIT_REACHED -> {
                                    logEmbeddedImageCandidateSkipped(
                                        sourceTag = renderedPage.sourceTag,
                                        reason = "embedded_image_count_limit_reached",
                                        mimeType = renderedPage.mimeType,
                                        width = renderedPage.width,
                                        height = renderedPage.height,
                                        sourceLocation = file.absolutePath,
                                    )
                                }

                                AddEmbeddedImageResult.TOTAL_BYTES_LIMIT_REACHED -> {
                                    logEmbeddedImageCandidateSkipped(
                                        sourceTag = renderedPage.sourceTag,
                                        reason = "embedded_image_total_bytes_limit_reached",
                                        mimeType = renderedPage.mimeType,
                                        width = renderedPage.width,
                                        height = renderedPage.height,
                                        sourceLocation = file.absolutePath,
                                    )
                                }
                            }
                        }
                    }
                    logStage(
                        "pdf_page_render_fallback_used",
                        mapOf(
                            "path" to file.absolutePath,
                            "rendered_pages" to images.count { image ->
                                image.sourceTag.contains("rendered page", ignoreCase = true)
                            },
                        ),
                    )
                }
            }

            logStage(
                "pdf_image_enumeration_completed",
                mapOf(
                    "path" to file.absolutePath,
                    "embedded_image_count_found" to images.size,
                    "rendered_pages" to images.count { image ->
                        image.sourceTag.contains("rendered page", ignoreCase = true)
                    },
                ),
            )
            return images
        } catch (error: Exception) {
            logStage(
                "pdf_image_enumeration_failed",
                mapOf(
                    "path" to file.absolutePath,
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
            return emptyList()
        } finally {
            try {
                renderer?.close()
            } catch (_: Throwable) {
                // Ignore renderer close failures.
            }
            try {
                rendererDescriptor?.close()
            } catch (_: Throwable) {
                // Ignore descriptor close failures.
            }
        }
    }

    private fun extractSinglePdfPageText(
        document: PDDocument,
        stripper: PDFTextStripper,
        pageNumber: Int,
    ): String {
        return try {
            stripper.startPage = pageNumber
            stripper.endPage = pageNumber
            stripper.getText(document).sanitize("pdf")
        } catch (_: Throwable) {
            ""
        }
    }

    private fun pageHasMeaningfulDigitalText(pageText: String): Boolean {
        val normalized = pageText.replace(Regex("\\s+"), " ").trim()
        if (normalized.length < 28) {
            return false
        }
        val tokenCount = tokenizeForOcr(normalized).size
        return tokenCount >= 4
    }

    private fun renderPdfPageAsEmbeddedImage(
        renderer: PdfRenderer,
        pageIndex: Int,
        sourceTag: String,
    ): EmbeddedImage? {
        return try {
            val page = renderer.openPage(pageIndex)
            try {
                val sourceWidth = max(1, page.width)
                val sourceHeight = max(1, page.height)
                val sourceLongSide = max(sourceWidth, sourceHeight)
                val targetLongSide = max(OCR_TARGET_LONG_SIDE, sourceLongSide)
                    .coerceAtMost(OCR_MAX_LONG_SIDE)
                    .coerceAtLeast(OCR_MIN_LONG_SIDE)
                val scale = targetLongSide.toDouble() / sourceLongSide.toDouble()
                val renderWidth = max(1, (sourceWidth * scale).toInt())
                val renderHeight = max(1, (sourceHeight * scale).toInt())

                val bitmap = Bitmap.createBitmap(renderWidth, renderHeight, Bitmap.Config.ARGB_8888)
                try {
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val bytes = bitmapToPng(bitmap) ?: return null
                    buildEmbeddedImage(
                        data = bytes,
                        preferredMimeType = "image/png",
                        sourceTag = sourceTag,
                    ).image
                } finally {
                    bitmap.recycle()
                }
            } finally {
                try {
                    page.close()
                } catch (_: Throwable) {
                    // Ignore page close failures.
                }
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun collectPdfResourceImages(
        resources: PDResources?,
        sink: MutableList<EmbeddedImage>,
        depth: Int,
        sourcePrefix: String,
    ) {
        if (resources == null) {
            logEmbeddedImageCandidateSkipped(
                sourceTag = "$sourcePrefix resources",
                reason = "pdf_resources_missing",
            )
            return
        }
        if (depth > MAX_PDF_RESOURCE_DEPTH) {
            logEmbeddedImageCandidateSkipped(
                sourceTag = "$sourcePrefix resources depth $depth",
                reason = "pdf_resource_depth_limit_reached",
                extraDetails = mapOf(
                    "max_depth" to MAX_PDF_RESOURCE_DEPTH,
                ),
            )
            return
        }
        if (sink.size >= MAX_EMBEDDED_IMAGES) {
            logEmbeddedImageCandidateSkipped(
                sourceTag = "$sourcePrefix resources",
                reason = "embedded_image_count_limit_reached",
                extraDetails = mapOf(
                    "max_images" to MAX_EMBEDDED_IMAGES,
                ),
            )
            return
        }

        val names: Iterable<COSName> = try {
            resources.xObjectNames
        } catch (error: Throwable) {
            logEmbeddedImageCandidateSkipped(
                sourceTag = "$sourcePrefix resources",
                reason = "pdf_xobject_names_unavailable",
                extraDetails = mapOf(
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
            return
        }

        for (name in names) {
            if (sink.size >= MAX_EMBEDDED_IMAGES) {
                break
            }

            val xObject = try {
                resources.getXObject(name)
            } catch (error: Throwable) {
                logEmbeddedImageCandidateSkipped(
                    sourceTag = "$sourcePrefix resource ${name.name}",
                    reason = "pdf_xobject_read_failed",
                    sourceLocation = name.name,
                    extraDetails = mapOf(
                        "error" to (error.message ?: error::class.java.simpleName),
                    ),
                )
                null
            } ?: continue

            when (xObject) {
                is PDImageXObject -> {
                    val bitmap = try {
                        xObject.image
                    } catch (error: Throwable) {
                        logEmbeddedImageCandidateSkipped(
                            sourceTag = "$sourcePrefix resource ${name.name}",
                            reason = "pdf_xobject_bitmap_decode_failed",
                            sourceLocation = name.name,
                            extraDetails = mapOf(
                                "error" to (error.message ?: error::class.java.simpleName),
                            ),
                        )
                        null
                    } ?: continue
                    try {
                        val bytes = bitmapToPng(bitmap)
                        if (bytes == null) {
                            logEmbeddedImageCandidateSkipped(
                                sourceTag = "$sourcePrefix resource ${name.name}",
                                reason = "pdf_xobject_bitmap_encode_failed",
                                sourceLocation = name.name,
                                width = bitmap.width,
                                height = bitmap.height,
                            )
                            continue
                        }
                        appendEmbeddedImageCandidate(
                            sink = sink,
                            data = bytes,
                            preferredMimeType = "image/png",
                            sourceTag = "$sourcePrefix image ${sink.size + 1}",
                            sourceLocation = name.name,
                        )
                    } finally {
                        bitmap.recycle()
                    }
                }

                is PDFormXObject -> collectPdfResourceImages(
                    xObject.resources,
                    sink,
                    depth = depth + 1,
                    sourcePrefix = "$sourcePrefix nested",
                )
            }
        }
    }

    private fun extractDocxImages(file: File): List<EmbeddedImage> {
        val images = mutableListOf<EmbeddedImage>()
        try {
            FileInputStream(file).use { input ->
                XWPFDocument(input).use { document ->
                    document.bodyElements.forEachIndexed { bodyIndex, element ->
                        when (element) {
                            is XWPFParagraph -> collectDocxRunImages(
                                sink = images,
                                runs = element.runs,
                                sourceTagPrefix = "DOCX paragraph ${bodyIndex + 1}",
                            )

                            is XWPFTable -> {
                                element.rows.forEachIndexed { rowIndex, row ->
                                    row.tableCells.forEachIndexed { cellIndex, cell ->
                                        cell.paragraphs.forEachIndexed { paragraphIndex, paragraph ->
                                            collectDocxRunImages(
                                                sink = images,
                                                runs = paragraph.runs,
                                                sourceTagPrefix =
                                                    "DOCX table ${bodyIndex + 1} row ${rowIndex + 1} cell ${cellIndex + 1} paragraph ${paragraphIndex + 1}",
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    document.headerList.forEachIndexed { headerIndex, header ->
                        header.paragraphs.forEachIndexed { paragraphIndex, paragraph ->
                            collectDocxRunImages(
                                sink = images,
                                runs = paragraph.runs,
                                sourceTagPrefix =
                                    "DOCX header ${headerIndex + 1} paragraph ${paragraphIndex + 1}",
                            )
                        }
                        header.tables.forEachIndexed { tableIndex, table ->
                            collectDocxTableImages(
                                sink = images,
                                table = table,
                                sourceTagPrefix = "DOCX header ${headerIndex + 1} table ${tableIndex + 1}",
                            )
                        }
                    }

                    document.footerList.forEachIndexed { footerIndex, footer ->
                        footer.paragraphs.forEachIndexed { paragraphIndex, paragraph ->
                            collectDocxRunImages(
                                sink = images,
                                runs = paragraph.runs,
                                sourceTagPrefix =
                                    "DOCX footer ${footerIndex + 1} paragraph ${paragraphIndex + 1}",
                            )
                        }
                        footer.tables.forEachIndexed { tableIndex, table ->
                            collectDocxTableImages(
                                sink = images,
                                table = table,
                                sourceTagPrefix = "DOCX footer ${footerIndex + 1} table ${tableIndex + 1}",
                            )
                        }
                    }

                    document.allPictures.forEach { picture ->
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            return@forEach
                        }
                        appendEmbeddedImageCandidate(
                            sink = images,
                            data = picture.data,
                            preferredMimeType = mimeTypeForFileName(picture.packagePart?.partName?.name)
                                ?: mimeTypeForFileName(picture.suggestFileExtension()),
                            sourceTag = "DOCX trailing image ${images.size + 1}",
                            sourceLocation = picture.packagePart?.partName?.name
                                ?: picture.suggestFileExtension(),
                        )
                    }
                }
            }
        } catch (error: Exception) {
            logStage(
                "docx_poi_image_enumeration_failed",
                mapOf(
                    "path" to file.absolutePath,
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
        }

        collectOpenXmlMediaImages(
            file = file,
            mediaPrefix = "word/media/",
            sourceTagPrefix = "DOCX media",
            sourceTagHints = buildDocxMediaSourceTagHints(file),
            sink = images,
        )
        logStage(
            "docx_image_enumeration_completed",
            mapOf(
                "path" to file.absolutePath,
                "embedded_image_count_found" to images.size,
            ),
        )
        return images
    }

    private fun extractDocImages(file: File): List<EmbeddedImage> {
        return try {
            FileInputStream(file).use { input ->
                HWPFDocument(input).use { document ->
                    val images = mutableListOf<EmbeddedImage>()
                    val pictures = document.picturesTable?.allPictures ?: emptyList()
                    pictures.forEach { picture ->
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            return@forEach
                        }
                        val data = try {
                            picture.content
                        } catch (_: Throwable) {
                            null
                        }
                        appendEmbeddedImageCandidate(
                            sink = images,
                            data = data,
                            preferredMimeType = mimeTypeForFileName(picture.suggestFileExtension()),
                            sourceTag = "DOC image ${images.size + 1}",
                            sourceLocation = picture.suggestFileExtension(),
                        )
                    }
                    images
                }
            }
        } catch (error: Exception) {
            logStage(
                "doc_image_enumeration_failed",
                mapOf(
                    "path" to file.absolutePath,
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
            emptyList()
        }
    }

    private fun extractPptxImages(file: File): List<EmbeddedImage> {
        val images = mutableListOf<EmbeddedImage>()
        try {
            FileInputStream(file).use { input ->
                XMLSlideShow(input).use { slideshow ->
                    slideshow.slides.forEachIndexed { slideIndex, slide ->
                        collectPptxShapeImages(
                            sink = images,
                            shapes = slide.shapes,
                            sourcePrefix = "PPTX slide ${slideIndex + 1}",
                        )
                    }

                    slideshow.pictureData.forEach { picture ->
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            return@forEach
                        }
                        appendEmbeddedImageCandidate(
                            sink = images,
                            data = picture.data,
                            preferredMimeType = mimeTypeForFileName(picture.suggestFileExtension())
                                ?: picture.contentType,
                            sourceTag = "PPTX trailing image ${images.size + 1}",
                            sourceLocation = picture.suggestFileExtension() ?: picture.contentType,
                        )
                    }
                }
            }
        } catch (error: Exception) {
            logStage(
                "pptx_poi_image_enumeration_failed",
                mapOf(
                    "path" to file.absolutePath,
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
        }

        collectOpenXmlMediaImages(
            file = file,
            mediaPrefix = "ppt/media/",
            sourceTagPrefix = "PPTX media",
            sourceTagHints = buildPptxMediaSourceTagHints(file),
            sink = images,
        )
        logStage(
            "pptx_image_enumeration_completed",
            mapOf(
                "path" to file.absolutePath,
                "embedded_image_count_found" to images.size,
            ),
        )
        return images
    }

    private fun extractPptImages(file: File): List<EmbeddedImage> {
        return try {
            FileInputStream(file).use { input ->
                HSLFSlideShow(input).use { slideshow ->
                    val images = mutableListOf<EmbeddedImage>()
                    slideshow.slides.forEachIndexed { slideIndex, slide ->
                        collectPptShapeImages(
                            sink = images,
                            shapes = slide.shapes,
                            sourcePrefix = "PPT slide ${slideIndex + 1}",
                        )
                    }

                    slideshow.pictureData.forEach { picture ->
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            return@forEach
                        }
                        val data = try {
                            picture.rawData
                        } catch (_: Throwable) {
                            null
                        } ?: try {
                            picture.data
                        } catch (_: Throwable) {
                            null
                        }
                        appendEmbeddedImageCandidate(
                            sink = images,
                            data = data,
                            preferredMimeType = picture.contentType,
                            sourceTag = "PPT trailing image ${images.size + 1}",
                            sourceLocation = picture.contentType,
                        )
                    }

                    images
                }
            }
        } catch (error: Exception) {
            logStage(
                "ppt_image_enumeration_failed",
                mapOf(
                    "path" to file.absolutePath,
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
            emptyList()
        }
    }

    private fun collectDocxRunImages(
        sink: MutableList<EmbeddedImage>,
        runs: List<XWPFRun>,
        sourceTagPrefix: String,
    ) {
        runs.forEachIndexed { runIndex, run ->
            if (sink.size >= MAX_EMBEDDED_IMAGES) {
                return
            }
            val pictures = run.embeddedPictures
            pictures.forEachIndexed { pictureIndex, picture ->
                if (sink.size >= MAX_EMBEDDED_IMAGES) {
                    return@forEachIndexed
                }
                appendEmbeddedImageCandidate(
                    sink = sink,
                    data = picture.pictureData?.data,
                    preferredMimeType = picture.pictureData?.packagePart?.contentType
                        ?: mimeTypeForFileName(picture.pictureData?.packagePart?.partName?.name)
                        ?: mimeTypeForFileName(picture.pictureData?.suggestFileExtension()),
                    sourceTag = "$sourceTagPrefix run ${runIndex + 1} image ${pictureIndex + 1}",
                    sourceLocation = picture.pictureData?.packagePart?.partName?.name
                        ?: picture.pictureData?.suggestFileExtension(),
                )
            }
        }
    }

    private fun collectDocxTableImages(
        sink: MutableList<EmbeddedImage>,
        table: XWPFTable,
        sourceTagPrefix: String,
    ) {
        table.rows.forEachIndexed { rowIndex, row ->
            row.tableCells.forEachIndexed { cellIndex, cell ->
                cell.paragraphs.forEachIndexed { paragraphIndex, paragraph ->
                    collectDocxRunImages(
                        sink = sink,
                        runs = paragraph.runs,
                        sourceTagPrefix =
                            "$sourceTagPrefix row ${rowIndex + 1} cell ${cellIndex + 1} paragraph ${paragraphIndex + 1}",
                    )
                }
            }
        }
    }

    private fun collectPptxShapeImages(
        sink: MutableList<EmbeddedImage>,
        shapes: List<XSLFShape>,
        sourcePrefix: String,
    ) {
        for ((shapeIndex, shape) in shapes.withIndex()) {
            if (sink.size >= MAX_EMBEDDED_IMAGES) {
                return
            }
            when (shape) {
                is XSLFPictureShape -> {
                    appendEmbeddedImageCandidate(
                        sink = sink,
                        data = shape.pictureData?.data,
                        preferredMimeType = shape.pictureData?.contentType
                            ?: mimeTypeForFileName(shape.pictureData?.suggestFileExtension()),
                        sourceTag = "$sourcePrefix image ${shapeIndex + 1}",
                        sourceLocation = shape.pictureData?.suggestFileExtension()
                            ?: shape.pictureData?.contentType,
                    )
                }

                is XSLFGroupShape -> collectPptxShapeImages(
                    sink = sink,
                    shapes = shape.shapes,
                    sourcePrefix = "$sourcePrefix group ${shapeIndex + 1}",
                )
            }
        }
    }

    private fun collectPptShapeImages(
        sink: MutableList<EmbeddedImage>,
        shapes: List<HSLFShape>,
        sourcePrefix: String,
    ) {
        for ((shapeIndex, shape) in shapes.withIndex()) {
            if (sink.size >= MAX_EMBEDDED_IMAGES) {
                return
            }
            when (shape) {
                is HSLFPictureShape -> {
                    val data = try {
                        shape.pictureData?.rawData
                    } catch (_: Throwable) {
                        null
                    } ?: try {
                        shape.pictureData?.data
                    } catch (_: Throwable) {
                        null
                    }
                    appendEmbeddedImageCandidate(
                        sink = sink,
                        data = data,
                        preferredMimeType = shape.pictureData?.contentType,
                        sourceTag = "$sourcePrefix image ${shapeIndex + 1}",
                        sourceLocation = shape.pictureData?.contentType,
                    )
                }

                is HSLFGroupShape -> collectPptShapeImages(
                    sink = sink,
                    shapes = shape.shapes,
                    sourcePrefix = "$sourcePrefix group ${shapeIndex + 1}",
                )
            }
        }
    }

    private fun buildDocxMediaSourceTagHints(file: File): Map<String, String> {
        return try {
            ZipFile(file).use { zip ->
                val hints = LinkedHashMap<String, String>()
                val seedParts = LinkedHashSet<String>().apply {
                    add("word/document.xml")
                    add("word/footnotes.xml")
                    add("word/endnotes.xml")
                    add("word/comments.xml")
                }
                zip.entries()
                    .asSequence()
                    .filter { entry ->
                        !entry.isDirectory &&
                            entry.name.replace('\\', '/')
                                .matches(Regex("word/(header|footer)\\d+\\.xml", RegexOption.IGNORE_CASE))
                    }
                    .sortedBy { entry -> entry.name.lowercase(Locale.US) }
                    .forEach { entry ->
                        seedParts.add(entry.name.replace('\\', '/'))
                    }

                val visited = LinkedHashSet<String>()
                seedParts.forEach { partPath ->
                    collectDocxPartMediaHintsRecursively(
                        zip = zip,
                        partPath = partPath,
                        hints = hints,
                        visited = visited,
                        depth = 0,
                    )
                }
                hints
            }
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    private fun collectDocxPartMediaHintsRecursively(
        zip: ZipFile,
        partPath: String,
        hints: MutableMap<String, String>,
        visited: MutableSet<String>,
        depth: Int,
    ) {
        val normalizedPartPath = partPath.replace('\\', '/').lowercase(Locale.US)
        if (depth > MAX_OPEN_XML_RELATIONSHIP_DEPTH || !visited.add(normalizedPartPath)) {
            return
        }

        val prefixes = docxMediaPrefixesForPart(normalizedPartPath)
        if (prefixes != null) {
            hints.putAll(
                collectDocxPartMediaHints(
                    zip = zip,
                    partPath = normalizedPartPath,
                    relsPath = openXmlRelsPathForPart(normalizedPartPath),
                    paragraphPrefix = prefixes.first,
                    tablePrefix = prefixes.second,
                ),
            )
        }

        readOpenXmlRelationships(
            zip = zip,
            relsPath = openXmlRelsPathForPart(normalizedPartPath),
            basePartPath = normalizedPartPath,
        ).forEach { relationship ->
            val targetPath = relationship.targetPath
            if (targetPath.startsWith("word/") && targetPath.endsWith(".xml")) {
                collectDocxPartMediaHintsRecursively(
                    zip = zip,
                    partPath = targetPath,
                    hints = hints,
                    visited = visited,
                    depth = depth + 1,
                )
            }
        }
    }

    private fun docxMediaPrefixesForPart(partPath: String): Pair<String, String>? {
        val normalized = partPath.replace('\\', '/').lowercase(Locale.US)
        return when {
            normalized == "word/document.xml" -> "DOCX paragraph" to "DOCX table"
            normalized == "word/footnotes.xml" ->
                "DOCX footnote paragraph" to "DOCX footnote table"
            normalized == "word/endnotes.xml" ->
                "DOCX endnote paragraph" to "DOCX endnote table"
            normalized == "word/comments.xml" ->
                "DOCX comment paragraph" to "DOCX comment table"
            normalized.matches(Regex("word/header(\\d+)\\.xml", RegexOption.IGNORE_CASE)) -> {
                val index = Regex("word/header(\\d+)\\.xml", RegexOption.IGNORE_CASE)
                    .find(normalized)
                    ?.groupValues
                    ?.getOrNull(1)
                    ?.toIntOrNull() ?: 1
                "DOCX header $index paragraph" to "DOCX header $index table"
            }

            normalized.matches(Regex("word/footer(\\d+)\\.xml", RegexOption.IGNORE_CASE)) -> {
                val index = Regex("word/footer(\\d+)\\.xml", RegexOption.IGNORE_CASE)
                    .find(normalized)
                    ?.groupValues
                    ?.getOrNull(1)
                    ?.toIntOrNull() ?: 1
                "DOCX footer $index paragraph" to "DOCX footer $index table"
            }

            normalized.startsWith("word/") && normalized.endsWith(".xml") -> {
                val partLabel = normalized
                    .substringAfterLast('/')
                    .substringBeforeLast('.')
                    .replace(Regex("[^a-z0-9]+"), " ")
                    .trim()
                    .ifBlank { "part" }
                "DOCX $partLabel paragraph" to "DOCX $partLabel table"
            }

            else -> null
        }
    }

    private fun collectDocxPartMediaHints(
        zip: ZipFile,
        partPath: String,
        relsPath: String,
        paragraphPrefix: String,
        tablePrefix: String,
    ): Map<String, String> {
        val xml = readZipText(zip, partPath) ?: return emptyMap()
        val relationships = readOpenXmlRelationshipTargets(zip, relsPath, partPath)
        if (relationships.isEmpty()) {
            return emptyMap()
        }

        val hints = LinkedHashMap<String, String>()
        val tagPattern = Regex(
            """<w:p\b|<w:tbl\b|</w:tbl>|(?:r:(?:embed|id|link)|o:relid)\s*=\s*(["'])([^"']+)\1""",
            RegexOption.IGNORE_CASE,
        )
        var bodyElementIndex = 0
        var currentContainer = "paragraph"
        var currentImageIndex = 0
        var tableDepth = 0

        tagPattern.findAll(xml).forEach { match ->
            val token = match.value.lowercase(Locale.US)
            when {
                token.startsWith("</w:tbl") -> {
                    tableDepth = max(0, tableDepth - 1)
                    if (tableDepth == 0) {
                        currentContainer = "paragraph"
                    }
                }

                token.startsWith("<w:p") -> {
                    if (tableDepth > 0) {
                        currentContainer = "table"
                    } else {
                        bodyElementIndex += 1
                        currentContainer = "paragraph"
                        currentImageIndex = 0
                    }
                }

                token.startsWith("<w:tbl") -> {
                    if (tableDepth == 0) {
                        bodyElementIndex += 1
                        currentImageIndex = 0
                    }
                    currentContainer = "table"
                    tableDepth += 1
                }

                else -> {
                    val relId = match.groupValues.getOrNull(2)?.trim().orEmpty()
                    if (relId.isBlank()) {
                        return@forEach
                    }
                    val target = relationships[relId]?.lowercase(Locale.US) ?: return@forEach
                    if (!target.contains("/media/")) {
                        return@forEach
                    }
                    currentImageIndex += 1
                    val elementIndex = if (bodyElementIndex > 0) bodyElementIndex else 1
                    val prefix = if (currentContainer == "table" && bodyElementIndex > 0) {
                        tablePrefix
                    } else {
                        paragraphPrefix
                    }
                    hints.putIfAbsent(
                        target,
                        "$prefix $elementIndex image $currentImageIndex",
                    )
                }
            }
        }

        return hints
    }

    private fun buildPptxMediaSourceTagHints(file: File): Map<String, String> {
        return try {
            ZipFile(file).use { zip ->
                val hints = LinkedHashMap<String, String>()
                zip.entries()
                    .asSequence()
                    .filter { entry ->
                        !entry.isDirectory &&
                            entry.name.replace('\\', '/')
                                .matches(Regex("ppt/slides/slide\\d+\\.xml", RegexOption.IGNORE_CASE))
                    }
                    .sortedBy { entry ->
                        Regex("slide(\\d+)\\.xml", RegexOption.IGNORE_CASE)
                            .find(entry.name)
                            ?.groupValues
                            ?.getOrNull(1)
                            ?.toIntOrNull() ?: Int.MAX_VALUE
                    }
                    .forEach { entry ->
                        val normalizedPart = entry.name.replace('\\', '/')
                        val slideNumber = Regex("slide(\\d+)\\.xml", RegexOption.IGNORE_CASE)
                            .find(normalizedPart)
                            ?.groupValues
                            ?.getOrNull(1)
                            ?.toIntOrNull() ?: return@forEach
                        collectPptxPartMediaHintsRecursively(
                            zip = zip,
                            partPath = normalizedPart,
                            slideNumber = slideNumber,
                            hints = hints,
                            visited = LinkedHashSet(),
                            depth = 0,
                        )
                    }
                hints
            }
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    private fun collectPptxPartMediaHintsRecursively(
        zip: ZipFile,
        partPath: String,
        slideNumber: Int,
        hints: MutableMap<String, String>,
        visited: MutableSet<String>,
        depth: Int,
    ) {
        if (depth > MAX_OPEN_XML_RELATIONSHIP_DEPTH || !visited.add(partPath.lowercase(Locale.US))) {
            return
        }

        val relsPath = openXmlRelsPathForPart(partPath)
        val relationships = readOpenXmlRelationships(zip, relsPath, partPath)
        if (relationships.isEmpty()) {
            return
        }

        val prefix = pptxMediaPrefixForPart(partPath, slideNumber)
        val xml = readZipText(zip, partPath)
        if (!xml.isNullOrBlank()) {
            collectOpenXmlImageReferenceHints(
                xml = xml,
                relationships = relationships.associate { relation -> relation.id to relation.targetPath },
                prefix = prefix,
            ).forEach { (target, sourceTag) ->
                hints.putIfAbsent(target, sourceTag)
            }
        }

        relationships.forEach { relationship ->
            val targetPath = relationship.targetPath
            if (targetPath.startsWith("ppt/") && targetPath.endsWith(".xml")) {
                collectPptxPartMediaHintsRecursively(
                    zip = zip,
                    partPath = targetPath,
                    slideNumber = slideNumber,
                    hints = hints,
                    visited = visited,
                    depth = depth + 1,
                )
            }
        }
    }

    private fun collectOpenXmlImageReferenceHints(
        xml: String,
        relationships: Map<String, String>,
        prefix: String,
    ): Map<String, String> {
        val hints = LinkedHashMap<String, String>()
        var imageIndex = 0
        Regex(
            """(?:r:(?:embed|id|link)|o:relid)\s*=\s*(["'])([^"']+)\1""",
            RegexOption.IGNORE_CASE,
        )
            .findAll(xml)
            .forEach { match ->
                val relId = match.groupValues.getOrNull(2)?.trim().orEmpty()
                if (relId.isBlank()) {
                    return@forEach
                }
                val target = relationships[relId]?.lowercase(Locale.US) ?: return@forEach
                if (!target.contains("/media/")) {
                    return@forEach
                }
                imageIndex += 1
                hints.putIfAbsent(target, "$prefix $imageIndex")
            }
        return hints
    }

    private fun pptxMediaPrefixForPart(partPath: String, slideNumber: Int): String {
        val normalized = partPath.lowercase(Locale.US)
        return when {
            normalized.matches(Regex("ppt/slides/slide\\d+\\.xml")) ->
                "PPTX slide $slideNumber image"
            normalized.matches(Regex("ppt/slidelayouts/slidelayout\\d+\\.xml")) ->
                "PPTX slide $slideNumber layout image"
            normalized.matches(Regex("ppt/slidemasters/slidemaster\\d+\\.xml")) ->
                "PPTX slide $slideNumber master image"
            normalized.matches(Regex("ppt/notesslides/notesslide\\d+\\.xml")) ->
                "PPTX slide $slideNumber notes image"
            else -> "PPTX slide $slideNumber related image"
        }
    }

    private fun openXmlRelsPathForPart(partPath: String): String {
        val normalizedPart = partPath.replace('\\', '/')
        val directory = normalizedPart.substringBeforeLast('/', "")
        val name = normalizedPart.substringAfterLast('/')
        return if (directory.isBlank()) {
            "_rels/$name.rels"
        } else {
            "$directory/_rels/$name.rels"
        }
    }

    private fun readOpenXmlRelationshipTargets(
        zip: ZipFile,
        relsPath: String,
        basePartPath: String,
    ): Map<String, String> {
        return readOpenXmlRelationships(zip, relsPath, basePartPath)
            .associate { relationship -> relationship.id to relationship.targetPath }
    }

    private fun readOpenXmlRelationships(
        zip: ZipFile,
        relsPath: String,
        basePartPath: String,
    ): List<OpenXmlRelationship> {
        val xml = readZipText(zip, relsPath) ?: return emptyList()
        val targets = mutableListOf<OpenXmlRelationship>()
        val relationshipTagPattern = Regex(
            """<Relationship\b[^>]*>""",
            RegexOption.IGNORE_CASE,
        )
        val idPattern = Regex(
            """\bId\s*=\s*(["'])([^"']+)\1""",
            RegexOption.IGNORE_CASE,
        )
        val targetPattern = Regex(
            """\bTarget\s*=\s*(["'])([^"']+)\1""",
            RegexOption.IGNORE_CASE,
        )

        relationshipTagPattern.findAll(xml).forEach { match ->
            val tag = match.value
            val relId = idPattern.find(tag)?.groupValues?.getOrNull(2)?.trim().orEmpty()
            val target = targetPattern.find(tag)?.groupValues?.getOrNull(2)?.trim().orEmpty()
            if (relId.isBlank() || target.isBlank()) {
                return@forEach
            }
            if (target.startsWith("http://", ignoreCase = true) ||
                target.startsWith("https://", ignoreCase = true)
            ) {
                return@forEach
            }
            resolveOpenXmlTargetPath(basePartPath, target)?.let { resolved ->
                targets.add(OpenXmlRelationship(relId, resolved))
            }
        }

        return targets
    }

    private fun readZipText(zip: ZipFile, entryPath: String): String? {
        return try {
            val entry = findZipEntry(zip, entryPath) ?: return null
            zip.getInputStream(entry).use { input ->
                input.readBytes().toString(Charsets.UTF_8)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun findZipEntry(zip: ZipFile, entryPath: String): java.util.zip.ZipEntry? {
        val direct = zip.getEntry(entryPath)
        if (direct != null) {
            return direct
        }
        val normalizedTarget = entryPath.replace('\\', '/').lowercase(Locale.US)
        return zip.entries()
            .asSequence()
            .firstOrNull { entry ->
                entry.name.replace('\\', '/').lowercase(Locale.US) == normalizedTarget
            }
    }

    private fun resolveOpenXmlTargetPath(
        basePartPath: String,
        target: String,
    ): String? {
        val normalizedTarget = target.replace('\\', '/').trim()
        if (normalizedTarget.isEmpty()) {
            return null
        }
        if (normalizedTarget.startsWith("/")) {
            return normalizedTarget.removePrefix("/").lowercase(Locale.US)
        }

        val baseSegments = basePartPath
            .replace('\\', '/')
            .substringBeforeLast('/', "")
            .split('/')
            .filter { it.isNotBlank() }
            .toMutableList()
        normalizedTarget.split('/').forEach { segment ->
            when (segment) {
                "", "." -> Unit
                ".." -> if (baseSegments.isNotEmpty()) {
                    baseSegments.removeAt(baseSegments.lastIndex)
                }

                else -> baseSegments.add(segment)
            }
        }
        return baseSegments.joinToString("/").lowercase(Locale.US)
    }

    private fun collectOpenXmlMediaImages(
        file: File,
        mediaPrefix: String,
        sourceTagPrefix: String,
        sourceTagHints: Map<String, String> = emptyMap(),
        sink: MutableList<EmbeddedImage>,
    ) {
        if (sink.size >= MAX_EMBEDDED_IMAGES) {
            return
        }
        val normalizedPrefix = mediaPrefix.lowercase(Locale.US)
        try {
            ZipFile(file).use { zip ->
                val mediaEntries = zip.entries()
                    .asSequence()
                    .filter { entry ->
                        !entry.isDirectory &&
                            entry.name.replace('\\', '/').lowercase(Locale.US)
                                .startsWith(normalizedPrefix)
                    }
                    .sortedBy { entry -> entry.name.lowercase(Locale.US) }
                    .toList()

                for ((index, entry) in mediaEntries.withIndex()) {
                    if (sink.size >= MAX_EMBEDDED_IMAGES) {
                        break
                    }
                    val data = try {
                        zip.getInputStream(entry).use { input -> input.readBytes() }
                    } catch (error: Throwable) {
                        logEmbeddedImageCandidateSkipped(
                            sourceTag = sourceTagHints[entry.name.replace('\\', '/').lowercase(Locale.US)]
                                ?: "$sourceTagPrefix ${entry.name.substringAfterLast('/')}",
                            reason = "zip_media_entry_read_failed",
                            sourceLocation = entry.name.replace('\\', '/'),
                            extraDetails = mapOf(
                                "error" to (error.message ?: error::class.java.simpleName),
                            ),
                        )
                        null
                    } ?: continue

                    val fileName = entry.name
                        .replace('\\', '/')
                        .substringAfterLast('/')
                        .ifBlank { "image_${index + 1}" }
                    val normalizedEntryName = entry.name
                        .replace('\\', '/')
                        .lowercase(Locale.US)
                    appendEmbeddedImageCandidate(
                        sink = sink,
                        data = data,
                        preferredMimeType = mimeTypeForFileName(fileName),
                        sourceTag = sourceTagHints[normalizedEntryName] ?: "$sourceTagPrefix $fileName",
                        sourceLocation = normalizedEntryName,
                    )
                }
            }
        } catch (error: Throwable) {
            logStage(
                "open_xml_media_enumeration_failed",
                mapOf(
                    "path" to file.absolutePath,
                    "media_prefix" to mediaPrefix,
                    "error" to (error.message ?: error::class.java.simpleName),
                ),
            )
        }
    }

    private fun bitmapToPng(bitmap: Bitmap): ByteArray? {
        return try {
            ByteArrayOutputStream().use { out ->
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) {
                    return null
                }
                out.toByteArray()
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun mimeTypeForFileName(fileName: String?): String? {
        val extension = fileName
            ?.replace('\\', '/')
            ?.substringAfterLast('.', "")
            ?.lowercase(Locale.US)
            .orEmpty()
        if (extension.isBlank()) {
            return null
        }
        return when (extension) {
            "jpg", "jpeg", "jpe", "jfif" -> "image/jpeg"
            "png" -> "image/png"
            "gif" -> "image/gif"
            "bmp", "dib" -> "image/bmp"
            "webp" -> "image/webp"
            "tif", "tiff" -> "image/tiff"
            "svg", "svgz" -> "image/svg+xml"
            "wmf" -> "image/wmf"
            "emf" -> "image/emf"
            else -> null
        }
    }

    private fun appendEmbeddedImageCandidate(
        sink: MutableList<EmbeddedImage>,
        data: ByteArray?,
        sourceTag: String,
        preferredMimeType: String? = null,
        sourceLocation: String? = null,
        extraDetails: Map<String, Any?> = emptyMap(),
    ): Boolean {
        if (data == null) {
            logEmbeddedImageCandidateSkipped(
                sourceTag = sourceTag,
                reason = "missing_image_bytes",
                sourceLocation = sourceLocation,
                extraDetails = extraDetails,
            )
            return false
        }

        val result = buildEmbeddedImage(
            data = data,
            preferredMimeType = preferredMimeType,
            sourceTag = sourceTag,
            sourceLocation = sourceLocation,
        )
        val image = result.image
        if (image == null) {
            logEmbeddedImageCandidateSkipped(
                sourceTag = sourceTag,
                reason = result.reason ?: "embedded_image_build_failed",
                mimeType = result.mimeType,
                width = result.width,
                height = result.height,
                sourceLocation = result.sourceLocation ?: sourceLocation,
                extraDetails = extraDetails,
            )
            return false
        }

        return when (addEmbeddedImage(sink, image)) {
            AddEmbeddedImageResult.ADDED -> {
                logEmbeddedImageCandidateFound(
                    image = image,
                    sourceLocation = result.sourceLocation ?: sourceLocation,
                    extraDetails = extraDetails,
                )
                true
            }

            AddEmbeddedImageResult.DUPLICATE -> {
                logEmbeddedImageCandidateSkipped(
                    sourceTag = image.sourceTag,
                    reason = "duplicate_image_bytes",
                    mimeType = image.mimeType,
                    width = image.width,
                    height = image.height,
                    sourceLocation = result.sourceLocation ?: sourceLocation,
                    extraDetails = extraDetails,
                )
                false
            }

            AddEmbeddedImageResult.IMAGE_LIMIT_REACHED -> {
                logEmbeddedImageCandidateSkipped(
                    sourceTag = image.sourceTag,
                    reason = "embedded_image_count_limit_reached",
                    mimeType = image.mimeType,
                    width = image.width,
                    height = image.height,
                    sourceLocation = result.sourceLocation ?: sourceLocation,
                    extraDetails = extraDetails,
                )
                false
            }

            AddEmbeddedImageResult.TOTAL_BYTES_LIMIT_REACHED -> {
                logEmbeddedImageCandidateSkipped(
                    sourceTag = image.sourceTag,
                    reason = "embedded_image_total_bytes_limit_reached",
                    mimeType = image.mimeType,
                    width = image.width,
                    height = image.height,
                    sourceLocation = result.sourceLocation ?: sourceLocation,
                    extraDetails = extraDetails,
                )
                false
            }
        }
    }

    private fun buildEmbeddedImage(
        data: ByteArray,
        preferredMimeType: String? = null,
        sourceTag: String,
        sourceLocation: String? = null,
    ): EmbeddedImageBuildResult {
        if (data.isEmpty()) {
            return EmbeddedImageBuildResult(
                reason = "empty_image_bytes",
                sourceLocation = sourceLocation,
            )
        }

        val detectedMimeType = normalizeMimeType(preferredMimeType)
            ?: mimeTypeForFileName(sourceLocation)
            ?: detectMimeType(data)
        if (detectedMimeType == null) {
            return EmbeddedImageBuildResult(
                reason = "mime_type_unknown",
                sourceLocation = sourceLocation,
            )
        }

        var normalizedBytes = data
        var normalizedMimeType = detectedMimeType
        if (detectedMimeType == "image/svg+xml") {
            val rasterized = rasterizeSvgToPng(data)
            if (rasterized == null) {
                return EmbeddedImageBuildResult(
                    reason = "svg_rasterization_failed",
                    mimeType = detectedMimeType,
                    sourceLocation = sourceLocation,
                )
            }
            normalizedBytes = rasterized
            normalizedMimeType = "image/png"
        } else if (detectedMimeType == "image/emf" || detectedMimeType == "image/wmf") {
            val rasterized = rasterizeMetafileVectorToPng(data)
            if (rasterized == null) {
                return EmbeddedImageBuildResult(
                    reason = "unsupported_vector_format_rasterization_failed",
                    mimeType = detectedMimeType,
                    sourceLocation = sourceLocation,
                )
            }
            normalizedBytes = rasterized
            normalizedMimeType = "image/png"
        }

        if (normalizedBytes.size > MAX_EMBEDDED_IMAGE_BYTES) {
            val reduced = normalizeOversizedRasterImage(normalizedBytes)
            if (reduced == null || reduced.size > MAX_EMBEDDED_IMAGE_BYTES) {
                return EmbeddedImageBuildResult(
                    reason = "image_bytes_over_limit",
                    mimeType = normalizedMimeType,
                    sourceLocation = sourceLocation,
                )
            }
            normalizedBytes = reduced
            normalizedMimeType = "image/png"
        }

        val dimensions = decodeDimensions(normalizedBytes)
        if (dimensions == null) {
            return EmbeddedImageBuildResult(
                reason = "image_dimensions_unreadable",
                mimeType = normalizedMimeType,
                sourceLocation = sourceLocation,
            )
        }
        val (width, height) = dimensions
        if (width <= 0 || height <= 0) {
            return EmbeddedImageBuildResult(
                reason = "invalid_image_dimensions",
                mimeType = normalizedMimeType,
                width = width,
                height = height,
                sourceLocation = sourceLocation,
            )
        }

        return EmbeddedImageBuildResult(
            image = EmbeddedImage(
                bytes = normalizedBytes,
                mimeType = normalizedMimeType,
                width = width,
                height = height,
                sourceTag = sourceTag,
            ),
            mimeType = normalizedMimeType,
            width = width,
            height = height,
            sourceLocation = sourceLocation,
        )
    }

    private fun decodeDimensions(data: ByteArray): Pair<Int, Int>? {
        return try {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(data, 0, data.size, options)
            if (options.outWidth <= 0 || options.outHeight <= 0) {
                val decoded = decodeBitmap(data) ?: return null
                try {
                    decoded.width to decoded.height
                } finally {
                    decoded.recycle()
                }
            } else {
                options.outWidth to options.outHeight
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun rasterizeSvgToPng(data: ByteArray): ByteArray? {
        return try {
            val svg = ByteArrayInputStream(data).use { input ->
                SVG.getFromInputStream(input)
            }
            val viewBox = svg.documentViewBox
            val rawWidth = svg.documentWidth
            val rawHeight = svg.documentHeight
            val fallbackWidth = when {
                rawWidth.isFinite() && rawWidth > 0f -> rawWidth
                viewBox != null && viewBox.width() > 0f -> viewBox.width()
                else -> OCR_TARGET_LONG_SIDE.toFloat()
            }
            val fallbackHeight = when {
                rawHeight.isFinite() && rawHeight > 0f -> rawHeight
                viewBox != null && viewBox.height() > 0f -> viewBox.height()
                else -> OCR_TARGET_LONG_SIDE.toFloat()
            }
            val longSide = max(1f, max(fallbackWidth, fallbackHeight))
            val targetLongSide = OCR_TARGET_LONG_SIDE.toFloat()
                .coerceAtMost(OCR_MAX_LONG_SIDE.toFloat())
                .coerceAtLeast(OCR_MIN_LONG_SIDE.toFloat())
            val scale = targetLongSide / longSide
            val renderWidth = max(1, (fallbackWidth * scale).toInt())
            val renderHeight = max(1, (fallbackHeight * scale).toInt())
            val bitmap = Bitmap.createBitmap(renderWidth, renderHeight, Bitmap.Config.ARGB_8888)
            try {
                val canvas = Canvas(bitmap)
                canvas.drawRGB(255, 255, 255)
                svg.setDocumentWidth(renderWidth.toFloat())
                svg.setDocumentHeight(renderHeight.toFloat())
                svg.renderToCanvas(canvas)
                bitmapToPng(bitmap)
            } finally {
                bitmap.recycle()
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun rasterizeMetafileVectorToPng(data: ByteArray): ByteArray? {
        val decoded = decodeBitmap(data) ?: return null
        val flattened = flattenTransparentBitmap(decoded)
        if (flattened !== decoded) {
            decoded.recycle()
        }
        val resized = normalizeBitmapSize(flattened)
        if (resized !== flattened) {
            flattened.recycle()
        }
        return try {
            bitmapToPng(resized)
        } finally {
            resized.recycle()
        }
    }

    private fun normalizeOversizedRasterImage(data: ByteArray): ByteArray? {
        val decoded = decodeBitmap(data) ?: return null
        val flattened = flattenTransparentBitmap(decoded)
        if (flattened !== decoded) {
            decoded.recycle()
        }
        val resized = normalizeBitmapSize(flattened)
        if (resized !== flattened) {
            flattened.recycle()
        }
        return try {
            bitmapToPng(resized)
        } finally {
            resized.recycle()
        }
    }

    private fun addEmbeddedImage(
        sink: MutableList<EmbeddedImage>,
        image: EmbeddedImage,
    ): AddEmbeddedImageResult {
        if (sink.size >= MAX_EMBEDDED_IMAGES) {
            return AddEmbeddedImageResult.IMAGE_LIMIT_REACHED
        }
        val duplicate = sink.any {
            it.bytes.size == image.bytes.size &&
                it.bytes.contentEquals(image.bytes)
        }
        if (duplicate) {
            return AddEmbeddedImageResult.DUPLICATE
        }
        val currentTotal = sink.sumOf { it.bytes.size.toLong() }
        val nextTotal = currentTotal + image.bytes.size.toLong()
        if (nextTotal > MAX_TOTAL_EMBEDDED_IMAGE_BYTES) {
            return AddEmbeddedImageResult.TOTAL_BYTES_LIMIT_REACHED
        }
        sink.add(image)
        return AddEmbeddedImageResult.ADDED
    }

    private fun mergeDigitalAndOcrText(
        baseText: String,
        ocrBlocks: List<OcrBlock>,
        anchorLineIndexes: Map<String, Int> = emptyMap(),
    ): String {
        val trimmedBase = baseText.trim()
        if (ocrBlocks.isEmpty()) {
            return trimmedBase
        }

        val baseLines = if (trimmedBase.isBlank()) {
            emptyList()
        } else {
            trimmedBase.split("\n")
        }
        val baseNormalizedLines = mutableSetOf<String>()
        val baseTokenSets = mutableListOf<Set<String>>()
        baseLines.forEach { rawLine ->
            val line = rawLine.trim()
            if (line.isBlank()) {
                return@forEach
            }
            val normalized = normalizeForDedupe(line)
            if (normalized.isNotBlank()) {
                baseNormalizedLines.add(normalized)
            }
            val tokens = tokenizeForOcr(line)
            if (tokens.isNotEmpty()) {
                baseTokenSets.add(tokens)
            }
        }

        val seenCanonicalLines = mutableSetOf<String>().apply {
            addAll(baseNormalizedLines)
        }
        val anchoredInsertions = LinkedHashMap<Int, MutableList<String>>()
        val trailingInsertions = mutableListOf<String>()
        val orderedBlocks = ocrBlocks.sortedBy { resolveOcrBlockOrderKey(it) }

        orderedBlocks.forEachIndexed { ordinal, block ->
            val cleanedLines = mergeWrappedOcrLines(
                block.text
                    .split("\n")
                    .map(::repairOcrLine)
                    .map { it.trim() }
                    .filter { it.isNotBlank() },
            )

            val uniqueLines = mutableListOf<String>()
            cleanedLines.forEach { candidate ->
                val normalizedCandidate = normalizeForDedupe(candidate)
                if (normalizedCandidate.isBlank()) {
                    return@forEach
                }
                if (seenCanonicalLines.contains(normalizedCandidate)) {
                    return@forEach
                }
                if (
                    isLikelyDuplicateOfBaseLine(
                        line = candidate,
                        normalizedLine = normalizedCandidate,
                        baseNormalizedLines = baseNormalizedLines,
                        baseTokenSets = baseTokenSets,
                    )
                ) {
                    return@forEach
                }
                seenCanonicalLines.add(normalizedCandidate)
                uniqueLines.add(candidate)
            }

            if (uniqueLines.isEmpty()) {
                return@forEachIndexed
            }

            val insertionText = uniqueLines.joinToString("\n")
            val anchorIndex = resolveOcrAnchorIndex(
                baseLines = baseLines,
                heading = block.contextHeading,
                sourceTag = block.sourceTag,
                ordinal = ordinal,
                total = orderedBlocks.size,
                anchorLineIndexes = anchorLineIndexes,
            )

            if (anchorIndex in baseLines.indices) {
                anchoredInsertions.getOrPut(anchorIndex) { mutableListOf() }.add(insertionText)
            } else {
                trailingInsertions.add(insertionText)
            }
        }

        if (baseLines.isEmpty()) {
            return trailingInsertions.joinToString("\n\n").trim()
        }

        val mergedLines = mutableListOf<String>()
        for (index in baseLines.indices) {
            mergedLines.add(baseLines[index])
            val anchored = anchoredInsertions[index] ?: continue
            anchored.forEach { textBlock ->
                if (mergedLines.isNotEmpty() && mergedLines.last().isNotBlank()) {
                    mergedLines.add("")
                }
                mergedLines.addAll(textBlock.split("\n"))
            }
        }

        if (trailingInsertions.isNotEmpty()) {
            if (mergedLines.isNotEmpty() && mergedLines.last().isNotBlank()) {
                mergedLines.add("")
            }
            trailingInsertions.forEachIndexed { index, textBlock ->
                if (index > 0) {
                    mergedLines.add("")
                }
                mergedLines.addAll(textBlock.split("\n"))
            }
        }

        return mergedLines
            .joinToString("\n")
            .replace(Regex("\\n{3,}"), "\n\n")
            .trim()
    }

    private fun resolveOcrBlockOrderKey(block: OcrBlock): Int {
        val sourceTag = block.sourceTag.lowercase(Locale.US)
        return resolveStructuredSourceOrderKey(sourceTag) ?: Int.MAX_VALUE / 2
    }

    private fun resolveStructuredSourceOrderKey(sourceTag: String): Int? {
        val pdfPage = Regex("pdf page\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
        if (pdfPage != null) {
            val renderedBias = if (sourceTag.contains("rendered page", ignoreCase = true)) 500 else 0
            return pdfPage * 10_000 + renderedBias
        }

        val slideMatch = Regex(
            "pptx? slide\\s+(\\d+)(?:.*?image\\s+(\\d+))?",
            RegexOption.IGNORE_CASE,
        ).find(sourceTag)
        if (slideMatch != null) {
            val slide = slideMatch.groupValues.getOrNull(1)?.toIntOrNull() ?: return null
            val imageIndex = slideMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
            val partBias = when {
                sourceTag.contains(" layout ", ignoreCase = true) -> 200
                sourceTag.contains(" master ", ignoreCase = true) -> 400
                sourceTag.contains(" notes ", ignoreCase = true) -> 600
                sourceTag.contains(" related ", ignoreCase = true) -> 800
                else -> 0
            }
            return 1_000_000 + slide * 10_000 + partBias + imageIndex
        }

        val paragraphMatch = Regex(
            "docx paragraph\\s+(\\d+)(?:.*?run\\s+(\\d+))?(?:.*?image\\s+(\\d+))?",
            RegexOption.IGNORE_CASE,
        ).find(sourceTag)
        if (paragraphMatch != null) {
            val bodyIndex = paragraphMatch.groupValues.getOrNull(1)?.toIntOrNull() ?: return null
            val runIndex = paragraphMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
            val imageIndex = paragraphMatch.groupValues.getOrNull(3)?.toIntOrNull() ?: 0
            return 2_000_000 + bodyIndex * 10_000 + runIndex * 100 + imageIndex
        }

        val tableMatch = Regex(
            "docx table\\s+(\\d+)(?:.*?row\\s+(\\d+))?(?:.*?cell\\s+(\\d+))?(?:.*?paragraph\\s+(\\d+))?(?:.*?image\\s+(\\d+))?",
            RegexOption.IGNORE_CASE,
        ).find(sourceTag)
        if (tableMatch != null) {
            val bodyIndex = tableMatch.groupValues.getOrNull(1)?.toIntOrNull() ?: return null
            val rowIndex = tableMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
            val cellIndex = tableMatch.groupValues.getOrNull(3)?.toIntOrNull() ?: 0
            val paragraphIndex = tableMatch.groupValues.getOrNull(4)?.toIntOrNull() ?: 0
            val imageIndex = tableMatch.groupValues.getOrNull(5)?.toIntOrNull() ?: 0
            return 2_000_000 +
                bodyIndex * 10_000 +
                rowIndex * 1_000 +
                cellIndex * 100 +
                paragraphIndex * 10 +
                imageIndex
        }

        val headerMatch = Regex(
            "docx header\\s+(\\d+) paragraph\\s+(\\d+)(?:.*?image\\s+(\\d+))?",
            RegexOption.IGNORE_CASE,
        ).find(sourceTag)
        if (headerMatch != null) {
            val headerIndex = headerMatch.groupValues.getOrNull(1)?.toIntOrNull() ?: return null
            val paragraphIndex = headerMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
            val imageIndex = headerMatch.groupValues.getOrNull(3)?.toIntOrNull() ?: 0
            return 3_000_000 + headerIndex * 10_000 + paragraphIndex * 100 + imageIndex
        }

        val headerTableMatch = Regex(
            "docx header\\s+(\\d+) table\\s+(\\d+)(?:.*?image\\s+(\\d+))?",
            RegexOption.IGNORE_CASE,
        ).find(sourceTag)
        if (headerTableMatch != null) {
            val headerIndex = headerTableMatch.groupValues.getOrNull(1)?.toIntOrNull() ?: return null
            val tableIndex = headerTableMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
            val imageIndex = headerTableMatch.groupValues.getOrNull(3)?.toIntOrNull() ?: 0
            return 3_100_000 + headerIndex * 10_000 + tableIndex * 100 + imageIndex
        }

        val footerMatch = Regex(
            "docx footer\\s+(\\d+) paragraph\\s+(\\d+)(?:.*?image\\s+(\\d+))?",
            RegexOption.IGNORE_CASE,
        ).find(sourceTag)
        if (footerMatch != null) {
            val footerIndex = footerMatch.groupValues.getOrNull(1)?.toIntOrNull() ?: return null
            val paragraphIndex = footerMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
            val imageIndex = footerMatch.groupValues.getOrNull(3)?.toIntOrNull() ?: 0
            return 4_000_000 + footerIndex * 10_000 + paragraphIndex * 100 + imageIndex
        }

        val footerTableMatch = Regex(
            "docx footer\\s+(\\d+) table\\s+(\\d+)(?:.*?image\\s+(\\d+))?",
            RegexOption.IGNORE_CASE,
        ).find(sourceTag)
        if (footerTableMatch != null) {
            val footerIndex = footerTableMatch.groupValues.getOrNull(1)?.toIntOrNull() ?: return null
            val tableIndex = footerTableMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
            val imageIndex = footerTableMatch.groupValues.getOrNull(3)?.toIntOrNull() ?: 0
            return 4_100_000 + footerIndex * 10_000 + tableIndex * 100 + imageIndex
        }

        val legacyMatch = Regex("(docx|pptx?|pdf|doc) .*?image\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(sourceTag)
        if (legacyMatch != null) {
            return 5_000_000 + (legacyMatch.groupValues.getOrNull(2)?.toIntOrNull() ?: 0)
        }

        return null
    }

    private fun isLikelyDuplicateOfBaseLine(
        line: String,
        normalizedLine: String,
        baseNormalizedLines: Set<String>,
        baseTokenSets: List<Set<String>>,
    ): Boolean {
        if (baseNormalizedLines.contains(normalizedLine)) {
            return true
        }

        val lineTokens = tokenizeForOcr(line)
        if (lineTokens.isEmpty()) {
            return false
        }

        return baseTokenSets.any { baseTokens ->
            baseTokens.isNotEmpty() && tokenOverlapRatio(lineTokens, baseTokens) >= 0.9
        }
    }

    private fun resolveOcrAnchorIndex(
        baseLines: List<String>,
        heading: String?,
        sourceTag: String,
        ordinal: Int,
        total: Int,
        anchorLineIndexes: Map<String, Int>,
    ): Int {
        if (baseLines.isEmpty()) {
            return -1
        }

        val headingAnchor = resolveHeadingAnchorIndex(baseLines, heading)
        if (headingAnchor >= 0) {
            return headingAnchor
        }

        val sourceTagAnchor = resolveSourceTagAnchorIndex(
            baseLines,
            sourceTag,
            anchorLineIndexes,
        )
        if (sourceTagAnchor >= 0) {
            return sourceTagAnchor
        }

        return distributedAnchorIndex(baseLines.size, ordinal, total)
    }

    private fun resolveHeadingAnchorIndex(baseLines: List<String>, heading: String?): Int {
        val normalizedHeading = normalizeForDedupe(heading.orEmpty())
        if (normalizedHeading.isBlank()) {
            return -1
        }

        val headingTokens = tokenizeForOcr(heading.orEmpty())
        var bestIndex = -1
        var bestScore = 0.0

        for ((index, line) in baseLines.withIndex()) {
            val normalizedLine = normalizeForDedupe(line)
            if (normalizedLine.isBlank()) {
                continue
            }
            if (normalizedLine == normalizedHeading) {
                return index
            }
            if (headingTokens.isEmpty()) {
                continue
            }
            val overlap = tokenOverlapRatio(headingTokens, tokenizeForOcr(line))
            if (overlap > bestScore) {
                bestScore = overlap
                bestIndex = index
            }
        }

        return if (bestScore >= 0.7) bestIndex else -1
    }

    private fun resolveSourceTagAnchorIndex(
        baseLines: List<String>,
        sourceTag: String,
        anchorLineIndexes: Map<String, Int>,
    ): Int {
        val normalized = sourceTag.lowercase(Locale.US)
        val explicitAnchor = anchorLineIndexes.entries
            .filter { (key, _) -> normalized.startsWith(key) }
            .maxByOrNull { entry -> entry.key.length }
            ?.value
        if (explicitAnchor != null) {
            return explicitAnchor.coerceIn(0, baseLines.lastIndex)
        }

        val page = Regex("pdf page\\s+(\\d+)").find(normalized)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
        if (page != null) {
            findNearestStructuredAnchor(
                anchorLineIndexes = anchorLineIndexes,
                prefixRegex = Regex("^pdf page\\s+(\\d+)$", RegexOption.IGNORE_CASE),
                targetIndex = page,
            )?.let { return it.coerceIn(0, baseLines.lastIndex) }
            val pagePattern = Regex("\\bpage\\s+$page\\b", RegexOption.IGNORE_CASE)
            val index = baseLines.indexOfFirst { line -> pagePattern.containsMatchIn(line) }
            if (index >= 0) {
                return index
            }
        }

        val slide = Regex("pptx? slide\\s+(\\d+)").find(normalized)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
        if (slide != null) {
            findNearestStructuredAnchor(
                anchorLineIndexes = anchorLineIndexes,
                prefixRegex = Regex("^pptx? slide\\s+(\\d+)$", RegexOption.IGNORE_CASE),
                targetIndex = slide,
            )?.let { return it.coerceIn(0, baseLines.lastIndex) }
            val slidePattern = Regex("\\bslide\\s+$slide\\b", RegexOption.IGNORE_CASE)
            val index = baseLines.indexOfFirst { line -> slidePattern.containsMatchIn(line) }
            if (index >= 0) {
                return index
            }
        }

        val docxBodyIndex = Regex("docx (?:paragraph|table)\\s+(\\d+)", RegexOption.IGNORE_CASE)
            .find(normalized)
            ?.groupValues
            ?.getOrNull(1)
            ?.toIntOrNull()
        if (docxBodyIndex != null) {
            findNearestStructuredAnchor(
                anchorLineIndexes = anchorLineIndexes,
                prefixRegex = Regex("^docx (?:paragraph|table)\\s+(\\d+)(?:\\b.*)?$", RegexOption.IGNORE_CASE),
                targetIndex = docxBodyIndex,
            )?.let { return it.coerceIn(0, baseLines.lastIndex) }
            val anchor = (docxBodyIndex - 1).coerceIn(0, baseLines.lastIndex)
            return anchor
        }

        val headerParagraph = Regex(
            "docx header\\s+(\\d+) paragraph\\s+(\\d+)",
            RegexOption.IGNORE_CASE,
        ).find(normalized)
        if (headerParagraph != null) {
            val paragraphIndex = headerParagraph.groupValues.getOrNull(2)?.toIntOrNull()
            if (paragraphIndex != null) {
                val headerStart = baseLines.indexOfFirst { line ->
                    line.contains("header", ignoreCase = true)
                }
                if (headerStart >= 0) {
                    return (headerStart + paragraphIndex - 1).coerceIn(headerStart, baseLines.lastIndex)
                }
            }
        }

        val footerParagraph = Regex(
            "docx footer\\s+(\\d+) paragraph\\s+(\\d+)",
            RegexOption.IGNORE_CASE,
        ).find(normalized)
        if (footerParagraph != null) {
            val paragraphIndex = footerParagraph.groupValues.getOrNull(2)?.toIntOrNull()
            if (paragraphIndex != null) {
                val footerStart = baseLines.indexOfFirst { line ->
                    line.contains("footer", ignoreCase = true)
                }
                if (footerStart >= 0) {
                    return (footerStart + paragraphIndex - 1).coerceIn(footerStart, baseLines.lastIndex)
                }
            }
        }

        val headerTable = Regex(
            "docx header\\s+(\\d+) table\\s+(\\d+)",
            RegexOption.IGNORE_CASE,
        ).find(normalized)
        if (headerTable != null) {
            val tableIndex = headerTable.groupValues.getOrNull(2)?.toIntOrNull()
            if (tableIndex != null) {
                val headerStart = baseLines.indexOfFirst { line ->
                    line.contains("header", ignoreCase = true)
                }
                if (headerStart >= 0) {
                    return (headerStart + tableIndex - 1).coerceIn(headerStart, baseLines.lastIndex)
                }
            }
        }

        val footerTable = Regex(
            "docx footer\\s+(\\d+) table\\s+(\\d+)",
            RegexOption.IGNORE_CASE,
        ).find(normalized)
        if (footerTable != null) {
            val tableIndex = footerTable.groupValues.getOrNull(2)?.toIntOrNull()
            if (tableIndex != null) {
                val footerStart = baseLines.indexOfFirst { line ->
                    line.contains("footer", ignoreCase = true)
                }
                if (footerStart >= 0) {
                    return (footerStart + tableIndex - 1).coerceIn(footerStart, baseLines.lastIndex)
                }
            }
        }

        return -1
    }

    private fun findNearestStructuredAnchor(
        anchorLineIndexes: Map<String, Int>,
        prefixRegex: Regex,
        targetIndex: Int,
    ): Int? {
        var nearestLower: Pair<Int, Int>? = null
        var nearestHigher: Pair<Int, Int>? = null

        anchorLineIndexes.forEach { (key, value) ->
            val match = prefixRegex.find(key) ?: return@forEach
            val index = match.groupValues.getOrNull(1)?.toIntOrNull() ?: return@forEach
            if (index == targetIndex) {
                return value
            }
            if (index < targetIndex) {
                if (nearestLower == null || index > nearestLower!!.first) {
                    nearestLower = index to value
                }
            } else if (nearestHigher == null || index < nearestHigher!!.first) {
                nearestHigher = index to value
            }
        }

        return nearestLower?.second ?: nearestHigher?.second
    }

    private fun distributedAnchorIndex(totalLines: Int, ordinal: Int, total: Int): Int {
        if (totalLines <= 0) {
            return -1
        }
        val boundedTotal = max(1, total)
        val ratio = (ordinal + 1).toDouble() / (boundedTotal + 1).toDouble()
        val index = (ratio * totalLines.toDouble()).toInt()
        return index.coerceIn(0, totalLines - 1)
    }

    private fun extractOcrBlocks(
        file: File,
        ext: String,
        baseText: String,
    ): OcrExtractionResult {
        val images = when (ext) {
            "pdf" -> extractPdfImages(file)
            "docx", "docm" -> extractDocxImages(file)
            "doc" -> extractDocImages(file)
            "pptx", "pptm" -> extractPptxImages(file)
            "ppt" -> extractPptImages(file)
            in standaloneImageExtensions -> extractStandaloneImage(file, ext)
            else -> emptyList()
        }
        val context = buildOcrContext(baseText)
        if (images.isEmpty()) {
            return OcrExtractionResult(
                blocks = emptyList(),
                diagnostics = mapOf(
                    "extraction_file_type" to ext,
                    "images_total" to 0,
                    "images_collected_for_ocr" to 0,
                    "images_processed" to 0,
                    "images_with_usable_ocr" to 0,
                    "images_rejected_noisy" to 0,
                    "ocr_text_accepted_chars" to 0,
                    "ocr_text_rejected_chars" to 0,
                    "average_accepted_quality_score" to 0.0,
                    "accepted_sources" to emptyList<Map<String, Any?>>(),
                    "rejected_sources" to emptyList<Map<String, Any?>>(),
                    "has_digital_text" to context.normalizedBaseText.isNotBlank(),
                    "stage_embedded_image_extraction_used" to true,
                    "stage_embedded_images_enumerated" to false,
                    "stage_ocr_on_extracted_images_used" to false,
                    "stage_pdf_page_render_ocr_used" to false,
                    "pdf_pages_rendered_for_ocr" to 0,
                    "embedded_images_enumerated" to 0,
                    "failure_reason" to if (context.normalizedBaseText.isBlank()) {
                        "no_selectable_text"
                    } else {
                        "no_embedded_images_enumerated"
                    },
                ),
            )
        }

        val standaloneImagePath = if (ext in standaloneImageExtensions) {
            file.absolutePath
        } else {
            null
        }
        val result = extractOcrBlocksFromImages(
            images = images,
            standaloneImagePath = standaloneImagePath,
            context = context,
            ext = ext,
        )
        logStage(
            "ocr_blocks_extracted",
            mapOf(
                "path" to file.absolutePath,
                "ext" to ext,
                "images_total" to images.size,
                "images_with_usable_ocr" to (result.diagnostics["images_with_usable_ocr"] ?: 0),
                "embedded_images_enumerated" to (result.diagnostics["embedded_images_enumerated"] ?: 0),
                "pdf_pages_rendered_for_ocr" to (result.diagnostics["pdf_pages_rendered_for_ocr"] ?: 0),
            ),
        )
        return result
    }

    private fun buildOcrContext(baseText: String): OcrContext {
        val normalizedBase = baseText
            .replace(Regex("\\s+"), " ")
            .trim()
            .lowercase(Locale.US)
        val headingCandidates = baseText
            .split("\n")
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .filter(::isLikelyHeadingCandidate)
            .distinct()
            .take(64)
        val headingTokens = headingCandidates.associateWith { tokenizeForOcr(it) }
        return OcrContext(
            headingCandidates = headingCandidates,
            headingTokens = headingTokens,
            baseTokens = tokenizeForOcr(baseText),
            normalizedBaseText = normalizedBase,
        )
    }

    private fun isLikelyHeadingCandidate(line: String): Boolean {
        if (line.length < 3 || line.length > 96) {
            return false
        }
        if (line.startsWith("-") || line.startsWith("\u2022")) {
            return false
        }
        if (Regex("^\\d+[.)]\\s+").containsMatchIn(line)) {
            return false
        }
        val words = line.split(Regex("\\s+")).filter { it.isNotBlank() }
        if (words.isEmpty() || words.size > 10) {
            return false
        }
        val sentenceLike = line.endsWith(".") || line.endsWith("!") || line.endsWith("?")
        if (sentenceLike && words.size > 5) {
            return false
        }
        val alphaCount = line.count { it.isLetter() }
        if (alphaCount < max(3, line.length / 3)) {
            return false
        }
        return true
    }

    private fun tokenizeForOcr(text: String): Set<String> {
        return ocrTokenRegex
            .findAll(text.lowercase(Locale.US))
            .map { it.value.trim() }
            .filter { token ->
                token.length >= 3 &&
                    token != "image" &&
                    token != "page" &&
                    token != "source"
            }
            .toSet()
    }

    private fun selectContextHeading(
        text: String,
        context: OcrContext,
    ): Pair<String?, Double> {
        if (context.headingCandidates.isEmpty()) {
            return null to 0.0
        }
        val textTokens = tokenizeForOcr(text)
        if (textTokens.isEmpty()) {
            return null to 0.0
        }
        var bestHeading: String? = null
        var bestScore = 0.0
        for ((heading, headingTokens) in context.headingTokens.entries) {
            if (headingTokens.isEmpty()) {
                continue
            }
            val overlap = tokenOverlapRatio(textTokens, headingTokens)
            if (overlap > bestScore) {
                bestScore = overlap
                bestHeading = heading
            }
        }
        return if (bestScore >= 0.16) bestHeading to bestScore else null to bestScore
    }

    private fun tokenOverlapRatio(left: Set<String>, right: Set<String>): Double {
        if (left.isEmpty() || right.isEmpty()) {
            return 0.0
        }
        val overlap = left.intersect(right).size.toDouble()
        val leftRatio = overlap / left.size.toDouble()
        val rightRatio = overlap / right.size.toDouble()
        return ((leftRatio * 0.55) + (rightRatio * 0.45)).coerceIn(0.0, 1.0)
    }

    private fun overlapWithBaseText(text: String, context: OcrContext): Double {
        if (context.baseTokens.isEmpty()) {
            return 0.0
        }
        val textTokens = tokenizeForOcr(text)
        if (textTokens.isEmpty()) {
            return 0.0
        }
        return tokenOverlapRatio(textTokens, context.baseTokens)
    }

    private fun normalizeForDedupe(text: String): String {
        return text
            .lowercase(Locale.US)
            .replace(Regex("\\s+"), " ")
            .replace(Regex("[^a-z0-9 ]"), "")
            .trim()
    }

    private fun extractOcrBlocksFromImages(
        images: List<EmbeddedImage>,
        standaloneImagePath: String?,
        context: OcrContext,
        ext: String,
    ): OcrExtractionResult {
        val blocks = mutableListOf<OcrBlock>()
        val dedupe = mutableSetOf<String>()
        val acceptedSources = mutableListOf<Map<String, Any?>>()
        val rejectedSources = mutableListOf<Map<String, Any?>>()
        val imageOnlyMode = context.normalizedBaseText.isBlank()
        var totalChars = 0
        var rejectedChars = 0
        var processedImages = 0
        var lenientAcceptedCount = 0
        val renderedPdfPages = images.count { image ->
            image.sourceTag.contains("rendered page", ignoreCase = true)
        }
        val embeddedImagesEnumerated = max(0, images.size - renderedPdfPages)

        fun addRejected(
            image: EmbeddedImage,
            quality: OcrQuality,
            reason: String,
            overlapWithDigital: Double = 0.0,
        ) {
            rejectedChars += quality.cleanedText.length
            logStage(
                "embedded_image_ocr_completed",
                LinkedHashMap<String, Any?>().apply {
                    putAll(sourceTagLogDetails(image.sourceTag))
                    put("source_tag", image.sourceTag)
                    put("image_format", image.mimeType)
                    put("image_width", image.width)
                    put("image_height", image.height)
                    put("ocr_attempted", true)
                    put("ocr_success", false)
                    put("reason", reason)
                    put("recognized_text_length", quality.cleanedText.length)
                    put("quality_score", quality.score)
                    put("overlap_with_digital", overlapWithDigital)
                },
            )
            if (rejectedSources.size < OCR_MAX_REJECTED_SOURCE_DIAGNOSTICS) {
                rejectedSources.add(
                    mapOf(
                        "source_tag" to image.sourceTag,
                        "image_format" to image.mimeType,
                        "image_width" to image.width,
                        "image_height" to image.height,
                        "context_heading" to quality.contextHeading,
                        "quality_score" to quality.score,
                        "heading_match_score" to quality.headingMatchScore,
                        "formula_sensitive" to quality.formulaSensitive,
                        "recognized_text_length" to quality.cleanedText.length,
                        "overlap_with_digital" to overlapWithDigital,
                        "reason" to reason,
                    ),
                )
            }
        }

        for (image in images) {

            processedImages += 1
            logStage(
                "embedded_image_ocr_started",
                LinkedHashMap<String, Any?>().apply {
                    putAll(sourceTagLogDetails(image.sourceTag))
                    put("source_tag", image.sourceTag)
                    put("image_format", image.mimeType)
                    put("image_width", image.width)
                    put("image_height", image.height)
                    put("ocr_attempted", true)
                },
            )

            val quality = runOcrForImage(
                image = image,
                standaloneImagePath = standaloneImagePath,
                context = context,
            )

            val passesStrictGate = quality.useful
            val passesLenientGate = isLenientUsableOcr(
                quality = quality,
                hasDigitalText = !imageOnlyMode,
            )
            if (!passesStrictGate && !passesLenientGate) {
                addRejected(
                    image = image,
                    quality = quality,
                    reason = quality.rejectionReason ?: "quality_gate",
                )
                continue
            }

            if (!passesStrictGate && passesLenientGate) {
                lenientAcceptedCount += 1
            }

            val overlapWithDigital = overlapWithBaseText(quality.cleanedText, context)
            if (context.normalizedBaseText.isNotBlank() && overlapWithDigital >= OCR_DUPLICATE_WITH_DIGITAL_THRESHOLD) {
                addRejected(
                    image = image,
                    quality = quality,
                    reason = "duplicate_of_digital_text",
                    overlapWithDigital = overlapWithDigital,
                )
                continue
            }

            val formulaThreshold = if (imageOnlyMode) {
                0.54
            } else {
                OCR_FORMULA_MIN_QUALITY_SCORE
            }
            if (quality.formulaSensitive && quality.score < formulaThreshold) {
                addRejected(
                    image = image,
                    quality = quality,
                    reason = "formula_quality_too_low",
                    overlapWithDigital = overlapWithDigital,
                )
                continue
            }

            val block = OcrBlock(
                sourceTag = image.sourceTag,
                contextHeading = quality.contextHeading,
                qualityScore = quality.score,
                headingMatchScore = quality.headingMatchScore,
                formulaSensitive = quality.formulaSensitive,
                text = quality.cleanedText,
            )

            val normalizedKey = normalizeForDedupe(block.text)
            if (normalizedKey.isBlank() || !dedupe.add(normalizedKey)) {
                addRejected(
                    image = image,
                    quality = quality,
                    reason = "duplicate_of_other_ocr_block",
                    overlapWithDigital = overlapWithDigital,
                )
                continue
            }

            val boundedText = block.text.trim()
            if (boundedText.length < 8) {
                addRejected(
                    image = image,
                    quality = quality,
                    reason = "too_short_after_cleanup",
                    overlapWithDigital = overlapWithDigital,
                )
                continue
            }

            blocks.add(block.copy(text = boundedText))
            totalChars += boundedText.length

            if (acceptedSources.size < OCR_MAX_ACCEPTED_SOURCE_DIAGNOSTICS) {
                acceptedSources.add(
                    mapOf(
                        "source_tag" to image.sourceTag,
                        "image_format" to image.mimeType,
                        "image_width" to image.width,
                        "image_height" to image.height,
                        "context_heading" to quality.contextHeading,
                        "quality_score" to quality.score,
                        "heading_match_score" to quality.headingMatchScore,
                        "formula_sensitive" to quality.formulaSensitive,
                        "recognized_text_length" to boundedText.length,
                        "overlap_with_digital" to overlapWithDigital,
                    ),
                )
            }

            logStage(
                "embedded_image_ocr_completed",
                LinkedHashMap<String, Any?>().apply {
                    putAll(sourceTagLogDetails(image.sourceTag))
                    put("source_tag", image.sourceTag)
                    put("image_format", image.mimeType)
                    put("image_width", image.width)
                    put("image_height", image.height)
                    put("ocr_attempted", true)
                    put("ocr_success", true)
                    put("recognized_text_length", boundedText.length)
                    put("quality_score", quality.score)
                    put("merged_output_length", totalChars)
                },
            )
        }

        val averageScore = if (blocks.isEmpty()) {
            0.0
        } else {
            blocks.sumOf { it.qualityScore } / blocks.size.toDouble()
        }

        return OcrExtractionResult(
            blocks = blocks,
            diagnostics = mapOf(
                "extraction_file_type" to ext,
                "images_total" to images.size,
                "images_collected_for_ocr" to images.size,
                "images_processed" to processedImages,
                "images_with_usable_ocr" to blocks.size,
                "images_rejected_noisy" to max(0, processedImages - blocks.size),
                "embedded_images_enumerated" to embeddedImagesEnumerated,
                "pdf_pages_rendered_for_ocr" to renderedPdfPages,
                "ocr_text_accepted_chars" to totalChars,
                "ocr_text_rejected_chars" to rejectedChars,
                "average_accepted_quality_score" to averageScore,
                "accepted_sources" to acceptedSources,
                "rejected_sources" to rejectedSources,
                "has_digital_text" to context.normalizedBaseText.isNotBlank(),
                "stage_embedded_image_extraction_used" to true,
                "stage_embedded_images_enumerated" to (embeddedImagesEnumerated > 0),
                "stage_ocr_on_extracted_images_used" to (processedImages > 0),
                "stage_pdf_page_render_ocr_used" to (renderedPdfPages > 0),
                "quality_threshold" to OCR_MIN_QUALITY_SCORE,
                "formula_quality_threshold" to OCR_FORMULA_MIN_QUALITY_SCORE,
                "lenient_acceptance_used" to (lenientAcceptedCount > 0),
                "lenient_acceptance_count" to lenientAcceptedCount,
                "merge_strategy" to "digital_plus_ocr_contextual",
                "failure_reason" to if (blocks.isEmpty()) {
                    "ocr_failure"
                } else {
                    null
                },
            ),
        )
    }

    private fun isLenientUsableOcr(
        quality: OcrQuality,
        hasDigitalText: Boolean,
    ): Boolean {
        if (quality.cleanedText.length < if (hasDigitalText) 22 else 18) {
            return false
        }
        if (quality.readableRatio < if (hasDigitalText) 0.54 else 0.5) {
            return false
        }
        if (quality.brokenRatio > if (hasDigitalText) 0.48 else 0.52) {
            return false
        }
        if (quality.lineCoherence < if (hasDigitalText) 0.34 else 0.3) {
            return false
        }
        if (quality.wordCompleteness < if (hasDigitalText) 0.4 else 0.36) {
            return false
        }
        if (hasDigitalText && quality.score < 0.46 && quality.headingMatchScore < 0.04) {
            return false
        }
        return quality.score >= if (hasDigitalText) 0.44 else 0.4
    }

    private fun runOcrForImage(
        image: EmbeddedImage,
        standaloneImagePath: String?,
        context: OcrContext,
    ): OcrQuality {
        var decoded = decodeBitmap(image.bytes) ?: return emptyOcrQuality("decode_failed")

        if (standaloneImagePath != null) {
            val corrected = applyExifOrientationIfNeeded(decoded, standaloneImagePath)
            if (corrected !== decoded) {
                decoded.recycle()
                decoded = corrected
            }
        } else {
            val corrected = applyExifOrientationIfNeeded(decoded, image.bytes)
            if (corrected !== decoded) {
                decoded.recycle()
                decoded = corrected
            }
        }

        val preprocessed = preprocessBitmapForOcr(decoded)
        val quality = extractBestOcrQuality(preprocessed, context)
        preprocessed.recycle()

        return quality
    }

    private fun emptyOcrQuality(reason: String): OcrQuality {
        return OcrQuality(
            cleanedText = "",
            score = 0.0,
            useful = false,
            readableRatio = 0.0,
            noiseRatio = 1.0,
            brokenRatio = 1.0,
            lineCoherence = 0.0,
            wordCompleteness = 0.0,
            confusionPenalty = 1.0,
            headingMatchScore = 0.0,
            contextHeading = null,
            formulaSensitive = false,
            rejectionReason = reason,
        )
    }

    private fun decodeBitmap(data: ByteArray): Bitmap? {
        val factoryDecoded = try {
            BitmapFactory.decodeByteArray(data, 0, data.size)
        } catch (_: Throwable) {
            null
        }
        if (factoryDecoded != null) {
            return factoryDecoded
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            return null
        }
        return try {
            val source = ImageDecoder.createSource(ByteBuffer.wrap(data))
            ImageDecoder.decodeBitmap(source) { decoder, _, _ ->
                decoder.isMutableRequired = false
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun applyExifOrientationIfNeeded(bitmap: Bitmap, imagePath: String): Bitmap {
        return try {
            val orientation = ExifInterface(imagePath)
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> rotateBitmap(bitmap, 90f) ?: bitmap
                ExifInterface.ORIENTATION_ROTATE_180 -> rotateBitmap(bitmap, 180f) ?: bitmap
                ExifInterface.ORIENTATION_ROTATE_270 -> rotateBitmap(bitmap, 270f) ?: bitmap
                else -> bitmap
            }
        } catch (_: Throwable) {
            bitmap
        }
    }

    private fun applyExifOrientationIfNeeded(bitmap: Bitmap, imageBytes: ByteArray): Bitmap {
        return try {
            val orientation = ByteArrayInputStream(imageBytes).use { input ->
                ExifInterface(input)
                    .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
            }
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> rotateBitmap(bitmap, 90f) ?: bitmap
                ExifInterface.ORIENTATION_ROTATE_180 -> rotateBitmap(bitmap, 180f) ?: bitmap
                ExifInterface.ORIENTATION_ROTATE_270 -> rotateBitmap(bitmap, 270f) ?: bitmap
                else -> bitmap
            }
        } catch (_: Throwable) {
            bitmap
        }
    }

    private fun preprocessBitmapForOcr(bitmap: Bitmap): Bitmap {
        val flattened = flattenTransparentBitmap(bitmap)
        if (flattened !== bitmap) {
            bitmap.recycle()
        }
        val resized = normalizeBitmapSize(flattened)
        if (resized !== flattened) {
            flattened.recycle()
        }
        val contrasted = createContrastEnhancedBitmap(resized)
        if (contrasted !== resized) {
            resized.recycle()
        }
        return contrasted
    }

    private fun flattenTransparentBitmap(bitmap: Bitmap): Bitmap {
        if (!bitmap.hasAlpha()) {
            return bitmap
        }
        return try {
            val flattened = Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(flattened)
            canvas.drawRGB(255, 255, 255)
            canvas.drawBitmap(bitmap, 0f, 0f, null)
            flattened
        } catch (_: Throwable) {
            bitmap
        }
    }

    private fun normalizeBitmapSize(bitmap: Bitmap): Bitmap {
        val width = bitmap.width
        val height = bitmap.height
        if (width <= 0 || height <= 0) {
            return bitmap
        }

        val longSide = max(width, height)
        val targetLongSide = when {
            longSide > OCR_MAX_LONG_SIDE -> OCR_MAX_LONG_SIDE
            longSide < OCR_MIN_LONG_SIDE -> OCR_MIN_LONG_SIDE
            else -> OCR_TARGET_LONG_SIDE
        }

        if (longSide == targetLongSide) {
            return bitmap
        }

        val scale = targetLongSide.toDouble() / longSide.toDouble()
        val targetWidth = max(1, (width * scale).toInt())
        val targetHeight = max(1, (height * scale).toInt())
        return try {
            Bitmap.createScaledBitmap(bitmap, targetWidth, targetHeight, true)
        } catch (_: Throwable) {
            bitmap
        }
    }

    private fun createContrastEnhancedBitmap(bitmap: Bitmap): Bitmap {
        return try {
            val out = Bitmap.createBitmap(
                bitmap.width,
                bitmap.height,
                Bitmap.Config.ARGB_8888,
            )
            val canvas = Canvas(out)
            val paint = Paint(Paint.FILTER_BITMAP_FLAG)

            val grayscale = ColorMatrix().apply { setSaturation(0f) }
            val contrast = 1.35f
            val translate = (-0.5f * contrast + 0.5f) * 255f
            val contrastMatrix = ColorMatrix(
                floatArrayOf(
                    contrast, 0f, 0f, 0f, translate,
                    0f, contrast, 0f, 0f, translate,
                    0f, 0f, contrast, 0f, translate,
                    0f, 0f, 0f, 1f, 0f,
                ),
            )
            grayscale.postConcat(contrastMatrix)
            paint.colorFilter = ColorMatrixColorFilter(grayscale)
            canvas.drawBitmap(bitmap, 0f, 0f, paint)
            out
        } catch (_: Throwable) {
            bitmap
        }
    }

    private fun extractBestOcrQuality(bitmap: Bitmap, context: OcrContext): OcrQuality {
        val initial = evaluateOcrTextQuality(runOcr(bitmap), context)
        if (initial.useful && initial.score >= OCR_ROTATION_RETRY_THRESHOLD) {
            return initial
        }

        var best = initial
        val rotations = listOf(90f, 270f, 180f)
        for (rotation in rotations) {
            val rotated = rotateBitmap(bitmap, rotation) ?: continue
            val candidate = evaluateOcrTextQuality(runOcr(rotated), context)
            rotated.recycle()
            if (candidate.score > best.score) {
                best = candidate
            }
            if (best.useful && best.score >= OCR_ROTATION_RETRY_THRESHOLD) {
                break
            }
        }
        return best
    }

    private fun rotateBitmap(bitmap: Bitmap, degrees: Float): Bitmap? {
        return try {
            val matrix = Matrix().apply { postRotate(degrees) }
            Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        } catch (_: Throwable) {
            null
        }
    }

    private fun runOcr(bitmap: Bitmap): String {
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        return try {
            val image = InputImage.fromBitmap(bitmap, 0)
            val result = Tasks.await(
                recognizer.process(image),
                OCR_TIMEOUT_SECONDS,
                TimeUnit.SECONDS,
            )
            result.text.orEmpty()
        } catch (_: Throwable) {
            ""
        } finally {
            try {
                recognizer.close()
            } catch (_: Throwable) {
                // Ignore recognizer close failures and continue safely.
            }
        }
    }

    private fun evaluateOcrTextQuality(rawText: String, context: OcrContext): OcrQuality {
        val cleanedText = sanitizeOcrText(rawText)
        if (cleanedText.isBlank()) {
            return emptyOcrQuality("empty_after_cleanup")
        }

        val charCount = cleanedText.length
        val words = Regex("\\b[A-Za-z]{2,}\\b").findAll(cleanedText).count()
        val tokens = cleanedText.split(Regex("\\s+")).filter { it.isNotBlank() }
        val readableCount = cleanedText.count { ch -> ocrReadableCharRegex.matches(ch.toString()) }
        val readableRatio = readableCount.toDouble() / max(1, cleanedText.length).toDouble()

        val noisySymbols = cleanedText.count { ch ->
            !ch.isLetterOrDigit() &&
                !ch.isWhitespace() &&
                ".,;:!?-()[]'\"=+/%|".indexOf(ch) < 0
        }
        val noiseRatio = noisySymbols.toDouble() / max(1, cleanedText.length).toDouble()

        val brokenTokens = tokens.count { token ->
            if (token.length < 3) {
                false
            } else {
                val symbolCount = token.count { !it.isLetterOrDigit() }
                symbolCount.toDouble() / token.length.toDouble() > 0.45
            }
        }
        val brokenRatio = brokenTokens.toDouble() / max(1, tokens.size).toDouble()

        val lineCoherence = lineCoherenceScore(cleanedText)
        val wordCompleteness = wordCompletenessScore(tokens)
        val confusionPenalty = characterConfusionPenalty(cleanedText)

        val (contextHeading, headingMatchScore) = selectContextHeading(cleanedText, context)

        val hasFormulaSignal = formulaSignalRegex.containsMatchIn(cleanedText)
        val hasStudySignal = Regex(
            "\\b(is|are|means|refers|defined|process|example|where|because|therefore|formula|equation)\\b",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(cleanedText)

        val lengthScore = min(1.0, charCount / 220.0)
        val wordScore = min(1.0, words / 28.0)
        val readabilityScore = readableRatio.coerceIn(0.0, 1.0)
        val cleanlinessScore = (1.0 - min(1.0, noiseRatio * 2.2)).coerceIn(0.0, 1.0)
        val tokenScore = (1.0 - brokenRatio).coerceIn(0.0, 1.0)

        var score =
            (lengthScore * 0.17) +
                (wordScore * 0.16) +
                (readabilityScore * 0.17) +
                (cleanlinessScore * 0.14) +
                (tokenScore * 0.10) +
                (lineCoherence * 0.14) +
                (wordCompleteness * 0.08) +
                (headingMatchScore * 0.08) -
                (confusionPenalty * 0.12)
        if (hasStudySignal || hasFormulaSignal) {
            score += 0.04
        }
        if (hasFormulaSignal && headingMatchScore >= 0.2) {
            score += 0.03
        }
        score = score.coerceIn(0.0, 1.0)

        val hasMinimumSignal =
            (charCount >= 24 && words >= 4) ||
                (charCount >= 20 && hasFormulaSignal && hasStudySignal)
        var useful =
            hasMinimumSignal &&
                readableRatio >= 0.62 &&
                brokenRatio <= 0.36 &&
                lineCoherence >= 0.40 &&
                wordCompleteness >= 0.44 &&
                score >= OCR_MIN_QUALITY_SCORE
        var rejectionReason: String? = null

        if (!hasMinimumSignal) {
            rejectionReason = "insufficient_content_signal"
        } else if (readableRatio < 0.62) {
            rejectionReason = "low_readability"
        } else if (brokenRatio > 0.36) {
            rejectionReason = "too_many_broken_tokens"
        } else if (lineCoherence < 0.40) {
            rejectionReason = "low_line_coherence"
        } else if (wordCompleteness < 0.44) {
            rejectionReason = "low_word_completeness"
        } else if (score < OCR_MIN_QUALITY_SCORE) {
            rejectionReason = "quality_below_threshold"
        }

        if (hasFormulaSignal) {
            val hasFormulaStudySignal = Regex(
                "\\b(where|equation|formula|variable|ratio|unit|law|theorem|constant|solve|derive)\\b",
                RegexOption.IGNORE_CASE,
            ).containsMatchIn(cleanedText)
            val formulaReady =
                hasFormulaStudySignal &&
                    readableRatio >= 0.66 &&
                    lineCoherence >= 0.50 &&
                    wordCompleteness >= 0.52 &&
                    score >= OCR_FORMULA_MIN_QUALITY_SCORE
            if (!formulaReady) {
                useful = false
                rejectionReason = "formula_content_not_reliable"
            }
        }

        if (
            useful &&
                context.normalizedBaseText.isNotBlank() &&
                headingMatchScore < 0.03 &&
                score < 0.52 &&
                charCount < 60 &&
                !hasStudySignal &&
                !hasFormulaSignal
        ) {
            useful = false
            rejectionReason = "context_match_too_weak"
        }

        return OcrQuality(
            cleanedText = cleanedText,
            score = score,
            useful = useful,
            readableRatio = readableRatio,
            noiseRatio = noiseRatio,
            brokenRatio = brokenRatio,
            lineCoherence = lineCoherence,
            wordCompleteness = wordCompleteness,
            confusionPenalty = confusionPenalty,
            headingMatchScore = headingMatchScore,
            contextHeading = contextHeading,
            formulaSensitive = hasFormulaSignal,
            rejectionReason = if (useful) null else rejectionReason,
        )
    }

    private fun sanitizeOcrText(rawText: String): String {
        if (rawText.isBlank()) {
            return ""
        }

        val repairedInput = rawText
            .replace('\u00A0', ' ')
            .replace("\u2013", "-")
            .replace("\u2014", "-")
            .replace("\u2212", "-")

        val out = mutableListOf<String>()
        val dedupe = mutableSetOf<String>()

        val repairedLines = repairedInput
            .split("\n")
            .map(::repairOcrLine)
            .filter { it.isNotBlank() }
        val mergedLines = mergeWrappedOcrLines(repairedLines)

        mergedLines.forEach { rawLine ->
            val line = rawLine.replace(Regex("\\s+"), " ").trim()
            if (line.length < 3) {
                return@forEach
            }

            val alphaNumericCount = line.count { it.isLetterOrDigit() }
            if (alphaNumericCount < 2) {
                return@forEach
            }

            val symbols = line.count { !it.isLetterOrDigit() && !it.isWhitespace() }
            val symbolRatio = symbols.toDouble() / max(1, line.length).toDouble()
            if (symbolRatio > 0.46) {
                return@forEach
            }

            if (Regex("[^A-Za-z0-9\\s.,;:!?\\-()\\[\\]/=+%]{5,}").containsMatchIn(line)) {
                return@forEach
            }

            val normalized = normalizeForDedupe(line)
            if (!dedupe.add(normalized)) {
                return@forEach
            }

            out.add(line)
        }

        return out.joinToString("\n")
    }

    private fun repairOcrLine(line: String): String {
        if (line.isBlank()) {
            return ""
        }
        var cleaned = line
            .replace(Regex("[\\t\\r]+"), " ")
            .replace(Regex("([|`~_^])\\1{2,}"), "$1")
            .replace(Regex("([A-Za-z]{3,})-\\s+([a-z]{2,})"), "$1$2")
            .replace(Regex("\\s+([,.;:!?\\)])"), "$1")
            .replace(Regex("([\\(\\[\\{])\\s+"), "$1")
            .replace(Regex("\\s+"), " ")
            .trim()

        cleaned = cleaned.replace(
            Regex("\\b([a-z])\\s+([a-z])\\s+([a-z]{2,})\\b"),
            "$1$2$3",
        )

        cleaned = cleaned
            .replace(Regex("^[|`~_^]+"), "")
            .replace(Regex("[|`~_^]+$"), "")
            .trim()

        return cleaned
    }

    private fun mergeWrappedOcrLines(lines: List<String>): List<String> {
        if (lines.isEmpty()) {
            return lines
        }
        val out = mutableListOf<String>()
        for (line in lines) {
            val cleaned = line.trim()
            if (cleaned.isBlank()) {
                continue
            }
            if (out.isEmpty()) {
                out.add(cleaned)
                continue
            }

            val previous = out.last()
            val previousEndsSentence = Regex("[.!?:)]$").containsMatchIn(previous)
            val startsContinuation =
                cleaned.firstOrNull()?.isLowerCase() == true ||
                    cleaned.firstOrNull()?.isDigit() == true ||
                    cleaned.startsWith("=") ||
                    cleaned.startsWith("+") ||
                    cleaned.startsWith("-")
            val shouldMerge =
                ((previous.endsWith(",") || previous.endsWith("-") || !previousEndsSentence) &&
                    startsContinuation &&
                    (previous.length + cleaned.length) <= 240)

            if (shouldMerge) {
                val merged = if (previous.endsWith("-")) {
                    previous.dropLast(1) + cleaned
                } else {
                    "$previous $cleaned"
                }
                out[out.lastIndex] = merged.replace(Regex("\\s+"), " ").trim()
            } else {
                out.add(cleaned)
            }
        }
        return out
    }

    private fun lineCoherenceScore(text: String): Double {
        val lines = text
            .split("\n")
            .map { it.trim() }
            .filter { it.isNotBlank() }
        if (lines.isEmpty()) {
            return 0.0
        }

        var total = 0.0
        lines.forEach { line ->
            val wordCount = Regex("\\b[A-Za-z]{2,}\\b").findAll(line).count()
            val formulaLike = formulaSignalRegex.containsMatchIn(line)
            val symbolNoise = line.count { !it.isLetterOrDigit() && !it.isWhitespace() }
                .toDouble() / max(1, line.length).toDouble()
            var score = 0.0
            score += when {
                wordCount >= 7 -> 0.50
                wordCount >= 3 -> 0.38
                wordCount >= 1 -> 0.22
                else -> 0.0
            }
            if (formulaLike) {
                score += 0.24
            }
            if (line.length in 8..180) {
                score += 0.16
            }
            if (symbolNoise <= 0.24) {
                score += 0.10
            }
            total += score.coerceIn(0.0, 1.0)
        }

        return (total / lines.size.toDouble()).coerceIn(0.0, 1.0)
    }

    private fun wordCompletenessScore(tokens: List<String>): Double {
        if (tokens.isEmpty()) {
            return 0.0
        }
        val complete = tokens.count { token ->
            val nonAlphaNumeric = token.count { !it.isLetterOrDigit() }
            val hasLongRepetition = Regex("(.)\\1{3,}").containsMatchIn(token)
            nonAlphaNumeric <= 1 && !hasLongRepetition
        }
        return (complete.toDouble() / tokens.size.toDouble()).coerceIn(0.0, 1.0)
    }

    private fun characterConfusionPenalty(text: String): Double {
        val confusionPatterns = Regex("(?:[0Oo]{2,}|[1Il|]{2,}|[5Ss]{2,}|[8B]{2,})")
            .findAll(text)
            .count()
        val noisyGlyphs = text.count { it == '|' || it == '`' || it == '~' || it == '^' }
        val glyphPenalty = noisyGlyphs.toDouble() / max(1, text.length).toDouble()
        val patternPenalty = confusionPatterns * 0.06
        return min(0.7, patternPenalty + (glyphPenalty * 1.4)).coerceIn(0.0, 0.7)
    }

    private fun prepareOutputDirectory(
        outputRootPath: String,
        sourceFileName: String,
        sourcePath: String,
    ): File {
        val root = File(outputRootPath, "lockin_extracted_images")
        if (!root.exists()) {
            root.mkdirs()
        }

        val normalizedSource = sourceFileName
            .lowercase(Locale.US)
            .replace(Regex("[^a-z0-9]+"), "_")
            .trim('_')
            .ifBlank { "source" }
        val suffix = ("$sourceFileName|$sourcePath").hashCode().toUInt().toString(16)

        val outputDir = File(root, "${normalizedSource}_$suffix")
        if (outputDir.exists()) {
            outputDir.deleteRecursively()
        }
        outputDir.mkdirs()
        return outputDir
    }

    private fun normalizeMimeType(mimeType: String?): String? {
        val normalized = mimeType?.trim()?.lowercase(Locale.US).orEmpty()
        if (normalized.isBlank()) {
            return null
        }
        return when (normalized) {
            "image/jpg" -> "image/jpeg"
            "image/pjpeg" -> "image/jpeg"
            else -> if (normalized.startsWith("image/")) normalized else null
        }
    }

    private fun detectMimeType(data: ByteArray): String? {
        if (data.size < 12) {
            val snippet = runCatching {
                data.toString(Charsets.UTF_8)
            }.getOrNull()
            if (!snippet.isNullOrBlank() && snippet.contains("<svg", ignoreCase = true)) {
                return "image/svg+xml"
            }
            return null
        }
        val prefixSnippet = runCatching {
            data.copyOfRange(0, min(data.size, 512)).toString(Charsets.UTF_8)
        }.getOrNull()
        if (!prefixSnippet.isNullOrBlank() && prefixSnippet.contains("<svg", ignoreCase = true)) {
            return "image/svg+xml"
        }
        if (
            data[0] == 0x89.toByte() &&
            data[1] == 0x50.toByte() &&
            data[2] == 0x4E.toByte() &&
            data[3] == 0x47.toByte()
        ) {
            return "image/png"
        }
        if (data[0] == 0xFF.toByte() && data[1] == 0xD8.toByte()) {
            return "image/jpeg"
        }
        if (
            data[0] == 0x47.toByte() &&
            data[1] == 0x49.toByte() &&
            data[2] == 0x46.toByte()
        ) {
            return "image/gif"
        }
        if (data[0] == 0x42.toByte() && data[1] == 0x4D.toByte()) {
            return "image/bmp"
        }
        if (
            data[0] == 0x52.toByte() &&
            data[1] == 0x49.toByte() &&
            data[2] == 0x46.toByte() &&
            data[3] == 0x46.toByte() &&
            data[8] == 0x57.toByte() &&
            data[9] == 0x45.toByte() &&
            data[10] == 0x42.toByte() &&
            data[11] == 0x50.toByte()
        ) {
            return "image/webp"
        }
        if (
            (data[0] == 0x49.toByte() && data[1] == 0x49.toByte() && data[2] == 0x2A.toByte()) ||
            (data[0] == 0x4D.toByte() && data[1] == 0x4D.toByte() && data[3] == 0x2A.toByte())
        ) {
            return "image/tiff"
        }
        if (
            data[0] == 0xD7.toByte() &&
            data[1] == 0xCD.toByte() &&
            data[2] == 0xC6.toByte() &&
            data[3] == 0x9A.toByte()
        ) {
            return "image/wmf"
        }
        if (
            data.size >= 44 &&
            data[40] == 0x20.toByte() &&
            data[41] == 0x45.toByte() &&
            data[42] == 0x4D.toByte() &&
            data[43] == 0x46.toByte()
        ) {
            return "image/emf"
        }
        return null
    }

    private fun extensionForMimeType(mimeType: String): String {
        return when (mimeType.lowercase(Locale.US)) {
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            "image/gif" -> "gif"
            "image/bmp" -> "bmp"
            "image/tiff" -> "tif"
            "image/webp" -> "webp"
            else -> "png"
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

    private fun extractPdfBase(file: File): BaseTextExtractionResult {
        return try {
            PDDocument.load(file).use { doc ->
                val stripper = PDFTextStripper().apply {
                    sortByPosition = true
                    lineSeparator = "\n"
                    paragraphEnd = "\n\n"
                }
                val lines = mutableListOf<String>()
                val anchors = LinkedHashMap<String, Int>()

                for (pageNumber in 1..doc.numberOfPages) {
                    val pageText = extractSinglePdfPageText(doc, stripper, pageNumber)
                    if (pageText.isBlank()) {
                        continue
                    }
                    if (lines.isNotEmpty() && lines.last().isNotBlank()) {
                        lines.add("")
                    }
                    anchors["pdf page $pageNumber"] = lines.size
                    lines.addAll(pageText.split("\n"))
                }

                BaseTextExtractionResult(
                    text = lines.joinToString("\n").trim(),
                    anchorLineIndexes = anchors,
                )
            }
        } catch (_: Exception) {
            BaseTextExtractionResult("")
        }
    }

    private fun extractPdf(file: File): String {
        return extractPdfBase(file).text
    }

    private fun extractDocxBase(file: File): BaseTextExtractionResult {
        return try {
            FileInputStream(file).use { input ->
                XWPFDocument(input).use { doc ->
                    val lines = mutableListOf<String>()
                    val anchors = LinkedHashMap<String, Int>()

                    doc.bodyElements.forEachIndexed { index, element ->
                        val bodyIndex = index + 1
                        when (element) {
                            is XWPFParagraph -> {
                                val line = paragraphToLine(element) ?: return@forEachIndexed
                                anchors["docx paragraph $bodyIndex"] = lines.size
                                lines.add(line)
                            }

                            is XWPFTable -> {
                                var tableHasLine = false
                                element.rows.forEachIndexed { rowIndex, row ->
                                    val line = row.tableCells
                                        .mapNotNull { cell ->
                                            cell.text
                                                ?.replace(Regex("\\s+"), " ")
                                                ?.trim()
                                                ?.takeIf { it.isNotEmpty() }
                                        }
                                        .joinToString(" | ")
                                    if (line.isBlank()) {
                                        return@forEachIndexed
                                    }
                                    if (!tableHasLine) {
                                        anchors["docx table $bodyIndex"] = lines.size
                                        tableHasLine = true
                                    }
                                    anchors["docx table $bodyIndex row ${rowIndex + 1}"] =
                                        lines.size
                                    lines.add(line)
                                }
                            }
                        }
                    }

                    doc.headerList.forEachIndexed { headerIndex, header ->
                        header.paragraphs.forEachIndexed { paragraphIndex, paragraph ->
                            val line = paragraphToLine(paragraph) ?: return@forEachIndexed
                            anchors["docx header ${headerIndex + 1} paragraph ${paragraphIndex + 1}"] =
                                lines.size
                            lines.add(line)
                        }
                        header.tables.forEachIndexed { tableIndex, table ->
                            var tableHasLine = false
                            table.rows.forEach { row ->
                                val line = row.tableCells
                                    .mapNotNull { cell ->
                                        cell.text
                                            ?.replace(Regex("\\s+"), " ")
                                            ?.trim()
                                            ?.takeIf { it.isNotEmpty() }
                                    }
                                    .joinToString(" | ")
                                if (line.isBlank()) {
                                    return@forEach
                                }
                                if (!tableHasLine) {
                                    anchors["docx header ${headerIndex + 1} table ${tableIndex + 1}"] =
                                        lines.size
                                    tableHasLine = true
                                }
                                lines.add(line)
                            }
                        }
                    }

                    doc.footerList.forEachIndexed { footerIndex, footer ->
                        footer.paragraphs.forEachIndexed { paragraphIndex, paragraph ->
                            val line = paragraphToLine(paragraph) ?: return@forEachIndexed
                            anchors["docx footer ${footerIndex + 1} paragraph ${paragraphIndex + 1}"] =
                                lines.size
                            lines.add(line)
                        }
                        footer.tables.forEachIndexed { tableIndex, table ->
                            var tableHasLine = false
                            table.rows.forEach { row ->
                                val line = row.tableCells
                                    .mapNotNull { cell ->
                                        cell.text
                                            ?.replace(Regex("\\s+"), " ")
                                            ?.trim()
                                            ?.takeIf { it.isNotEmpty() }
                                    }
                                    .joinToString(" | ")
                                if (line.isBlank()) {
                                    return@forEach
                                }
                                if (!tableHasLine) {
                                    anchors["docx footer ${footerIndex + 1} table ${tableIndex + 1}"] =
                                        lines.size
                                    tableHasLine = true
                                }
                                lines.add(line)
                            }
                        }
                    }

                    BaseTextExtractionResult(
                        text = lines.joinToString("\n").trim(),
                        anchorLineIndexes = anchors,
                    )
                }
            }
        } catch (_: ZipException) {
            BaseTextExtractionResult("")
        } catch (_: Exception) {
            BaseTextExtractionResult("")
        }
    }

    private fun extractDocx(file: File): String {
        return extractDocxBase(file).text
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

    private fun extractPptxBase(file: File): BaseTextExtractionResult {
        return try {
            FileInputStream(file).use { input ->
                XMLSlideShow(input).use { slideshow ->
                    val lines = mutableListOf<String>()
                    val anchors = LinkedHashMap<String, Int>()

                    slideshow.slides.forEachIndexed { index, slide ->
                        val slideLines = slide.shapes
                                .flatMap { shape -> extractShapeTexts(shape) }
                                .map { it.trim() }
                                .filter { it.isNotBlank() }
                        anchors["pptx slide ${index + 1}"] = lines.size
                        if (slideLines.isEmpty()) {
                            return@forEachIndexed
                        }

                        if (lines.isNotEmpty() && lines.last().isNotBlank()) {
                            lines.add("")
                            anchors["pptx slide ${index + 1}"] = lines.size
                        }
                        lines.addAll(slideLines)
                    }

                    BaseTextExtractionResult(
                        text = lines.joinToString("\n").trim(),
                        anchorLineIndexes = anchors,
                    )
                }
            }
        } catch (_: Exception) {
            BaseTextExtractionResult("")
        }
    }

    private fun extractPptx(file: File): String {
        return extractPptxBase(file).text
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

    private fun StringBuilder.appendStructuredDocxBody(doc: XWPFDocument) {
        doc.bodyElements.forEach { element ->
            when (element) {
                is XWPFParagraph -> paragraphToLine(element)?.let { appendLine(it) }
                is XWPFTable -> appendStructuredTable(element)
            }
        }
    }

    private fun StringBuilder.appendStructuredTables(tables: List<XWPFTable>) {
        tables.forEach { table -> appendStructuredTable(table) }
    }

    private fun StringBuilder.appendStructuredTable(table: XWPFTable) {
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

    private fun String.sanitize(ext: String? = null): String {
        if (isEmpty()) {
            return ""
        }
        val structuredCleanup = ext != null && ext in structuredDocumentExtensions
        var cleaned = replace("\u00E2\u20AC\u00A2", "\u2022")
            .replace("\u00E2\u20AC\u201C", "\u2013")
            .replace("\u00E2\u20AC\u201D", "\u2014")
            .replace("\u0000", "")
            .replace(Regex("[\\u0001-\\u0008\\u000B\\u000C\\u000E-\\u001F]"), " ")
            .replace("\r\n", "\n")
            .replace("\r", "\n")
        if (structuredCleanup) {
            cleaned = cleaned.cleanupStructuredDocumentArtifacts()
        }
        return cleaned
            .split("\n")
            .joinToString("\n") { line ->
                normalizeExtractedLine(line, structuredCleanup)
            }
            .replace(Regex("\\n{3,}"), "\n\n")
            .trim()
    }

    private fun normalizeExtractedLine(
        line: String,
        structuredCleanup: Boolean,
    ): String {
        var normalized = line.replace(Regex("[\\t ]+"), " ").trim()
        if (normalized.isEmpty()) {
            return ""
        }
        if (structuredCleanup) {
            normalized = normalized
                .replace(structuredXmlTagRegex, " ")
                .decodeXmlEntities()
                .replace(structuredWhitespaceRegex, " ")
                .trim()
            if (normalized.isEmpty() || shouldRejectStructuredArtifactLine(normalized)) {
                return ""
            }
        }
        return normalized
    }

    private fun String.cleanupStructuredDocumentArtifacts(): String {
        return replace(structuredXmlDeclarationRegex, "\n")
            .replace(structuredXmlCommentRegex, "\n")
            .replace(structuredDoctypeRegex, "\n")
            .replace(structuredSvgBlockRegex, "\n")
            .replace(structuredCdataBoundaryRegex, "")
            .replace(structuredXmlTagRegex, " ")
            .decodeXmlEntities()
    }

    private fun String.decodeXmlEntities(): String {
        return structuredXmlEntityRegex.replace(this) { match ->
            val entity = match.value
            when (entity.lowercase(Locale.ROOT)) {
                "&nbsp;" -> " "
                "&amp;" -> "&"
                "&lt;" -> "<"
                "&gt;" -> ">"
                "&quot;" -> "\""
                "&apos;" -> "'"
                else -> decodeNumericEntity(entity) ?: entity
            }
        }
    }

    private fun decodeNumericEntity(entity: String): String? {
        val normalized = entity.lowercase(Locale.ROOT)
        val codePoint = when {
            normalized.startsWith("&#x") && normalized.endsWith(";") ->
                normalized.substring(3, normalized.length - 1).toIntOrNull(16)
            normalized.startsWith("&#") && normalized.endsWith(";") ->
                normalized.substring(2, normalized.length - 1).toIntOrNull()
            else ->
                null
        } ?: return null
        return runCatching {
            String(Character.toChars(codePoint))
        }.getOrNull()
    }

    private fun shouldRejectStructuredArtifactLine(line: String): Boolean {
        val trimmed = line.trim()
        if (trimmed.isEmpty()) {
            return false
        }
        val lowered = trimmed.lowercase(Locale.ROOT)
        if (lowered.startsWith("<?xml") || lowered.startsWith("<svg") || lowered.startsWith("<path")) {
            return true
        }
        if (structuredResidualMarkupRegex.containsMatchIn(trimmed)) {
            return true
        }

        val naturalWordCount = structuredNaturalWordRegex.findAll(trimmed).count()
        val attributeMatches = structuredAttributeRegex.findAll(trimmed).count()
        val symbolHeavyRatio = symbolHeavyRatio(trimmed)

        if (attributeMatches >= 2) {
            return true
        }
        if (attributeMatches == 1 && naturalWordCount < 3 && symbolHeavyRatio > 0.18) {
            return true
        }
        if (structuredPackageMetadataRegex.containsMatchIn(trimmed)) {
            return true
        }
        if (structuredCoordinateBlobRegex.containsMatchIn(trimmed) && naturalWordCount < 3) {
            return true
        }
        if (looksLikeVectorPathData(trimmed) && naturalWordCount < 3) {
            return true
        }
        if (symbolHeavyRatio > 0.32 && naturalWordCount < 3) {
            return true
        }
        return false
    }

    private fun looksLikeVectorPathData(line: String): Boolean {
        val trimmed = line.trim()
        if (trimmed.length < 24 || !structuredVectorOnlyRegex.matches(trimmed)) {
            return false
        }
        val commandCount = structuredVectorCommandRegex.findAll(trimmed).count()
        val digitCount = structuredDigitRegex.findAll(trimmed).count()
        return commandCount >= 2 && digitCount >= 4
    }

    private fun symbolHeavyRatio(line: String): Double {
        val significantChars = line.count { !it.isWhitespace() }
        if (significantChars == 0) {
            return 0.0
        }
        val symbolChars = line.count { char ->
            !char.isWhitespace() && !char.isLetterOrDigit()
        }
        return symbolChars.toDouble() / significantChars.toDouble()
    }

    internal fun debugResolveStructuredSourceOrderKeyForTest(sourceTag: String): Int? {
        return resolveStructuredSourceOrderKey(sourceTag)
    }

    internal fun debugSanitizeExtractedTextForTest(text: String, ext: String): String {
        return text.sanitize(ext)
    }

    internal fun debugResolveSourceTagAnchorIndexForTest(
        baseLines: List<String>,
        sourceTag: String,
        anchorLineIndexes: Map<String, Int>,
    ): Int {
        return resolveSourceTagAnchorIndex(baseLines, sourceTag, anchorLineIndexes)
    }

    internal fun debugResolveOpenXmlTargetPathForTest(
        basePartPath: String,
        target: String,
    ): String? {
        return resolveOpenXmlTargetPath(basePartPath, target)
    }

    internal fun debugBuildDocxMediaSourceTagHintsForTest(file: File): Map<String, String> {
        return buildDocxMediaSourceTagHints(file)
    }

    internal fun debugBuildPptxMediaSourceTagHintsForTest(file: File): Map<String, String> {
        return buildPptxMediaSourceTagHints(file)
    }
}
