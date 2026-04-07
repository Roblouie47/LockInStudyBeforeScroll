package com.lockin.app.util

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.media.ExifInterface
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
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.nio.charset.Charset
import java.nio.charset.StandardCharsets
import java.util.LinkedHashMap
import java.util.Locale
import java.util.concurrent.TimeUnit
import java.util.zip.ZipException
import kotlin.math.max
import kotlin.math.min

object DocumentTextExtractor {
    private const val MAX_PLAIN_TEXT_BYTES = 5 * 1024 * 1024
    private const val MAX_BINARY_DOC_BYTES = 20 * 1024 * 1024
    private const val MAX_EMBEDDED_IMAGE_BYTES = 8 * 1024 * 1024
    private const val MAX_TOTAL_EMBEDDED_IMAGE_BYTES = 24 * 1024 * 1024
    private const val MAX_EMBEDDED_IMAGES = 32
    private const val MAX_OCR_IMAGES_PER_FILE = 18
    private const val MAX_OCR_TEXT_CHARS = 64 * 1024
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
                    "ocr_diagnostics" to emptyMap<String, Any?>(),
                )
            }

            val ext = resolveExtension(file, fileNameHint)
            if ((ext == "pdf" || ext == "docx" || ext == "docm" || ext == "doc" || ext == "pptx" || ext == "pptm" || ext == "ppt") && file.length() > MAX_BINARY_DOC_BYTES) {
                return mapOf(
                    "text" to "",
                    "ocr_diagnostics" to emptyMap<String, Any?>(),
                )
            }
            val baseText = when (ext) {
                "txt", "md" -> extractPlainText(file)
                "pdf" -> extractPdf(file)
                "docx" -> extractDocx(file)
                "docm" -> extractDocx(file)
                "doc" -> extractDoc(file)
                "pptx" -> extractPptx(file)
                "pptm" -> extractPptx(file)
                "ppt" -> extractPpt(file)
                in standaloneImageExtensions -> ""
                else -> extractPlainText(file)
            }

            val ocrResult = extractOcrBlocks(file, ext, baseText)
            mapOf(
                "text" to mergeDigitalAndOcrText(baseText, ocrResult.blocks).sanitize(),
                "ocr_diagnostics" to ocrResult.diagnostics,
            )
        } catch (_: Throwable) {
            mapOf(
                "text" to "",
                "ocr_diagnostics" to emptyMap<String, Any?>(),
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
                // For structured docs, OCR text is merged in extractDetailed();
                // do not surface embedded images as a separate extracted output.
                in standaloneImageExtensions -> extractStandaloneImage(file, ext)
                else -> emptyList()
            }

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
            val image = toEmbeddedImage(
                data = bytes,
                preferredMimeType = mimeTypeForStandaloneExtension(ext),
                sourceTag = "standalone image: ${file.name}",
            ) ?: return emptyList()
            listOf(image)
        } catch (_: Throwable) {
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
        return try {
            PDDocument.load(file).use { document ->
                val images = mutableListOf<EmbeddedImage>()
                val pages = document.pages
                for ((pageIndex, page) in pages.withIndex()) {
                    collectPdfResourceImages(
                        resources = page.resources,
                        sink = images,
                        depth = 0,
                        sourcePrefix = "PDF page ${pageIndex + 1}",
                    )
                    if (images.size >= MAX_EMBEDDED_IMAGES) {
                        break
                    }
                }
                images
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun collectPdfResourceImages(
        resources: PDResources?,
        sink: MutableList<EmbeddedImage>,
        depth: Int,
        sourcePrefix: String,
    ) {
        if (resources == null || depth > MAX_PDF_RESOURCE_DEPTH || sink.size >= MAX_EMBEDDED_IMAGES) {
            return
        }

        val names: Iterable<COSName> = try {
            resources.xObjectNames
        } catch (_: Throwable) {
            return
        }

        for (name in names) {
            if (sink.size >= MAX_EMBEDDED_IMAGES) {
                break
            }

            val xObject = try {
                resources.getXObject(name)
            } catch (_: Throwable) {
                null
            } ?: continue

            when (xObject) {
                is PDImageXObject -> {
                    val bitmap = try {
                        xObject.image
                    } catch (_: Throwable) {
                        null
                    } ?: continue
                    val bytes = bitmapToPng(bitmap) ?: continue
                    val image = toEmbeddedImage(
                        data = bytes,
                        preferredMimeType = "image/png",
                        sourceTag = "$sourcePrefix image ${sink.size + 1}",
                    ) ?: continue
                    addEmbeddedImage(sink, image)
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
        return try {
            FileInputStream(file).use { input ->
                XWPFDocument(input).use { document ->
                    val images = mutableListOf<EmbeddedImage>()
                    document.allPictures.forEach { picture ->
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            return@forEach
                        }
                        val data = picture.data ?: return@forEach
                        val image = toEmbeddedImage(
                            data = data,
                            sourceTag = "DOCX image ${images.size + 1}",
                        ) ?: return@forEach
                        addEmbeddedImage(images, image)
                    }
                    images
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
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
                        } ?: return@forEach
                        val image = toEmbeddedImage(
                            data = data,
                            sourceTag = "DOC image ${images.size + 1}",
                        ) ?: return@forEach
                        addEmbeddedImage(images, image)
                    }
                    images
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun extractPptxImages(file: File): List<EmbeddedImage> {
        return try {
            FileInputStream(file).use { input ->
                XMLSlideShow(input).use { slideshow ->
                    val images = mutableListOf<EmbeddedImage>()
                    slideshow.pictureData.forEach { picture ->
                        if (images.size >= MAX_EMBEDDED_IMAGES) {
                            return@forEach
                        }
                        val data = picture.data ?: return@forEach
                        val image = toEmbeddedImage(
                            data = data,
                            sourceTag = "PPTX image ${images.size + 1}",
                        ) ?: return@forEach
                        addEmbeddedImage(images, image)
                    }
                    images
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun extractPptImages(file: File): List<EmbeddedImage> {
        return try {
            FileInputStream(file).use { input ->
                HSLFSlideShow(input).use { slideshow ->
                    val images = mutableListOf<EmbeddedImage>()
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
                        } ?: return@forEach
                        val image = toEmbeddedImage(
                            data = data,
                            sourceTag = "PPT image ${images.size + 1}",
                        ) ?: return@forEach
                        addEmbeddedImage(images, image)
                    }
                    images
                }
            }
        } catch (_: Exception) {
            emptyList()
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

    private fun toEmbeddedImage(
        data: ByteArray,
        preferredMimeType: String? = null,
        sourceTag: String,
    ): EmbeddedImage? {
        if (data.isEmpty() || data.size > MAX_EMBEDDED_IMAGE_BYTES) {
            return null
        }

        val mimeType = normalizeMimeType(preferredMimeType) ?: detectMimeType(data) ?: return null
        val (width, height) = decodeDimensions(data) ?: return null
        if (width <= 0 || height <= 0) {
            return null
        }

        return EmbeddedImage(
            bytes = data,
            mimeType = mimeType,
            width = width,
            height = height,
            sourceTag = sourceTag,
        )
    }

    private fun decodeDimensions(data: ByteArray): Pair<Int, Int>? {
        return try {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(data, 0, data.size, options)
            if (options.outWidth <= 0 || options.outHeight <= 0) {
                null
            } else {
                options.outWidth to options.outHeight
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun addEmbeddedImage(
        sink: MutableList<EmbeddedImage>,
        image: EmbeddedImage,
    ): Boolean {
        if (sink.size >= MAX_EMBEDDED_IMAGES) {
            return false
        }
        val imageHash = image.bytes.contentHashCode()
        val duplicate = sink.any {
            it.bytes.size == image.bytes.size &&
                it.bytes.contentHashCode() == imageHash
        }
        if (duplicate) {
            return false
        }
        val currentTotal = sink.sumOf { it.bytes.size.toLong() }
        val nextTotal = currentTotal + image.bytes.size.toLong()
        if (nextTotal > MAX_TOTAL_EMBEDDED_IMAGE_BYTES) {
            return false
        }
        sink.add(image)
        return true
    }

    private fun mergeDigitalAndOcrText(baseText: String, ocrBlocks: List<OcrBlock>): String {
        val trimmedBase = baseText.trim()
        if (ocrBlocks.isEmpty()) {
            return trimmedBase
        }

        val out = StringBuilder()
        if (trimmedBase.isNotEmpty()) {
            out.append(trimmedBase).append("\n\n")
        }

        val grouped = LinkedHashMap<String, MutableList<OcrBlock>>()
        val ungrouped = mutableListOf<OcrBlock>()
        ocrBlocks.forEach { block ->
            val heading = block.contextHeading?.trim().orEmpty()
            if (heading.isEmpty()) {
                ungrouped.add(block)
            } else {
                grouped.getOrPut(heading) { mutableListOf() }.add(block)
            }
        }

        grouped.entries.forEach { (heading, blocks) ->
            out.appendLine(heading)
            out.appendLine()
            blocks.sortedByDescending { it.qualityScore }.forEach { block ->
                out.appendLine(block.text)
                out.appendLine()
            }
        }

        if (ungrouped.isNotEmpty()) {
            ungrouped.sortedByDescending { it.qualityScore }.forEach { block ->
                out.appendLine(block.text)
                out.appendLine()
            }
        }

        return out.toString().trim()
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
                    "images_total" to 0,
                    "images_processed" to 0,
                    "images_with_usable_ocr" to 0,
                    "images_rejected_noisy" to 0,
                    "ocr_text_accepted_chars" to 0,
                    "ocr_text_rejected_chars" to 0,
                    "average_accepted_quality_score" to 0.0,
                    "accepted_sources" to emptyList<Map<String, Any?>>(),
                    "rejected_sources" to emptyList<Map<String, Any?>>(),
                    "has_digital_text" to context.normalizedBaseText.isNotBlank(),
                ),
            )
        }

        val standaloneImagePath = if (ext in standaloneImageExtensions) {
            file.absolutePath
        } else {
            null
        }
        return extractOcrBlocksFromImages(
            images = images,
            standaloneImagePath = standaloneImagePath,
            context = context,
        )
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
    ): OcrExtractionResult {
        val blocks = mutableListOf<OcrBlock>()
        val dedupe = mutableSetOf<String>()
        val acceptedSources = mutableListOf<Map<String, Any?>>()
        val rejectedSources = mutableListOf<Map<String, Any?>>()
        var totalChars = 0
        var rejectedChars = 0
        var processedImages = 0

        fun addRejected(
            image: EmbeddedImage,
            quality: OcrQuality,
            reason: String,
            overlapWithDigital: Double = 0.0,
        ) {
            rejectedChars += quality.cleanedText.length
            if (rejectedSources.size < OCR_MAX_REJECTED_SOURCE_DIAGNOSTICS) {
                rejectedSources.add(
                    mapOf(
                        "source_tag" to image.sourceTag,
                        "context_heading" to quality.contextHeading,
                        "quality_score" to quality.score,
                        "heading_match_score" to quality.headingMatchScore,
                        "formula_sensitive" to quality.formulaSensitive,
                        "overlap_with_digital" to overlapWithDigital,
                        "reason" to reason,
                    ),
                )
            }
        }

        for (image in images) {
            if (blocks.size >= MAX_OCR_IMAGES_PER_FILE || totalChars >= MAX_OCR_TEXT_CHARS) {
                break
            }

            processedImages += 1

            val quality = runOcrForImage(
                image = image,
                standaloneImagePath = standaloneImagePath,
                context = context,
            )

            if (!quality.useful) {
                addRejected(
                    image = image,
                    quality = quality,
                    reason = quality.rejectionReason ?: "quality_gate",
                )
                continue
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

            if (quality.formulaSensitive && quality.score < OCR_FORMULA_MIN_QUALITY_SCORE) {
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

            val remaining = MAX_OCR_TEXT_CHARS - totalChars
            if (remaining <= 0) {
                break
            }

            val boundedText = if (block.text.length > remaining) {
                block.text.substring(0, remaining).trim()
            } else {
                block.text
            }
            if (boundedText.length < 16) {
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
                        "context_heading" to quality.contextHeading,
                        "quality_score" to quality.score,
                        "heading_match_score" to quality.headingMatchScore,
                        "formula_sensitive" to quality.formulaSensitive,
                        "overlap_with_digital" to overlapWithDigital,
                    ),
                )
            }
        }

        val averageScore = if (blocks.isEmpty()) {
            0.0
        } else {
            blocks.sumOf { it.qualityScore } / blocks.size.toDouble()
        }

        return OcrExtractionResult(
            blocks = blocks,
            diagnostics = mapOf(
                "images_total" to min(images.size, MAX_OCR_IMAGES_PER_FILE),
                "images_processed" to processedImages,
                "images_with_usable_ocr" to blocks.size,
                "images_rejected_noisy" to max(0, processedImages - blocks.size),
                "ocr_text_accepted_chars" to totalChars,
                "ocr_text_rejected_chars" to rejectedChars,
                "average_accepted_quality_score" to averageScore,
                "accepted_sources" to acceptedSources,
                "rejected_sources" to rejectedSources,
                "has_digital_text" to context.normalizedBaseText.isNotBlank(),
                "quality_threshold" to OCR_MIN_QUALITY_SCORE,
                "formula_quality_threshold" to OCR_FORMULA_MIN_QUALITY_SCORE,
            ),
        )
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
        }

        val preprocessed = preprocessBitmapForOcr(decoded)
        if (preprocessed !== decoded) {
            decoded.recycle()
        }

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
        return try {
            BitmapFactory.decodeByteArray(data, 0, data.size)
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

    private fun preprocessBitmapForOcr(bitmap: Bitmap): Bitmap {
        val resized = normalizeBitmapSize(bitmap)
        val contrasted = createContrastEnhancedBitmap(resized)
        if (contrasted !== resized) {
            resized.recycle()
        }
        return contrasted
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
                headingMatchScore < 0.06 &&
                score < 0.66 &&
                charCount < 120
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
            return null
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
