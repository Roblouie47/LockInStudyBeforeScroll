package com.lockin.app.util

import android.graphics.Bitmap
import android.graphics.BitmapFactory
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
import java.util.Locale
import java.util.zip.ZipException

object DocumentTextExtractor {
    private const val MAX_PLAIN_TEXT_BYTES = 5 * 1024 * 1024
    private const val MAX_BINARY_DOC_BYTES = 20 * 1024 * 1024
    private const val MAX_EMBEDDED_IMAGE_BYTES = 8 * 1024 * 1024
    private const val MAX_TOTAL_EMBEDDED_IMAGE_BYTES = 24 * 1024 * 1024
    private const val MAX_EMBEDDED_IMAGES = 32
    private const val MAX_PDF_RESOURCE_DEPTH = 5

    private data class EmbeddedImage(
        val bytes: ByteArray,
        val mimeType: String,
        val width: Int,
        val height: Int,
    )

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
                )
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun extractPdfImages(file: File): List<EmbeddedImage> {
        return try {
            PDDocument.load(file).use { document ->
                val images = mutableListOf<EmbeddedImage>()
                val pages = document.pages
                for (page in pages) {
                    collectPdfResourceImages(page.resources, images, depth = 0)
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
                    val image = toEmbeddedImage(bytes, preferredMimeType = "image/png") ?: continue
                    addEmbeddedImage(sink, image)
                }

                is PDFormXObject -> collectPdfResourceImages(
                    xObject.resources,
                    sink,
                    depth = depth + 1,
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
                        val image = toEmbeddedImage(data) ?: return@forEach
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
                        val image = toEmbeddedImage(data) ?: return@forEach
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
                        val image = toEmbeddedImage(data) ?: return@forEach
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
                        val image = toEmbeddedImage(data) ?: return@forEach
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
