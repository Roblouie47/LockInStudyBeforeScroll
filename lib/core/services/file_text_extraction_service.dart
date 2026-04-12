import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

import '../models/models.dart';
import 'native_channel_service.dart';

class FileTextExtractionService {
  FileTextExtractionService._();

  static const int _maxProcessableFileBytes = 20 * 1024 * 1024;
  static const int _maxExtractedChars = 200000;
  static const int _maxExtractedImages = 32;

  static Map<String, Object?> _lastExtractionDiagnostics =
      const <String, Object?>{};

  static Map<String, Object?> get lastExtractionDiagnostics =>
      Map<String, Object?>.from(_lastExtractionDiagnostics);

  static void _logExtractionStage(
    String stage, {
    String? path,
    String? ext,
    Map<String, Object?> details = const <String, Object?>{},
  }) {
    developer.log(
      'stage=$stage path=${path ?? ''} ext=${ext ?? ''} details=$details',
      name: 'FileTextExtractionService',
    );
  }

  static const Set<String> _standaloneImageExtensions = {
    'png',
    'jpg',
    'jpeg',
    'webp',
    'bmp',
    'gif',
    'tif',
    'tiff',
  };

  static const Set<String> _textLikeExtensions = {
    'txt',
    'md',
    'csv',
    'json',
    'yaml',
    'yml',
    'xml',
    'html',
    'htm',
    'log',
    'rtf',
    'tsv',
    'ini',
    'cfg',
    'text',
  };

  static final List<String Function(List<int>)> _textDecoders = [
    (bytes) => utf8.decode(bytes, allowMalformed: true),
    (bytes) => latin1.decode(bytes, allowInvalid: true),
  ];

  static final RegExp _readableCharPattern = RegExp(
    "[A-Za-z0-9\\s\\.,;:!\\?\\-\\(\\)/\\[\\]\"'\\u2022\\u25E6\\u25AA\\u25B8\\u25BA\\u2013\\u2014=|~>]",
  );

  static const Map<String, String> _artifactReplacements = {
    'â€¢': '\u2022',
    'â€“': '\u2013',
    'â€”': '\u2014',
    'â€˜': "'",
    'â€™': "'",
    'â€œ': '"',
    'â€': '"',
  };

  static final RegExp _xmlDeclarationPattern = RegExp(
    r'<\?(?:xml|mso-application)[\s\S]*?\?>',
    caseSensitive: false,
  );
  static final RegExp _xmlCommentPattern = RegExp(r'<!--[\s\S]*?-->');
  static final RegExp _doctypePattern = RegExp(
    r'<!DOCTYPE[\s\S]*?>',
    caseSensitive: false,
  );
  static final RegExp _cdataBoundaryPattern = RegExp(
    r'<!\[CDATA\[|\]\]>',
    caseSensitive: false,
  );
  static final RegExp _svgBlockPattern = RegExp(
    r'<svg\b[\s\S]*?</svg>',
    caseSensitive: false,
  );
  static final RegExp _xmlTagPattern = RegExp(
    r'</?[A-Za-z_][\w:.-]*(?:\s[^<>]*)?>',
    caseSensitive: false,
  );
  static final RegExp _residualMarkupPattern = RegExp(
    r'<\s*/?\s*[A-Za-z_!?][^>]*>',
    caseSensitive: false,
  );
  static final RegExp _structuredAttributePattern = RegExp(
    r'\b(?:xmlns(?:\:\w+)?|viewBox|preserveAspectRatio|fill(?:-opacity|-rule)?|stroke(?:-width|-linecap|-linejoin|-miterlimit|-dasharray|-dashoffset|-opacity)?|transform|clip-path|xlink:href|font-family|font-size|font-weight|opacity|gradientUnits|gradientTransform|spreadMethod|marker-(?:start|mid|end)|patternUnits|patternTransform|baseProfile|version)\s*=',
    caseSensitive: false,
  );
  static final RegExp _coordinateBlobPattern = RegExp(
    r'(?:[-+]?\d*\.?\d+(?:e[-+]?\d+)?[, ]+){6,}[-+]?\d*\.?\d+(?:e[-+]?\d+)?',
    caseSensitive: false,
  );
  static final RegExp _naturalWordPattern = RegExp(
    r"\b[A-Za-z]{2,}[A-Za-z0-9'/-]*\b",
  );
  static final RegExp _packageMetadataPattern = RegExp(
    r'(?:\[content_types\]\.xml|_rels/|docprops/|openxmlformats\.org|officedocument/2006/relationships|word/media/|ppt/media/)',
    caseSensitive: false,
  );
  static final RegExp _vectorCommandOnlyPattern = RegExp(
    r'^[MmLlHhVvCcSsQqTtAaZz0-9,\.\-\s]+$',
  );
  static final RegExp _vectorCommandPattern = RegExp(r'[MmLlHhVvCcSsQqTtAaZz]');
  static final RegExp _digitPattern = RegExp(r'\d');
  static final RegExp _xmlEntityPattern = RegExp(
    r'&(?:nbsp|amp|lt|gt|quot|apos);|&#x?[0-9A-Fa-f]+;',
    caseSensitive: false,
  );
  static final RegExp _alphanumericPattern = RegExp(r'[A-Za-z0-9]');

  static Future<String> extractTextFromFile(
    String path, {
    String? fileNameHint,
  }) async {
    _lastExtractionDiagnostics = const <String, Object?>{};
    final source = File(path);
    if (!await source.exists()) {
      return '';
    }
    if (await source.length() > _maxProcessableFileBytes) {
      return '';
    }

    var ext = _resolveExtension(path, fileNameHint: fileNameHint);
    // Only sniff when extension is missing/unknown, not for clearly text-like files.
    if (ext.isEmpty ||
        (!_isStructuredExtension(ext) && !_textLikeExtensions.contains(ext))) {
      final sniffed = await _sniffStructuredExtension(path);
      if (sniffed.isNotEmpty) {
        ext = sniffed;
      }
    }
    _logExtractionStage(
      'file_type_detected',
      path: path,
      ext: ext,
      details: <String, Object?>{
        'file_name_hint': fileNameHint ?? '',
        'is_structured_document': _isStructuredExtension(ext),
      },
    );

    final nativeDetailed = await _safeNativeExtractDetailed(
      path,
      fileNameHint: fileNameHint,
      ext: ext,
    );
    final nativeDetailedText = nativeDetailed?.text ?? '';
    final nativeDetailedDiagnostics =
        nativeDetailed?.diagnostics ?? const <String, Object?>{};
    final shouldAttemptStructuredRecovery = nativeDetailed != null
        ? _shouldAttemptStructuredDocumentRecovery(
            ext: ext,
            nativeText: nativeDetailedText,
            nativeDiagnostics: nativeDetailedDiagnostics,
          )
        : false;
    _logExtractionStage(
      'normal_text_extraction_completed',
      path: path,
      ext: ext,
      details: <String, Object?>{
        'native_detailed_available': nativeDetailed != null,
        'native_detailed_text_chars': nativeDetailedText.length,
        'native_diagnostics_keys': nativeDetailedDiagnostics.keys.join(','),
        'should_attempt_structured_recovery': shouldAttemptStructuredRecovery,
      },
    );
    if (nativeDetailed != null) {
      if (nativeDetailedDiagnostics.isNotEmpty) {
        _setLastExtractionDiagnostics(nativeDetailedDiagnostics);
      }
      if (nativeDetailedText.isNotEmpty && !shouldAttemptStructuredRecovery) {
        _logExtractionStage(
          'final_text_ready',
          path: path,
          ext: ext,
          details: <String, Object?>{
            'result_source': 'native_detailed',
            'final_text_chars': nativeDetailedText.length,
          },
        );
        return nativeDetailedText;
      }
    }

    final native = await _safeNativeExtract(
      path,
      fileNameHint: fileNameHint,
      ext: ext,
    );
    final structuredRecoveryTrigger = _structuredDocumentRecoveryTrigger(
      ext: ext,
      nativeDetailed: nativeDetailed,
      nativeDetailedDiagnostics: nativeDetailedDiagnostics,
      nativeBasicText: native,
    );
    _logExtractionStage(
      'native_basic_extraction_completed',
      path: path,
      ext: ext,
      details: <String, Object?>{
        'native_basic_text_chars': native.length,
        'structured_recovery_trigger': structuredRecoveryTrigger,
      },
    );
    if (native.isNotEmpty && structuredRecoveryTrigger.isEmpty) {
      if (_lastExtractionDiagnostics.isEmpty) {
        _setLastExtractionDiagnostics(<String, Object?>{
          'native_ocr_pipeline_used': true,
          'native_diagnostics_available': false,
        });
      }
      _logExtractionStage(
        'final_text_ready',
        path: path,
        ext: ext,
        details: <String, Object?>{
          'result_source': 'native_basic',
          'final_text_chars': native.length,
        },
      );
      return native;
    }

    if (_isStructuredExtension(ext) && structuredRecoveryTrigger.isNotEmpty) {
      _logExtractionStage(
        'structured_recovery_started',
        path: path,
        ext: ext,
        details: <String, Object?>{
          'recovery_trigger': structuredRecoveryTrigger,
        },
      );
      final structuredRecovery = await _recoverStructuredDocumentText(
        path,
        ext: ext,
        fileNameHint: fileNameHint,
        primaryTextCandidates: <String>[nativeDetailedText, native],
        recoveryTrigger: structuredRecoveryTrigger,
      );
      if (structuredRecovery.text.isNotEmpty) {
        _setLastExtractionDiagnostics(
          _mergeDiagnostics(
            nativeDetailedDiagnostics,
            structuredRecovery.diagnostics,
          ),
        );
        _logExtractionStage(
          'final_text_ready',
          path: path,
          ext: ext,
          details: <String, Object?>{
            'result_source': 'structured_document_recovery',
            'final_text_chars': structuredRecovery.text.length,
          },
        );
        return structuredRecovery.text;
      }
    }

    if (ext == 'docx' || ext == 'docm') {
      final docx = await _extractFromDocx(path);
      if (docx.isNotEmpty) {
        _setLastExtractionDiagnostics(<String, Object?>{
          'native_ocr_pipeline_used': false,
          'fallback_source': 'docx_xml',
        });
        _logExtractionStage(
          'final_text_ready',
          path: path,
          ext: ext,
          details: <String, Object?>{
            'result_source': 'docx_xml_fallback',
            'final_text_chars': docx.length,
          },
        );
        return docx;
      }
    }

    if (ext == 'pptx' || ext == 'pptm') {
      final pptx = await _extractFromPptx(path);
      if (pptx.isNotEmpty) {
        _setLastExtractionDiagnostics(<String, Object?>{
          'native_ocr_pipeline_used': false,
          'fallback_source': 'pptx_xml',
        });
        _logExtractionStage(
          'final_text_ready',
          path: path,
          ext: ext,
          details: <String, Object?>{
            'result_source': 'pptx_xml_fallback',
            'final_text_chars': pptx.length,
          },
        );
        return pptx;
      }
    }

    if (_textLikeExtensions.contains(ext)) {
      final text = await _extractFromTextFile(path);
      if (text.isNotEmpty) {
        _setLastExtractionDiagnostics(<String, Object?>{
          'native_ocr_pipeline_used': false,
          'fallback_source': 'text_decoder',
        });
        _logExtractionStage(
          'final_text_ready',
          path: path,
          ext: ext,
          details: <String, Object?>{
            'result_source': 'text_decoder_fallback',
            'final_text_chars': text.length,
          },
        );
        return text;
      }
    }

    final generic = await _extractGenericReadableText(path, ext: ext);
    if (generic.isNotEmpty) {
      _setLastExtractionDiagnostics(<String, Object?>{
        'native_ocr_pipeline_used': false,
        'fallback_source': 'generic_readable_text',
      });
    }
    _logExtractionStage(
      generic.isNotEmpty ? 'final_text_ready' : 'final_text_unavailable',
      path: path,
      ext: ext,
      details: <String, Object?>{
        'result_source': generic.isNotEmpty
            ? 'generic_readable_text_fallback'
            : 'none',
        'final_text_chars': generic.length,
      },
    );
    return generic;
  }

  static Future<List<ExtractedImageModel>> extractImagesFromFile(
    String path, {
    String? fileNameHint,
    String? sourceFileName,
  }) async {
    final source = File(path);
    if (!await source.exists()) {
      return const <ExtractedImageModel>[];
    }
    if (await source.length() > _maxProcessableFileBytes) {
      return const <ExtractedImageModel>[];
    }

    var ext = _resolveExtension(path, fileNameHint: fileNameHint);
    if (ext.isEmpty ||
        (!_isStructuredExtension(ext) &&
            !_standaloneImageExtensions.contains(ext))) {
      final sniffed = await _sniffStructuredExtension(path);
      if (sniffed.isNotEmpty) {
        ext = sniffed;
      }
    }

    // For structured documents, embedded-image OCR text is merged into
    // extractTextFromFile. Do not expose raw extracted image assets separately.
    if (_isStructuredExtension(ext)) {
      return const <ExtractedImageModel>[];
    }

    final normalizedSourceFileName =
        (sourceFileName?.trim().isNotEmpty ?? false)
        ? sourceFileName!.trim()
        : (fileNameHint?.trim().isNotEmpty ?? false)
        ? fileNameHint!.trim()
        : _fileNameFromPath(path);

    final native = await _safeNativeExtractImages(
      path,
      fileNameHint: fileNameHint,
      sourceFileName: normalizedSourceFileName,
    );
    if (native.isNotEmpty) {
      return _normalizeExtractedImages(
        native,
        enforcedSourceFileName: normalizedSourceFileName,
      );
    }

    if (_standaloneImageExtensions.contains(ext)) {
      final file = File(path);
      if (!await file.exists()) {
        return const <ExtractedImageModel>[];
      }
      return <ExtractedImageModel>[
        ExtractedImageModel(
          path: file.path,
          sourceFileName: normalizedSourceFileName,
          mimeType: _mimeTypeFromExtension(ext),
        ),
      ];
    }

    return const <ExtractedImageModel>[];
  }

  static Future<String> _safeNativeExtract(
    String path, {
    String? fileNameHint,
    String? ext,
  }) async {
    try {
      final text = await NativeChannelService.extractTextFromFile(
        path,
        fileNameHint: fileNameHint,
      );
      return _normalize(text, ext: ext);
    } on PlatformException {
      return '';
    } catch (_) {
      return '';
    }
  }

  static Future<_NativeTextExtractionResult?> _safeNativeExtractDetailed(
    String path, {
    String? fileNameHint,
    String? ext,
  }) async {
    try {
      final payload = await NativeChannelService.extractTextFromFileDetailed(
        path,
        fileNameHint: fileNameHint,
      );

      final text = _normalize('${payload['text'] ?? ''}', ext: ext);
      final diagnosticsRaw = payload['ocr_diagnostics'];
      final diagnostics = diagnosticsRaw is Map
          ? Map<String, Object?>.from(diagnosticsRaw)
          : const <String, Object?>{};

      if (text.isEmpty && diagnostics.isEmpty) {
        return null;
      }

      return _NativeTextExtractionResult(text: text, diagnostics: diagnostics);
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static void _setLastExtractionDiagnostics(Map<String, Object?> diagnostics) {
    if (diagnostics.isEmpty) {
      _lastExtractionDiagnostics = const <String, Object?>{};
      return;
    }
    _lastExtractionDiagnostics = Map<String, Object?>.from(diagnostics);
  }

  static Future<List<ExtractedImageModel>> _safeNativeExtractImages(
    String path, {
    String? fileNameHint,
    String? sourceFileName,
  }) async {
    try {
      final images = await NativeChannelService.extractImagesFromFile(
        path,
        fileNameHint: fileNameHint,
        sourceFileName: sourceFileName,
      );
      return _normalizeExtractedImages(
        images,
        enforcedSourceFileName: sourceFileName,
      );
    } on PlatformException {
      return const <ExtractedImageModel>[];
    } catch (_) {
      return const <ExtractedImageModel>[];
    }
  }

  static bool _shouldAttemptStructuredDocumentRecovery({
    required String ext,
    required String nativeText,
    required Map<String, Object?> nativeDiagnostics,
  }) {
    if (!_isStructuredExtension(ext)) {
      return false;
    }
    if (nativeText.trim().isEmpty) {
      return true;
    }
    if (nativeDiagnostics.isEmpty) {
      return true;
    }

    final failureReason = _diagnosticString(
      nativeDiagnostics,
      'failure_reason',
    );
    if (failureReason.isNotEmpty) {
      return true;
    }

    final usableOcrBlocks =
        _diagnosticInt(nativeDiagnostics, 'images_with_usable_ocr') ?? 0;
    if (usableOcrBlocks > 0) {
      return false;
    }

    final processedImages =
        _diagnosticInt(nativeDiagnostics, 'images_processed') ?? 0;
    final enumeratedEmbeddedImages =
        _diagnosticBool(
          nativeDiagnostics,
          'stage_embedded_images_enumerated',
        ) ??
        false;
    final renderedPdfPages =
        _diagnosticBool(nativeDiagnostics, 'stage_pdf_page_render_ocr_used') ??
        false;
    return processedImages == 0 || enumeratedEmbeddedImages || renderedPdfPages;
  }

  static Future<_StructuredDocumentRecoveryResult>
  _recoverStructuredDocumentText(
    String path, {
    required String ext,
    String? fileNameHint,
    required List<String> primaryTextCandidates,
    required String recoveryTrigger,
  }) async {
    final normalizedSourceFileName = (fileNameHint?.trim().isNotEmpty ?? false)
        ? _fileNameFromPath(fileNameHint!.trim())
        : _fileNameFromPath(path);
    final recoveredBaseText = await _recoverStructuredDocumentBaseText(
      path,
      ext: ext,
    );
    var extractedImages = await _safeNativeExtractImages(
      path,
      fileNameHint: fileNameHint,
      sourceFileName: normalizedSourceFileName,
    );
    var imageSource = 'native_extracted_images';
    if (extractedImages.isEmpty && _supportsOpenXmlMediaFallback(ext)) {
      extractedImages = await _extractOpenXmlMediaFallbackImages(
        path,
        ext: ext,
        sourceFileName: normalizedSourceFileName,
      );
      if (extractedImages.isNotEmpty) {
        imageSource = 'open_xml_zip_media_fallback';
      }
    }
    _logExtractionStage(
      'embedded_image_enumeration_completed',
      path: path,
      ext: ext,
      details: <String, Object?>{
        'embedded_image_count_found': extractedImages.length,
        'embedded_image_source': imageSource,
      },
    );

    final ocrBlocks = <_RecoveredStructuredOcrBlock>[];
    var imagesWithUsableOcr = 0;
    var acceptedOcrChars = 0;

    try {
      for (var index = 0; index < extractedImages.length; index += 1) {
        final image = extractedImages[index];
        final sourceTag = image.ocrSourceTag?.trim().isNotEmpty == true
            ? image.ocrSourceTag!.trim()
            : 'document image ${index + 1}';
        _logExtractionStage(
          'embedded_image_ocr_started',
          path: image.path,
          ext: _resolveExtension(image.path),
          details: <String, Object?>{
            'source_tag': sourceTag,
            'image_index': index + 1,
          },
        );
        final detailed = await _safeNativeExtractDetailed(
          image.path,
          fileNameHint: _fileNameFromPath(image.path),
        );
        final imageText = detailed?.text.isNotEmpty == true
            ? detailed!.text
            : await _safeNativeExtract(
                image.path,
                fileNameHint: _fileNameFromPath(image.path),
              );
        if (imageText.trim().isEmpty) {
          _logExtractionStage(
            'embedded_image_ocr_completed',
            path: image.path,
            ext: _resolveExtension(image.path),
            details: <String, Object?>{
              'source_tag': sourceTag,
              'image_index': index + 1,
              'usable_text_chars': 0,
            },
          );
          continue;
        }
        imagesWithUsableOcr += 1;
        acceptedOcrChars += imageText.trim().length;
        ocrBlocks.add(
          _RecoveredStructuredOcrBlock(text: imageText, sourceTag: sourceTag),
        );
        _logExtractionStage(
          'embedded_image_ocr_completed',
          path: image.path,
          ext: _resolveExtension(image.path),
          details: <String, Object?>{
            'source_tag': sourceTag,
            'image_index': index + 1,
            'usable_text_chars': imageText.trim().length,
          },
        );
      }
    } finally {
      for (final image in extractedImages) {
        await _deleteTemporaryExtractedImage(image.path);
      }
    }

    final primaryBaseText = primaryTextCandidates
        .map((candidate) => _normalize(candidate, ext: ext))
        .firstWhere((candidate) => candidate.isNotEmpty, orElse: () => '');
    final baseTextForAnchoredMerge = recoveredBaseText.text.isNotEmpty
        ? recoveredBaseText.text
        : primaryBaseText;
    final mergedOrderedText = _mergeStructuredRecoveryText(
      baseText: baseTextForAnchoredMerge,
      anchorLineIndexes: recoveredBaseText.anchorLineIndexes,
      ocrBlocks: ocrBlocks,
    );
    final supplementalPrimarySegments = primaryTextCandidates
        .map((candidate) => _normalize(candidate, ext: ext))
        .where((candidate) => candidate.isNotEmpty)
        .where((candidate) => candidate != baseTextForAnchoredMerge)
        .toList(growable: false);
    final mergedText = _mergeRecoveredTextSegments(<String>[
      mergedOrderedText,
      ...supplementalPrimarySegments,
    ], ext: ext);
    _logExtractionStage(
      'merge_deduplication_completed',
      path: path,
      ext: ext,
      details: <String, Object?>{
        'merge_strategy': 'anchored_ordered_recovery',
        'base_text_chars': baseTextForAnchoredMerge.length,
        'ocr_blocks': ocrBlocks.length,
        'final_text_chars': mergedText.length,
      },
    );

    return _StructuredDocumentRecoveryResult(
      text: mergedText,
      diagnostics: <String, Object?>{
        'structured_document_recovery_used': true,
        'structured_document_recovery_extension': ext,
        'structured_document_recovery_trigger': recoveryTrigger,
        'structured_document_recovery_base_text_chars': recoveredBaseText.text
            .trim()
            .length,
        'structured_document_recovery_primary_text_chars': primaryTextCandidates
            .map((candidate) => candidate.trim().length)
            .fold<int>(0, (sum, value) => sum + value),
        'structured_document_recovery_images_extracted': extractedImages.length,
        'structured_document_recovery_image_source': imageSource,
        'structured_document_recovery_images_with_usable_ocr':
            imagesWithUsableOcr,
        'structured_document_recovery_ordered_ocr_blocks': ocrBlocks.length,
        'structured_document_recovery_ocr_text_chars': acceptedOcrChars,
        'structured_document_recovery_final_text_chars': mergedText.length,
        'structured_document_recovery_source': 'embedded_image_ocr_fallback',
        'structured_document_recovery_merge_strategy':
            'anchored_ordered_recovery',
        if (mergedText.isEmpty)
          'failure_reason': 'structured_document_recovery_failed',
      },
    );
  }

  static Future<_StructuredBaseTextRecovery> _recoverStructuredDocumentBaseText(
    String path, {
    required String ext,
  }) async {
    switch (ext) {
      case 'docx':
      case 'docm':
        return _extractDocxStructuredBaseText(path);
      case 'pptx':
      case 'pptm':
        return _extractPptxStructuredBaseText(path);
      default:
        return const _StructuredBaseTextRecovery.empty();
    }
  }

  static Future<_StructuredBaseTextRecovery> _extractDocxStructuredBaseText(
    String path,
  ) async {
    final file = File(path);
    if (!await file.exists()) {
      return const _StructuredBaseTextRecovery.empty();
    }
    try {
      final bytes = await file.readAsBytes();
      final payload = await Isolate.run(
        () => _extractDocxStructuredBaseTextMap(bytes),
      );
      return _StructuredBaseTextRecovery.fromMap(payload);
    } catch (_) {
      return const _StructuredBaseTextRecovery.empty();
    }
  }

  static Future<_StructuredBaseTextRecovery> _extractPptxStructuredBaseText(
    String path,
  ) async {
    final file = File(path);
    if (!await file.exists()) {
      return const _StructuredBaseTextRecovery.empty();
    }
    try {
      final bytes = await file.readAsBytes();
      final payload = await Isolate.run(
        () => _extractPptxStructuredBaseTextMap(bytes),
      );
      return _StructuredBaseTextRecovery.fromMap(payload);
    } catch (_) {
      return const _StructuredBaseTextRecovery.empty();
    }
  }

  static String _structuredDocumentRecoveryTrigger({
    required String ext,
    required _NativeTextExtractionResult? nativeDetailed,
    required Map<String, Object?> nativeDetailedDiagnostics,
    required String nativeBasicText,
  }) {
    if (!_isStructuredExtension(ext)) {
      return '';
    }
    if (nativeDetailed != null) {
      final shouldAttempt = _shouldAttemptStructuredDocumentRecovery(
        ext: ext,
        nativeText: nativeDetailed.text,
        nativeDiagnostics: nativeDetailedDiagnostics,
      );
      if (!shouldAttempt) {
        return '';
      }
      final failureReason = _diagnosticString(
        nativeDetailedDiagnostics,
        'failure_reason',
      );
      if (nativeDetailed.text.trim().isEmpty) {
        return failureReason.isNotEmpty
            ? 'detailed_native_insufficient'
            : 'detailed_native_empty_after_cleanup';
      }
      return failureReason.isNotEmpty
          ? 'detailed_native_insufficient'
          : 'detailed_native_without_verified_ocr';
    }
    return nativeBasicText.trim().isNotEmpty
        ? 'basic_native_without_ocr_verification'
        : 'native_text_unavailable';
  }

  static String _mergeRecoveredTextSegments(
    Iterable<String> segments, {
    String? ext,
  }) {
    final mergedLines = <String>[];
    final seenCanonicalLines = <String>{};

    for (final rawSegment in segments) {
      final normalizedSegment = _normalize(rawSegment, ext: ext);
      if (normalizedSegment.isEmpty) {
        continue;
      }

      final segmentLines = <String>[];
      for (final rawLine in normalizedSegment.split('\n')) {
        final line = rawLine.trim();
        if (line.isEmpty) {
          if (segmentLines.isNotEmpty && segmentLines.last.isNotEmpty) {
            segmentLines.add('');
          }
          continue;
        }

        final canonical = _canonicalMergedLine(line);
        if (canonical.isEmpty || !seenCanonicalLines.add(canonical)) {
          continue;
        }
        segmentLines.add(line);
      }

      while (segmentLines.isNotEmpty && segmentLines.first.isEmpty) {
        segmentLines.removeAt(0);
      }
      while (segmentLines.isNotEmpty && segmentLines.last.isEmpty) {
        segmentLines.removeLast();
      }
      if (segmentLines.isEmpty) {
        continue;
      }

      if (mergedLines.isNotEmpty && mergedLines.last.isNotEmpty) {
        mergedLines.add('');
      }
      mergedLines.addAll(segmentLines);
    }

    return mergedLines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  static String _canonicalMergedLine(String line) {
    return line
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9 ]'), '')
        .trim();
  }

  static bool _supportsOpenXmlMediaFallback(String ext) {
    return ext == 'docx' || ext == 'docm' || ext == 'pptx' || ext == 'pptm';
  }

  static Map<String, Object?> _extractDocxStructuredBaseTextMap(
    List<int> bytes,
  ) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final entries = _archiveFilesByNormalizedName(archive);
      if (entries.isEmpty) {
        return const <String, Object?>{};
      }

      final lines = <String>[];
      final anchors = <String, int>{};
      _appendDocxBodyXml(
        _zipEntryXmlContent(entries['word/document.xml']?.content),
        lines,
        anchors,
      );

      final headerNames =
          entries.keys
              .where(
                (name) =>
                    name.startsWith('word/header') &&
                    name.toLowerCase().endsWith('.xml'),
              )
              .toList(growable: false)
            ..sort(_compareOpenXmlPartNames);
      for (final name in headerNames) {
        final headerIndex = _extractNumberFromPath(
          name,
          RegExp(r'header(\d+)'),
        );
        _appendDocxParagraphPartXml(
          _zipEntryXmlContent(entries[name]?.content),
          lines: lines,
          anchors: anchors,
          prefix: 'docx header $headerIndex paragraph',
        );
      }

      final footerNames =
          entries.keys
              .where(
                (name) =>
                    name.startsWith('word/footer') &&
                    name.toLowerCase().endsWith('.xml'),
              )
              .toList(growable: false)
            ..sort(_compareOpenXmlPartNames);
      for (final name in footerNames) {
        final footerIndex = _extractNumberFromPath(
          name,
          RegExp(r'footer(\d+)'),
        );
        _appendDocxParagraphPartXml(
          _zipEntryXmlContent(entries[name]?.content),
          lines: lines,
          anchors: anchors,
          prefix: 'docx footer $footerIndex paragraph',
        );
      }

      for (final noteName in const <String>[
        'word/footnotes.xml',
        'word/endnotes.xml',
      ]) {
        _appendDocxParagraphPartXml(
          _zipEntryXmlContent(entries[noteName]?.content),
          lines: lines,
          anchors: anchors,
        );
      }

      return <String, Object?>{
        'text': lines.join('\n').trim(),
        'anchor_line_indexes': anchors,
      };
    } catch (_) {
      return const <String, Object?>{};
    }
  }

  static Map<String, Object?> _extractPptxStructuredBaseTextMap(
    List<int> bytes,
  ) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final entries = _archiveFilesByNormalizedName(archive);
      if (entries.isEmpty) {
        return const <String, Object?>{};
      }

      final lines = <String>[];
      final anchors = <String, int>{};
      final slideNames =
          entries.keys
              .where(
                (name) =>
                    name.startsWith('ppt/slides/slide') &&
                    name.toLowerCase().endsWith('.xml'),
              )
              .toList(growable: false)
            ..sort(_compareOpenXmlPartNames);

      for (final name in slideNames) {
        final slideNumber = _extractNumberFromPath(name, RegExp(r'slide(\d+)'));
        final slideLines = _extractPptxSlideLines(
          _zipEntryXmlContent(entries[name]?.content),
        );
        if (slideLines.isEmpty) {
          continue;
        }
        if (lines.isNotEmpty && lines.last.isNotEmpty) {
          lines.add('');
        }
        anchors['pptx slide $slideNumber'] = lines.length;
        lines.addAll(slideLines);
      }

      return <String, Object?>{
        'text': lines.join('\n').trim(),
        'anchor_line_indexes': anchors,
      };
    } catch (_) {
      return const <String, Object?>{};
    }
  }

  static Future<List<ExtractedImageModel>> _extractOpenXmlMediaFallbackImages(
    String path, {
    required String ext,
    required String sourceFileName,
  }) async {
    final file = File(path);
    if (!await file.exists() || !_supportsOpenXmlMediaFallback(ext)) {
      return const <ExtractedImageModel>[];
    }
    try {
      final bytes = await file.readAsBytes();
      final mediaEntries = await Isolate.run(
        () => _extractOpenXmlMediaEntryMaps(bytes, ext),
      );
      if (mediaEntries.isEmpty) {
        return const <ExtractedImageModel>[];
      }
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_structured_media_',
      );
      final images = <ExtractedImageModel>[];
      for (var index = 0; index < mediaEntries.length; index += 1) {
        final entry = mediaEntries[index];
        final imageBytes = _coerceUint8List(entry['bytes']);
        if (imageBytes == null || imageBytes.isEmpty) {
          continue;
        }
        final relativePath = '${entry['relative_path'] ?? ''}'.trim();
        final entryExt = _extension(relativePath);
        final fileExt = entryExt.isNotEmpty ? entryExt : 'png';
        final imageFile = File(
          '${tempDir.path}${Platform.pathSeparator}openxml_${(index + 1).toString().padLeft(3, '0')}.$fileExt',
        );
        await imageFile.writeAsBytes(imageBytes, flush: true);
        images.add(
          ExtractedImageModel(
            path: imageFile.path,
            sourceFileName: sourceFileName,
            mimeType: _normalizeOptionalMimeType(
              '${entry['mime_type'] ?? ''}'.trim(),
            ),
            ocrSourceTag: '${entry['source_tag'] ?? ''}'.trim(),
          ),
        );
      }
      return images;
    } catch (_) {
      return const <ExtractedImageModel>[];
    }
  }

  static String? _normalizeOptionalMimeType(String value) {
    final normalized = value.trim();
    return normalized.isEmpty ? null : normalized;
  }

  static List<Map<String, Object?>> _extractOpenXmlMediaEntryMaps(
    List<int> bytes,
    String ext,
  ) {
    if (!_supportsOpenXmlMediaFallback(ext)) {
      return const <Map<String, Object?>>[];
    }
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final entries = _archiveFilesByNormalizedName(archive);
      if (entries.isEmpty) {
        return const <Map<String, Object?>>[];
      }

      final isDocx = ext == 'docx' || ext == 'docm';
      final mediaPrefix = isDocx ? 'word/media/' : 'ppt/media/';
      final sourceTagPrefix = isDocx ? 'DOCX media' : 'PPTX media';
      final sourceTagHints = isDocx
          ? _buildDocxMediaSourceTagHints(entries)
          : _buildPptxMediaSourceTagHints(entries);

      final mediaEntries =
          entries.entries
              .where((entry) => entry.key.startsWith(mediaPrefix))
              .toList(growable: false)
            ..sort((left, right) {
              final leftTag =
                  sourceTagHints[left.key] ??
                  '$sourceTagPrefix ${left.key.split('/').last}';
              final rightTag =
                  sourceTagHints[right.key] ??
                  '$sourceTagPrefix ${right.key.split('/').last}';
              final leftOrder = _resolveStructuredSourceOrderKey(leftTag);
              final rightOrder = _resolveStructuredSourceOrderKey(rightTag);
              if (leftOrder != rightOrder) {
                return leftOrder.compareTo(rightOrder);
              }
              return left.key.compareTo(right.key);
            });

      final out = <Map<String, Object?>>[];
      for (final entry in mediaEntries) {
        if (out.length >= _maxExtractedImages) {
          break;
        }
        final relativePath = entry.key;
        final entryExt = _extension(relativePath);
        if (!_standaloneImageExtensions.contains(entryExt)) {
          continue;
        }
        final imageBytes = _zipEntryBytes(entry.value.content);
        if (imageBytes == null || imageBytes.isEmpty) {
          continue;
        }
        final fileName = relativePath.split('/').last;
        out.add(<String, Object?>{
          'bytes': imageBytes,
          'relative_path': relativePath,
          'mime_type':
              _mimeTypeFromExtension(_extension(relativePath)) ??
              _mimeTypeFromExtension(_extension(fileName)),
          'source_tag':
              sourceTagHints[relativePath] ?? '$sourceTagPrefix $fileName',
        });
      }
      return out;
    } catch (_) {
      return const <Map<String, Object?>>[];
    }
  }

  static Uint8List? _coerceUint8List(Object? value) {
    if (value is Uint8List) {
      return value;
    }
    if (value is ByteData) {
      return value.buffer.asUint8List();
    }
    if (value is List<int>) {
      return Uint8List.fromList(value);
    }
    if (value is List) {
      final bytes = <int>[];
      for (final item in value) {
        if (item is! num) {
          return null;
        }
        bytes.add(item.toInt());
      }
      return Uint8List.fromList(bytes);
    }
    return null;
  }

  static Uint8List? _zipEntryBytes(Object? content) {
    if (content is Uint8List) {
      return content;
    }
    if (content is List<int>) {
      return Uint8List.fromList(content);
    }
    if (content is String) {
      return Uint8List.fromList(utf8.encode(content));
    }
    return null;
  }

  static Map<String, ArchiveFile> _archiveFilesByNormalizedName(
    Archive archive,
  ) {
    final out = <String, ArchiveFile>{};
    for (final entry in archive.files) {
      if (!entry.isFile) {
        continue;
      }
      out[entry.name.replaceAll('\\', '/').toLowerCase()] = entry;
    }
    return out;
  }

  static Map<String, String> _buildDocxMediaSourceTagHints(
    Map<String, ArchiveFile> entries,
  ) {
    final hints = <String, String>{};

    hints.addAll(
      _collectSequentialDocxBodyMediaHints(
        partXml: _zipEntryXmlContent(entries['word/document.xml']?.content),
        relationshipsXml: _zipEntryXmlContent(
          entries['word/_rels/document.xml.rels']?.content,
        ),
        partPath: 'word/document.xml',
      ),
    );

    final headerNames =
        entries.keys
            .where(
              (name) =>
                  name.startsWith('word/header') &&
                  name.toLowerCase().endsWith('.xml'),
            )
            .toList(growable: false)
          ..sort(_compareOpenXmlPartNames);
    for (final name in headerNames) {
      final headerIndex = _extractNumberFromPath(name, RegExp(r'header(\d+)'));
      hints.addAll(
        _collectSequentialParagraphMediaHints(
          partXml: _zipEntryXmlContent(entries[name]?.content),
          relationshipsXml: _zipEntryXmlContent(
            entries[_openXmlRelationshipPathFor(name)]?.content,
          ),
          partPath: name,
          paragraphPrefix: 'docx header $headerIndex paragraph',
        ),
      );
    }

    final footerNames =
        entries.keys
            .where(
              (name) =>
                  name.startsWith('word/footer') &&
                  name.toLowerCase().endsWith('.xml'),
            )
            .toList(growable: false)
          ..sort(_compareOpenXmlPartNames);
    for (final name in footerNames) {
      final footerIndex = _extractNumberFromPath(name, RegExp(r'footer(\d+)'));
      hints.addAll(
        _collectSequentialParagraphMediaHints(
          partXml: _zipEntryXmlContent(entries[name]?.content),
          relationshipsXml: _zipEntryXmlContent(
            entries[_openXmlRelationshipPathFor(name)]?.content,
          ),
          partPath: name,
          paragraphPrefix: 'docx footer $footerIndex paragraph',
        ),
      );
    }

    return hints;
  }

  static Map<String, String> _buildPptxMediaSourceTagHints(
    Map<String, ArchiveFile> entries,
  ) {
    final hints = <String, String>{};
    final slideNames =
        entries.keys
            .where(
              (name) =>
                  name.startsWith('ppt/slides/slide') &&
                  name.toLowerCase().endsWith('.xml'),
            )
            .toList(growable: false)
          ..sort(_compareOpenXmlPartNames);

    for (final name in slideNames) {
      final slideNumber = _extractNumberFromPath(name, RegExp(r'slide(\d+)'));
      hints.addAll(
        _collectSequentialEmbedHints(
          partXml: _zipEntryXmlContent(entries[name]?.content),
          relationshipsXml: _zipEntryXmlContent(
            entries[_openXmlRelationshipPathFor(name)]?.content,
          ),
          partPath: name,
          prefix: 'pptx slide $slideNumber image',
        ),
      );
    }
    return hints;
  }

  static Map<String, String> _collectSequentialDocxBodyMediaHints({
    required String partXml,
    required String relationshipsXml,
    required String partPath,
  }) {
    if (partXml.isEmpty || relationshipsXml.isEmpty) {
      return const <String, String>{};
    }
    final relationships = _readOpenXmlRelationshipTargets(
      relationshipsXml,
      basePartPath: partPath,
    );
    if (relationships.isEmpty) {
      return const <String, String>{};
    }

    final hints = <String, String>{};
    final tagPattern = RegExp(
      r'<w:p\b|<w:tbl\b|r:embed="([^"]+)"',
      caseSensitive: false,
    );
    var bodyElementIndex = 0;
    var currentContainer = 'paragraph';
    var currentImageIndex = 0;

    for (final match in tagPattern.allMatches(partXml)) {
      final token = match.group(0)?.toLowerCase() ?? '';
      if (token.startsWith('<w:p')) {
        bodyElementIndex += 1;
        currentContainer = 'paragraph';
        currentImageIndex = 0;
        continue;
      }
      if (token.startsWith('<w:tbl')) {
        bodyElementIndex += 1;
        currentContainer = 'table';
        currentImageIndex = 0;
        continue;
      }

      final relId = (match.group(1) ?? '').trim();
      if (relId.isEmpty || bodyElementIndex <= 0) {
        continue;
      }
      final target = relationships[relId];
      if (target == null || target.isEmpty) {
        continue;
      }
      currentImageIndex += 1;
      final prefix = currentContainer == 'table'
          ? 'docx table'
          : 'docx paragraph';
      hints.putIfAbsent(
        target,
        () => '$prefix $bodyElementIndex image $currentImageIndex',
      );
    }

    return hints;
  }

  static Map<String, String> _collectSequentialParagraphMediaHints({
    required String partXml,
    required String relationshipsXml,
    required String partPath,
    required String paragraphPrefix,
  }) {
    if (partXml.isEmpty || relationshipsXml.isEmpty) {
      return const <String, String>{};
    }
    final relationships = _readOpenXmlRelationshipTargets(
      relationshipsXml,
      basePartPath: partPath,
    );
    if (relationships.isEmpty) {
      return const <String, String>{};
    }

    final hints = <String, String>{};
    final tagPattern = RegExp(
      r'<w:p\b|r:embed="([^"]+)"',
      caseSensitive: false,
    );
    var paragraphIndex = 0;
    var currentImageIndex = 0;

    for (final match in tagPattern.allMatches(partXml)) {
      final token = match.group(0)?.toLowerCase() ?? '';
      if (token.startsWith('<w:p')) {
        paragraphIndex += 1;
        currentImageIndex = 0;
        continue;
      }

      final relId = (match.group(1) ?? '').trim();
      if (relId.isEmpty || paragraphIndex <= 0) {
        continue;
      }
      final target = relationships[relId];
      if (target == null || target.isEmpty) {
        continue;
      }
      currentImageIndex += 1;
      hints.putIfAbsent(
        target,
        () => '$paragraphPrefix $paragraphIndex image $currentImageIndex',
      );
    }

    return hints;
  }

  static Map<String, String> _collectSequentialEmbedHints({
    required String partXml,
    required String relationshipsXml,
    required String partPath,
    required String prefix,
  }) {
    if (partXml.isEmpty || relationshipsXml.isEmpty) {
      return const <String, String>{};
    }
    final relationships = _readOpenXmlRelationshipTargets(
      relationshipsXml,
      basePartPath: partPath,
    );
    if (relationships.isEmpty) {
      return const <String, String>{};
    }

    final hints = <String, String>{};
    var imageIndex = 0;
    for (final match in RegExp(
      r'r:embed="([^"]+)"',
      caseSensitive: false,
    ).allMatches(partXml)) {
      final relId = (match.group(1) ?? '').trim();
      if (relId.isEmpty) {
        continue;
      }
      final target = relationships[relId];
      if (target == null || target.isEmpty) {
        continue;
      }
      imageIndex += 1;
      hints.putIfAbsent(target, () => '$prefix $imageIndex');
    }
    return hints;
  }

  static Map<String, String> _readOpenXmlRelationshipTargets(
    String xml, {
    required String basePartPath,
  }) {
    if (xml.isEmpty) {
      return const <String, String>{};
    }
    final targets = <String, String>{};
    final relationshipPattern = RegExp(
      r'<Relationship\b[^>]*\bId="([^"]+)"[^>]*\bTarget="([^"]+)"[^>]*/?>',
      caseSensitive: false,
    );

    for (final match in relationshipPattern.allMatches(xml)) {
      final relId = (match.group(1) ?? '').trim();
      final target = (match.group(2) ?? '').trim();
      if (relId.isEmpty ||
          target.isEmpty ||
          target.toLowerCase().startsWith('http://') ||
          target.toLowerCase().startsWith('https://')) {
        continue;
      }
      final resolved = _resolveOpenXmlTargetPath(
        basePartPath: basePartPath,
        target: target,
      );
      if (resolved != null && resolved.isNotEmpty) {
        targets[relId] = resolved;
      }
    }

    return targets;
  }

  static String _openXmlRelationshipPathFor(String partPath) {
    final normalized = partPath.replaceAll('\\', '/').toLowerCase();
    final slashIndex = normalized.lastIndexOf('/');
    final folder = slashIndex >= 0 ? normalized.substring(0, slashIndex) : '';
    final fileName = slashIndex >= 0
        ? normalized.substring(slashIndex + 1)
        : normalized;
    return folder.isEmpty
        ? '_rels/$fileName.rels'
        : '$folder/_rels/$fileName.rels';
  }

  static String? _resolveOpenXmlTargetPath({
    required String basePartPath,
    required String target,
  }) {
    final normalizedTarget = target.replaceAll('\\', '/').trim();
    if (normalizedTarget.isEmpty) {
      return null;
    }
    if (normalizedTarget.startsWith('/')) {
      return normalizedTarget.substring(1).toLowerCase();
    }

    final baseSegments = basePartPath
        .replaceAll('\\', '/')
        .toLowerCase()
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList(growable: true);
    if (baseSegments.isNotEmpty) {
      baseSegments.removeLast();
    }

    for (final segment in normalizedTarget.split('/')) {
      switch (segment) {
        case '':
        case '.':
          continue;
        case '..':
          if (baseSegments.isNotEmpty) {
            baseSegments.removeLast();
          }
          continue;
        default:
          baseSegments.add(segment.toLowerCase());
      }
    }

    return baseSegments.join('/');
  }

  static void _appendDocxBodyXml(
    String xml,
    List<String> lines,
    Map<String, int> anchors,
  ) {
    if (xml.isEmpty) {
      return;
    }
    try {
      final doc = XmlDocument.parse(xml);
      final body = doc.descendants.whereType<XmlElement>().firstWhere(
        (element) => _localName(element) == 'body',
      );
      var bodyIndex = 0;
      for (final child in body.children.whereType<XmlElement>()) {
        final localName = _localName(child);
        if (localName == 'p') {
          final line = _docxParagraphLine(child);
          if (line.isEmpty) {
            continue;
          }
          bodyIndex += 1;
          anchors['docx paragraph $bodyIndex'] = lines.length;
          lines.add(line);
          continue;
        }
        if (localName == 'tbl') {
          final tableLines = _extractDocxTableLines(child);
          if (tableLines.isEmpty) {
            continue;
          }
          bodyIndex += 1;
          anchors['docx table $bodyIndex'] = lines.length;
          for (var rowIndex = 0; rowIndex < tableLines.length; rowIndex += 1) {
            anchors['docx table $bodyIndex row ${rowIndex + 1}'] = lines.length;
            lines.add(tableLines[rowIndex]);
          }
        }
      }
    } catch (_) {
      return;
    }
  }

  static void _appendDocxParagraphPartXml(
    String xml, {
    required List<String> lines,
    required Map<String, int> anchors,
    String? prefix,
  }) {
    if (xml.isEmpty) {
      return;
    }
    try {
      final doc = XmlDocument.parse(xml);
      var paragraphIndex = 0;
      for (final paragraph in doc.descendants.whereType<XmlElement>()) {
        if (_localName(paragraph) != 'p') {
          continue;
        }
        final line = _docxParagraphLine(paragraph);
        if (line.isEmpty) {
          continue;
        }
        paragraphIndex += 1;
        if (prefix != null && prefix.isNotEmpty) {
          anchors['$prefix $paragraphIndex'] = lines.length;
        }
        lines.add(line);
      }
    } catch (_) {
      return;
    }
  }

  static String _docxParagraphLine(XmlElement paragraph) {
    final text = _extractOpenXmlParagraphText(paragraph);
    if (text.isEmpty) {
      return '';
    }
    final isListParagraph =
        _hasDescendant(paragraph, 'numpr') ||
        (_firstAttributeValue(paragraph, const <String>['val']) ?? '')
            .toLowerCase()
            .contains('list');
    final line = isListParagraph && !_startsWithListMarker(text)
        ? '\u2022 $text'
        : text;
    return _normalizeExtractedLine(line).trim();
  }

  static List<String> _extractDocxTableLines(XmlElement table) {
    final lines = <String>[];
    for (final row in table.children.whereType<XmlElement>()) {
      if (_localName(row) != 'tr') {
        continue;
      }
      final cellTexts = <String>[];
      for (final cell in row.children.whereType<XmlElement>()) {
        if (_localName(cell) != 'tc') {
          continue;
        }
        final paragraphTexts = cell.descendants
            .whereType<XmlElement>()
            .where((element) => _localName(element) == 'p')
            .map(_docxParagraphLine)
            .where((line) => line.isNotEmpty)
            .toList(growable: false);
        if (paragraphTexts.isEmpty) {
          continue;
        }
        cellTexts.add(paragraphTexts.join(' '));
      }
      final line = _normalizeExtractedLine(cellTexts.join(' | ')).trim();
      if (line.isNotEmpty) {
        lines.add(line);
      }
    }
    return lines;
  }

  static List<String> _extractPptxSlideLines(String xml) {
    if (xml.isEmpty) {
      return const <String>[];
    }
    try {
      final doc = XmlDocument.parse(xml);
      final lines = <String>[];
      for (final paragraph in doc.descendants.whereType<XmlElement>()) {
        if (_localName(paragraph) != 'p') {
          continue;
        }
        final text = _extractOpenXmlParagraphText(paragraph);
        if (text.isEmpty) {
          continue;
        }
        final hasBullet =
            _hasDescendant(paragraph, 'buchar') ||
            _hasDescendant(paragraph, 'buautonum');
        final line = _normalizeExtractedLine(
          hasBullet && !_startsWithListMarker(text) ? '\u2022 $text' : text,
        ).trim();
        if (line.isNotEmpty) {
          lines.add(line);
        }
      }
      if (lines.isNotEmpty) {
        return lines;
      }
      return doc.descendants
          .whereType<XmlElement>()
          .where((element) => _localName(element) == 't')
          .map(
            (element) => _normalizeExtractedLine(
              element.innerText.replaceAll(RegExp(r'\s+'), ' '),
            ).trim(),
          )
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const <String>[];
    }
  }

  static int _compareOpenXmlPartNames(String left, String right) {
    final leftNumber = _extractNumberFromPath(left, RegExp(r'(\d+)'));
    final rightNumber = _extractNumberFromPath(right, RegExp(r'(\d+)'));
    if (leftNumber != rightNumber) {
      return leftNumber.compareTo(rightNumber);
    }
    return left.compareTo(right);
  }

  static int _extractNumberFromPath(String path, RegExp pattern) {
    final match = pattern.firstMatch(path.toLowerCase());
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  static String _mergeStructuredRecoveryText({
    required String baseText,
    required Map<String, int> anchorLineIndexes,
    required List<_RecoveredStructuredOcrBlock> ocrBlocks,
  }) {
    final normalizedBaseText = _normalize(baseText);
    if (ocrBlocks.isEmpty) {
      return normalizedBaseText;
    }

    final baseLines = normalizedBaseText.isEmpty
        ? <String>[]
        : normalizedBaseText.split('\n');
    final baseCanonicalLines = <String>{};
    final baseTokenSets = <Set<String>>[];
    for (final rawLine in baseLines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final canonical = _canonicalMergedLine(line);
      if (canonical.isNotEmpty) {
        baseCanonicalLines.add(canonical);
      }
      final tokens = _tokenizeForRecovery(line);
      if (tokens.isNotEmpty) {
        baseTokenSets.add(tokens);
      }
    }

    final seenCanonicalLines = <String>{...baseCanonicalLines};
    final anchoredInsertions = <int, List<String>>{};
    final trailingInsertions = <String>[];
    final orderedBlocks = [...ocrBlocks]
      ..sort(
        (left, right) => _resolveStructuredSourceOrderKey(
          left.sourceTag,
        ).compareTo(_resolveStructuredSourceOrderKey(right.sourceTag)),
      );

    for (var index = 0; index < orderedBlocks.length; index += 1) {
      final block = orderedBlocks[index];
      final uniqueLines = <String>[];
      for (final rawLine in _normalize(block.text).split('\n')) {
        final line = rawLine.trim();
        if (line.isEmpty) {
          continue;
        }
        final canonical = _canonicalMergedLine(line);
        if (canonical.isEmpty || seenCanonicalLines.contains(canonical)) {
          continue;
        }
        if (_isLikelyDuplicateOfBaseText(line, baseTokenSets)) {
          continue;
        }
        seenCanonicalLines.add(canonical);
        uniqueLines.add(line);
      }
      if (uniqueLines.isEmpty) {
        continue;
      }

      final insertionText = uniqueLines.join('\n');
      final anchorIndex = _resolveRecoveryAnchorIndex(
        baseLines: baseLines,
        sourceTag: block.sourceTag,
        anchorLineIndexes: anchorLineIndexes,
        ordinal: index,
        total: orderedBlocks.length,
      );
      if (anchorIndex >= 0 && anchorIndex < baseLines.length) {
        anchoredInsertions
            .putIfAbsent(anchorIndex, () => <String>[])
            .add(insertionText);
      } else {
        trailingInsertions.add(insertionText);
      }
    }

    if (baseLines.isEmpty) {
      return trailingInsertions.join('\n\n').trim();
    }

    final mergedLines = <String>[];
    for (var index = 0; index < baseLines.length; index += 1) {
      mergedLines.add(baseLines[index]);
      final insertions = anchoredInsertions[index];
      if (insertions == null || insertions.isEmpty) {
        continue;
      }
      for (final insertion in insertions) {
        if (mergedLines.isNotEmpty && mergedLines.last.isNotEmpty) {
          mergedLines.add('');
        }
        mergedLines.addAll(insertion.split('\n'));
      }
    }
    if (trailingInsertions.isNotEmpty) {
      if (mergedLines.isNotEmpty && mergedLines.last.isNotEmpty) {
        mergedLines.add('');
      }
      for (var index = 0; index < trailingInsertions.length; index += 1) {
        if (index > 0) {
          mergedLines.add('');
        }
        mergedLines.addAll(trailingInsertions[index].split('\n'));
      }
    }
    return mergedLines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  static bool _isLikelyDuplicateOfBaseText(
    String line,
    List<Set<String>> baseTokenSets,
  ) {
    final lineTokens = _tokenizeForRecovery(line);
    if (lineTokens.isEmpty) {
      return false;
    }
    for (final baseTokens in baseTokenSets) {
      if (baseTokens.isEmpty) {
        continue;
      }
      final overlap = lineTokens.intersection(baseTokens).length;
      final union = lineTokens.length > baseTokens.length
          ? lineTokens.length
          : baseTokens.length;
      if (union > 0 && overlap / union >= 0.9) {
        return true;
      }
    }
    return false;
  }

  static Set<String> _tokenizeForRecovery(String text) {
    return RegExp(
      r'\b[a-z0-9]{2,}\b',
      caseSensitive: false,
    ).allMatches(text.toLowerCase()).map((match) => match.group(0)!).toSet();
  }

  static int _resolveRecoveryAnchorIndex({
    required List<String> baseLines,
    required String sourceTag,
    required Map<String, int> anchorLineIndexes,
    required int ordinal,
    required int total,
  }) {
    if (baseLines.isEmpty) {
      return -1;
    }
    final explicitAnchor = _resolveSourceTagAnchorIndex(
      baseLines,
      sourceTag,
      anchorLineIndexes,
    );
    if (explicitAnchor >= 0) {
      return explicitAnchor;
    }
    return _distributedAnchorIndex(
      totalLines: baseLines.length,
      ordinal: ordinal,
      total: total,
    );
  }

  static int _resolveSourceTagAnchorIndex(
    List<String> baseLines,
    String sourceTag,
    Map<String, int> anchorLineIndexes,
  ) {
    final normalized = sourceTag.trim().toLowerCase();
    if (normalized.isEmpty) {
      return -1;
    }
    final explicitAnchor = anchorLineIndexes.entries
        .where((entry) => normalized.startsWith(entry.key))
        .fold<MapEntry<String, int>?>(null, (best, entry) {
          if (best == null || entry.key.length > best.key.length) {
            return entry;
          }
          return best;
        });
    if (explicitAnchor != null) {
      return explicitAnchor.value.clamp(0, baseLines.length - 1);
    }

    final pageMatch = RegExp(
      r'pdf page\s+(\d+)',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (pageMatch != null) {
      final pageNumber = pageMatch.group(1);
      final index = baseLines.indexWhere(
        (line) => RegExp(
          '\\bpage\\s+$pageNumber\\b',
          caseSensitive: false,
        ).hasMatch(line),
      );
      if (index >= 0) {
        return index;
      }
    }

    final slideMatch = RegExp(
      r'pptx? slide\s+(\d+)',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (slideMatch != null) {
      final slideNumber = slideMatch.group(1);
      final index = baseLines.indexWhere(
        (line) => RegExp(
          '\\bslide\\s+$slideNumber\\b',
          caseSensitive: false,
        ).hasMatch(line),
      );
      if (index >= 0) {
        return index;
      }
    }

    final docxBodyMatch = RegExp(
      r'docx (?:paragraph|table)\s+(\d+)',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (docxBodyMatch != null) {
      final bodyIndex = int.tryParse(docxBodyMatch.group(1)!);
      if (bodyIndex != null) {
        return (bodyIndex - 1).clamp(0, baseLines.length - 1);
      }
    }

    return -1;
  }

  static int _distributedAnchorIndex({
    required int totalLines,
    required int ordinal,
    required int total,
  }) {
    if (totalLines <= 0) {
      return -1;
    }
    final boundedTotal = total <= 0 ? 1 : total;
    final ratio = (ordinal + 1) / (boundedTotal + 1);
    final index = (ratio * totalLines).floor();
    return index.clamp(0, totalLines - 1);
  }

  static int _resolveStructuredSourceOrderKey(String sourceTag) {
    final normalized = sourceTag.trim().toLowerCase();
    final pdfMatch = RegExp(r'pdf page\s+(\d+)').firstMatch(normalized);
    if (pdfMatch != null) {
      final page = int.tryParse(pdfMatch.group(1)!) ?? 0;
      final renderedBias = normalized.contains('rendered page') ? 500 : 0;
      return page * 10000 + renderedBias;
    }

    final slideMatch = RegExp(
      r'pptx? slide\s+(\d+)(?:.*?image\s+(\d+))?',
    ).firstMatch(normalized);
    if (slideMatch != null) {
      final slide = int.tryParse(slideMatch.group(1)!) ?? 0;
      final imageIndex = int.tryParse(slideMatch.group(2) ?? '') ?? 0;
      return 1000000 + slide * 10000 + imageIndex;
    }

    final paragraphMatch = RegExp(
      r'docx paragraph\s+(\d+)(?:.*?run\s+(\d+))?(?:.*?image\s+(\d+))?',
    ).firstMatch(normalized);
    if (paragraphMatch != null) {
      final bodyIndex = int.tryParse(paragraphMatch.group(1)!) ?? 0;
      final runIndex = int.tryParse(paragraphMatch.group(2) ?? '') ?? 0;
      final imageIndex = int.tryParse(paragraphMatch.group(3) ?? '') ?? 0;
      return 2000000 + bodyIndex * 10000 + runIndex * 100 + imageIndex;
    }

    final tableMatch = RegExp(
      r'docx table\s+(\d+)(?:.*?row\s+(\d+))?(?:.*?cell\s+(\d+))?(?:.*?paragraph\s+(\d+))?(?:.*?image\s+(\d+))?',
    ).firstMatch(normalized);
    if (tableMatch != null) {
      final bodyIndex = int.tryParse(tableMatch.group(1)!) ?? 0;
      final rowIndex = int.tryParse(tableMatch.group(2) ?? '') ?? 0;
      final cellIndex = int.tryParse(tableMatch.group(3) ?? '') ?? 0;
      final paragraphIndex = int.tryParse(tableMatch.group(4) ?? '') ?? 0;
      final imageIndex = int.tryParse(tableMatch.group(5) ?? '') ?? 0;
      return 2000000 +
          bodyIndex * 10000 +
          rowIndex * 1000 +
          cellIndex * 100 +
          paragraphIndex * 10 +
          imageIndex;
    }

    final headerMatch = RegExp(
      r'docx header\s+(\d+) paragraph\s+(\d+)(?:.*?image\s+(\d+))?',
    ).firstMatch(normalized);
    if (headerMatch != null) {
      final headerIndex = int.tryParse(headerMatch.group(1)!) ?? 0;
      final paragraphIndex = int.tryParse(headerMatch.group(2)!) ?? 0;
      final imageIndex = int.tryParse(headerMatch.group(3) ?? '') ?? 0;
      return 3000000 + headerIndex * 10000 + paragraphIndex * 100 + imageIndex;
    }

    final footerMatch = RegExp(
      r'docx footer\s+(\d+) paragraph\s+(\d+)(?:.*?image\s+(\d+))?',
    ).firstMatch(normalized);
    if (footerMatch != null) {
      final footerIndex = int.tryParse(footerMatch.group(1)!) ?? 0;
      final paragraphIndex = int.tryParse(footerMatch.group(2)!) ?? 0;
      final imageIndex = int.tryParse(footerMatch.group(3) ?? '') ?? 0;
      return 4000000 + footerIndex * 10000 + paragraphIndex * 100 + imageIndex;
    }

    final fallbackImageMatch = RegExp(
      r'(?:docx|pptx?|pdf|doc).*?image\s+(\d+)',
    ).firstMatch(normalized);
    if (fallbackImageMatch != null) {
      return 5000000 + (int.tryParse(fallbackImageMatch.group(1)!) ?? 0);
    }

    return 1 << 30;
  }

  static Future<void> _deleteTemporaryExtractedImage(String path) async {
    final normalized = path.trim();
    if (normalized.isEmpty) {
      return;
    }
    try {
      final file = File(normalized);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup failures for temporary OCR assets.
    }
  }

  static int? _diagnosticInt(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value.trim());
    }
    return null;
  }

  static bool? _diagnosticBool(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
        return true;
      }
      if (normalized == 'false' || normalized == '0' || normalized == 'no') {
        return false;
      }
    }
    return null;
  }

  static String _diagnosticString(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value == null) {
      return '';
    }
    return '$value'.trim();
  }

  static Map<String, Object?> _mergeDiagnostics(
    Map<String, Object?> primary,
    Map<String, Object?> secondary,
  ) {
    final merged = <String, Object?>{...primary, ...secondary};
    final recoverySucceeded =
        (_diagnosticBool(secondary, 'structured_document_recovery_used') ??
            false) &&
        ((_diagnosticInt(
                  secondary,
                  'structured_document_recovery_final_text_chars',
                ) ??
                0) >
            0);
    if (recoverySucceeded) {
      merged.remove('failure_reason');
    }
    return merged;
  }

  static List<ExtractedImageModel> _normalizeExtractedImages(
    Iterable<ExtractedImageModel> images, {
    String? enforcedSourceFileName,
  }) {
    final requestedSource = enforcedSourceFileName?.trim() ?? '';
    final seenPaths = <String>{};
    final out = <ExtractedImageModel>[];

    for (final image in images) {
      if (out.length >= _maxExtractedImages) {
        break;
      }

      final normalizedPath = image.path.trim();
      if (normalizedPath.isEmpty) {
        continue;
      }

      final key = normalizedPath.toLowerCase();
      if (seenPaths.contains(key)) {
        continue;
      }
      seenPaths.add(key);

      final normalizedSource = requestedSource.isNotEmpty
          ? requestedSource
          : image.sourceFileName.trim();
      final mimeType = image.mimeType?.trim();
      final width = image.width;
      final height = image.height;

      out.add(
        ExtractedImageModel(
          path: normalizedPath,
          sourceFileName: normalizedSource,
          mimeType: (mimeType == null || mimeType.isEmpty) ? null : mimeType,
          width: (width != null && width > 0) ? width : null,
          height: (height != null && height > 0) ? height : null,
          ocrSourceTag: image.ocrSourceTag?.trim().isNotEmpty == true
              ? image.ocrSourceTag!.trim()
              : null,
        ),
      );
    }

    return out;
  }

  static String? _mimeTypeFromExtension(String ext) {
    switch (ext.toLowerCase()) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'bmp':
        return 'image/bmp';
      case 'tif':
      case 'tiff':
        return 'image/tiff';
      case 'webp':
        return 'image/webp';
      default:
        return null;
    }
  }

  static String _fileNameFromPath(String path) {
    final normalized = path.replaceAll('\\', '/').trim();
    if (normalized.isEmpty) {
      return '';
    }
    return normalized.split('/').last;
  }

  static Future<String> _extractFromTextFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }

    try {
      final bytes = await file.readAsBytes();
      return _normalize(_decodeWithFallback(bytes));
    } catch (_) {
      return '';
    }
  }

  static bool _isStructuredExtension(String ext) {
    return ext == 'pdf' ||
        ext == 'doc' ||
        ext == 'docx' ||
        ext == 'docm' ||
        ext == 'ppt' ||
        ext == 'pptx' ||
        ext == 'pptm';
  }

  static Future<String> _sniffStructuredExtension(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }

    try {
      final bytes = await file.readAsBytes();
      if (bytes.length >= 5 &&
          bytes[0] == 0x25 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x44 &&
          bytes[3] == 0x46 &&
          bytes[4] == 0x2D) {
        return 'pdf';
      }

      // OpenXML docs are ZIP containers and should start with PK.
      if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
        return '';
      }

      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      var hasWord = false;
      var hasPpt = false;

      for (final entry in archive.files) {
        final name = entry.name.replaceAll('\\', '/').toLowerCase();
        if (name == 'word/document.xml' || name.startsWith('word/')) {
          hasWord = true;
        }
        if (name.startsWith('ppt/slides/slide') && name.endsWith('.xml')) {
          hasPpt = true;
        }
        if (hasWord || hasPpt) {
          break;
        }
      }

      if (hasWord) {
        return 'docx';
      }
      if (hasPpt) {
        return 'pptx';
      }
    } catch (_) {
      return '';
    }

    return '';
  }

  static Future<String> _extractFromDocx(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }
    try {
      final bytes = await file.readAsBytes();
      return await Isolate.run(() => _extractFromDocxBytes(bytes));
    } catch (_) {
      return '';
    }
  }

  static Future<String> _extractFromPptx(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }
    try {
      final bytes = await file.readAsBytes();
      return await Isolate.run(() => _extractFromPptxBytes(bytes));
    } catch (_) {
      return '';
    }
  }

  static String _extractFromDocxBytes(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final xmlParts = <_ZipXmlPart>[];

      for (final entry in archive.files) {
        if (!entry.isFile) {
          continue;
        }
        final name = entry.name.replaceAll('\\', '/').toLowerCase();
        final isIncluded =
            name == 'word/document.xml' ||
            name.startsWith('word/header') ||
            name.startsWith('word/footer') ||
            name == 'word/footnotes.xml' ||
            name == 'word/endnotes.xml';
        if (!isIncluded) {
          continue;
        }

        final xml = _zipEntryXmlContent(entry.content);
        if (xml.isEmpty) {
          continue;
        }
        xmlParts.add(_ZipXmlPart(name: name, xml: xml));
      }

      if (xmlParts.isEmpty) {
        return '';
      }
      return _normalize(_extractTextFromDocxXmlParts(xmlParts), ext: 'docx');
    } catch (_) {
      return '';
    }
  }

  static String _extractFromPptxBytes(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final xmlParts = <_ZipXmlPart>[];

      for (final entry in archive.files) {
        if (!entry.isFile) {
          continue;
        }
        final name = entry.name.replaceAll('\\', '/').toLowerCase();
        final isIncluded =
            name.startsWith('ppt/slides/slide') && name.endsWith('.xml');
        if (!isIncluded) {
          continue;
        }

        final xml = _zipEntryXmlContent(entry.content);
        if (xml.isEmpty) {
          continue;
        }
        xmlParts.add(_ZipXmlPart(name: name, xml: xml));
      }

      if (xmlParts.isEmpty) {
        return '';
      }
      return _normalize(_extractTextFromPptxXmlParts(xmlParts), ext: 'pptx');
    } catch (_) {
      return '';
    }
  }

  static String _zipEntryXmlContent(Object? content) {
    if (content is List<int>) {
      return utf8.decode(content, allowMalformed: true);
    }
    if (content is Uint8List) {
      return utf8.decode(content, allowMalformed: true);
    }
    if (content is String) {
      return content;
    }
    return '';
  }

  static String _extractTextFromDocxXmlParts(List<_ZipXmlPart> xmlParts) {
    final ordered = [...xmlParts]
      ..sort((left, right) => left.name.compareTo(right.name));
    final chunks = <String>[];
    for (final part in ordered) {
      try {
        final doc = XmlDocument.parse(part.xml);
        final values = <String>[];
        for (final paragraph in doc.descendants.whereType<XmlElement>()) {
          if (_localName(paragraph) != 'p') {
            continue;
          }
          final text = _extractOpenXmlParagraphText(paragraph);
          if (text.isEmpty) {
            continue;
          }
          final isListParagraph =
              _hasDescendant(paragraph, 'numpr') ||
              (_firstAttributeValue(paragraph, const ['val']) ?? '')
                  .toLowerCase()
                  .contains('list');
          final line = isListParagraph && !_startsWithListMarker(text)
              ? '\u2022 $text'
              : text;
          values.add(line);
        }
        if (values.isNotEmpty) {
          chunks.add(values.join('\n'));
        }
      } catch (_) {
        continue;
      }
    }
    return chunks.join('\n\n');
  }

  static String _extractTextFromPptxXmlParts(List<_ZipXmlPart> xmlParts) {
    final ordered = [...xmlParts]
      ..sort((left, right) => left.name.compareTo(right.name));
    final slides = <String>[];
    for (final part in ordered) {
      try {
        final doc = XmlDocument.parse(part.xml);
        final lines = <String>[];
        for (final paragraph in doc.descendants.whereType<XmlElement>()) {
          if (_localName(paragraph) != 'p') {
            continue;
          }
          final text = _extractOpenXmlParagraphText(paragraph);
          if (text.isEmpty) {
            continue;
          }
          final hasBullet =
              _hasDescendant(paragraph, 'buchar') ||
              _hasDescendant(paragraph, 'buautonum');
          lines.add(
            hasBullet && !_startsWithListMarker(text) ? '\u2022 $text' : text,
          );
        }
        if (lines.isNotEmpty) {
          slides.add(lines.join('\n'));
          continue;
        }
        final looseText = doc.descendants
            .whereType<XmlElement>()
            .where((element) => _localName(element) == 't')
            .map(
              (element) =>
                  element.innerText.replaceAll(RegExp(r'\s+'), ' ').trim(),
            )
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        if (looseText.isNotEmpty) {
          slides.add(looseText.join('\n'));
        }
      } catch (_) {
        continue;
      }
    }
    return slides.join('\n\n');
  }

  static String _extractOpenXmlParagraphText(XmlElement paragraph) {
    final buffer = StringBuffer();
    for (final node in paragraph.descendants) {
      if (node is! XmlElement) {
        continue;
      }
      switch (_localName(node)) {
        case 't':
          buffer.write(node.innerText);
          break;
        case 'tab':
          buffer.write(' ');
          break;
        case 'br':
        case 'cr':
          buffer.write(' ');
          break;
        default:
          break;
      }
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool _hasDescendant(XmlElement element, String localName) {
    return element.descendants.whereType<XmlElement>().any(
      (candidate) => _localName(candidate) == localName,
    );
  }

  static String _localName(XmlNode node) {
    if (node is XmlElement) {
      return node.name.local.toLowerCase();
    }
    return '';
  }

  static String? _firstAttributeValue(
    XmlElement element,
    List<String> localNames,
  ) {
    for (final candidate in element.descendants.whereType<XmlElement>()) {
      for (final attribute in candidate.attributes) {
        final name = attribute.name.local.toLowerCase();
        if (localNames.any((value) => value.toLowerCase() == name)) {
          final value = attribute.value.trim();
          if (value.isNotEmpty) {
            return value;
          }
        }
      }
    }
    return null;
  }

  static bool _startsWithListMarker(String text) {
    return RegExp(r'^(?:[-*\u2022]|\d+[\.\)])\s+').hasMatch(text.trimLeft());
  }

  static Future<String> _extractGenericReadableText(
    String path, {
    String? ext,
  }) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }

    try {
      final bytes = await file.readAsBytes();
      final decoded = _decodeWithFallback(bytes);
      final normalized = _normalize(decoded, ext: ext);
      if (normalized.isEmpty) {
        return '';
      }

      final readableRatio = _readableRatio(normalized);
      if (readableRatio < 0.55) {
        return '';
      }
      return normalized;
    } catch (_) {
      return '';
    }
  }

  static String _normalize(String input, {String? ext}) {
    if (input.isEmpty) {
      return '';
    }
    final structuredCleanup = _isStructuredExtension(ext ?? '');
    var cleaned = _repairCommonArtifacts(input)
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), ' ')
        .replaceAll(RegExp(r'\r\n?'), '\n');
    if (structuredCleanup) {
      cleaned = _cleanupStructuredDocumentArtifacts(cleaned);
    }
    cleaned = cleaned
        .split('\n')
        .map(
          (line) => _normalizeExtractedLine(
            line,
            structuredCleanup: structuredCleanup,
          ),
        )
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (cleaned.length > _maxExtractedChars) {
      cleaned = cleaned.substring(0, _maxExtractedChars);
    }
    return cleaned;
  }

  static String _repairCommonArtifacts(String input) {
    var repaired = input
        .replaceAll(
          String.fromCharCodes(const [0x00E2, 0x20AC, 0x00A2]),
          '\u2022',
        )
        .replaceAll(
          String.fromCharCodes(const [0x00E2, 0x20AC, 0x201C]),
          '\u2013',
        )
        .replaceAll(
          String.fromCharCodes(const [0x00E2, 0x20AC, 0x201D]),
          '\u2014',
        )
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x02DC]), "'")
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x2122]), "'")
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x0153]), '"')
        .replaceAll(String.fromCharCodes(const [0x00E2, 0x20AC, 0x009D]), '"')
        .replaceAll('\u00A0', ' ');
    _artifactReplacements.forEach((from, to) {
      repaired = repaired.replaceAll(from, to);
    });
    return repaired;
  }

  static String _normalizeExtractedLine(
    String line, {
    bool structuredCleanup = false,
  }) {
    if (line.trim().isEmpty) {
      return '';
    }
    var normalized = line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    if (structuredCleanup) {
      normalized = _stripResidualMarkupTags(normalized);
      normalized = _decodeXmlEntities(
        normalized,
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (normalized.isEmpty ||
          _shouldRejectStructuredArtifactLine(normalized)) {
        return '';
      }
    }
    normalized = normalized.replaceAllMapped(
      RegExp(r'^\s*[\u2022\u25CB\u25E6\u25AA\u25CF\u25B8\u25BA]\s*'),
      (_) => '\u2022 ',
    );
    normalized = normalized.replaceAllMapped(
      RegExp(r'^\s*[-*\u2013\u2014]\s+'),
      (_) => '- ',
    );
    normalized = normalized.replaceAllMapped(
      RegExp(r'^\s*\((\d+)\)\s+'),
      (match) => '${match.group(1)}. ',
    );
    normalized = normalized.replaceAllMapped(
      RegExp(r'^\s*(\d+)\)\s+'),
      (match) => '${match.group(1)}. ',
    );
    normalized = normalized.replaceAllMapped(
      RegExp(r'^\s*(\d+)[\)\.]?\s+'),
      (match) => '${match.group(1)}. ',
    );
    normalized = normalized.replaceAllMapped(
      RegExp(r'^\s*([IVXLCDM]+)\.\s+', caseSensitive: false),
      (match) => '${match.group(1)}. ',
    );
    normalized = normalized.replaceAllMapped(
      RegExp(r'^\s*([A-Za-z])[\.\)]\s+'),
      (match) => '${match.group(1)}. ',
    );
    if (structuredCleanup && _shouldRejectStructuredArtifactLine(normalized)) {
      return '';
    }
    return normalized;
  }

  static String _cleanupStructuredDocumentArtifacts(String input) {
    return _decodeXmlEntities(
      input
          .replaceAll(_xmlDeclarationPattern, '\n')
          .replaceAll(_xmlCommentPattern, '\n')
          .replaceAll(_doctypePattern, '\n')
          .replaceAll(_svgBlockPattern, '\n')
          .replaceAll(_cdataBoundaryPattern, '')
          .replaceAll(_xmlTagPattern, ' '),
    );
  }

  static String _stripResidualMarkupTags(String input) {
    return input.replaceAll(_xmlTagPattern, ' ');
  }

  static String _decodeXmlEntities(String input) {
    return input.replaceAllMapped(_xmlEntityPattern, (match) {
      final entity = match.group(0) ?? '';
      final lower = entity.toLowerCase();
      switch (lower) {
        case '&nbsp;':
          return ' ';
        case '&amp;':
          return '&';
        case '&lt;':
          return '<';
        case '&gt;':
          return '>';
        case '&quot;':
          return '"';
        case '&apos;':
          return "'";
      }

      if (lower.startsWith('&#x') && lower.endsWith(';')) {
        final value = int.tryParse(
          lower.substring(3, lower.length - 1),
          radix: 16,
        );
        return _decodedEntityOrFallback(value, entity);
      }
      if (lower.startsWith('&#') && lower.endsWith(';')) {
        final value = int.tryParse(lower.substring(2, lower.length - 1));
        return _decodedEntityOrFallback(value, entity);
      }
      return entity;
    });
  }

  static String _decodedEntityOrFallback(int? value, String fallback) {
    if (value == null || value <= 0) {
      return fallback;
    }
    try {
      final decoded = String.fromCharCode(value);
      return RegExp(r'[\x20-\x7E\u00A0-\uFFFD]').hasMatch(decoded)
          ? decoded
          : fallback;
    } catch (_) {
      return fallback;
    }
  }

  static bool _shouldRejectStructuredArtifactLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('<?xml') ||
        lower.startsWith('<svg') ||
        lower.startsWith('<path')) {
      return true;
    }
    if (_residualMarkupPattern.hasMatch(trimmed)) {
      return true;
    }

    final naturalWordCount = _naturalWordPattern.allMatches(trimmed).length;
    final attributeMatches = _structuredAttributePattern
        .allMatches(trimmed)
        .length;
    final symbolHeavyRatio = _symbolHeavyRatio(trimmed);

    if (attributeMatches >= 2) {
      return true;
    }
    if (attributeMatches == 1 &&
        naturalWordCount < 3 &&
        symbolHeavyRatio > 0.18) {
      return true;
    }
    if (_packageMetadataPattern.hasMatch(trimmed)) {
      return true;
    }
    if (_coordinateBlobPattern.hasMatch(trimmed) && naturalWordCount < 3) {
      return true;
    }
    if (_looksLikeVectorPathData(trimmed) && naturalWordCount < 3) {
      return true;
    }
    if (symbolHeavyRatio > 0.32 && naturalWordCount < 3) {
      return true;
    }
    return false;
  }

  static bool _looksLikeVectorPathData(String input) {
    final trimmed = input.trim();
    if (trimmed.length < 24 || !_vectorCommandOnlyPattern.hasMatch(trimmed)) {
      return false;
    }
    final commandCount = _vectorCommandPattern.allMatches(trimmed).length;
    final digitCount = _digitPattern.allMatches(trimmed).length;
    return commandCount >= 2 && digitCount >= 4;
  }

  static double _symbolHeavyRatio(String input) {
    var significantChars = 0;
    var symbolChars = 0;
    for (final rune in input.runes) {
      final char = String.fromCharCode(rune);
      if (RegExp(r'\s').hasMatch(char)) {
        continue;
      }
      significantChars += 1;
      if (!_alphanumericPattern.hasMatch(char)) {
        symbolChars += 1;
      }
    }
    if (significantChars == 0) {
      return 0;
    }
    return symbolChars / significantChars;
  }

  static String _decodeWithFallback(List<int> bytes) {
    if (bytes.isEmpty) {
      return '';
    }

    for (final decoder in _textDecoders) {
      try {
        final decoded = decoder(bytes).trim();
        if (decoded.isNotEmpty) {
          return decoded;
        }
      } catch (_) {
        continue;
      }
    }

    try {
      return String.fromCharCodes(Uint8List.fromList(bytes)).trim();
    } catch (_) {
      return '';
    }
  }

  static double _readableRatio(String text) {
    if (text.isEmpty) {
      return 0;
    }
    var readable = 0;
    for (final rune in text.runes) {
      final c = String.fromCharCode(rune);
      final isReadable = _readableCharPattern.hasMatch(c);
      if (isReadable) {
        readable += 1;
      }
    }
    return readable / text.runes.length;
  }

  static String _extension(String path) {
    final normalized = path.replaceAll('\\', '/');
    final last = normalized.split('/').last;
    final dot = last.lastIndexOf('.');
    if (dot < 0 || dot == last.length - 1) {
      return '';
    }
    return last.substring(dot + 1).toLowerCase();
  }

  static String _resolveExtension(String path, {String? fileNameHint}) {
    final pathExt = _extension(path);
    if (pathExt.isNotEmpty) {
      return pathExt;
    }
    if (fileNameHint == null || fileNameHint.trim().isEmpty) {
      return '';
    }
    return _extension(fileNameHint.trim());
  }
}

class _ZipXmlPart {
  const _ZipXmlPart({required this.name, required this.xml});

  final String name;
  final String xml;
}

class _NativeTextExtractionResult {
  const _NativeTextExtractionResult({
    required this.text,
    required this.diagnostics,
  });

  final String text;
  final Map<String, Object?> diagnostics;
}

class _StructuredDocumentRecoveryResult {
  const _StructuredDocumentRecoveryResult({
    required this.text,
    required this.diagnostics,
  });

  final String text;
  final Map<String, Object?> diagnostics;
}

class _StructuredBaseTextRecovery {
  const _StructuredBaseTextRecovery({
    required this.text,
    required this.anchorLineIndexes,
  });

  const _StructuredBaseTextRecovery.empty()
    : text = '',
      anchorLineIndexes = const <String, int>{};

  factory _StructuredBaseTextRecovery.fromMap(Map<String, Object?> map) {
    final rawAnchors = map['anchor_line_indexes'];
    final anchorLineIndexes = <String, int>{};
    if (rawAnchors is Map) {
      rawAnchors.forEach((key, value) {
        final normalizedKey = '$key'.trim().toLowerCase();
        final normalizedValue = value is num
            ? value.toInt()
            : int.tryParse('$value'.trim());
        if (normalizedKey.isNotEmpty &&
            normalizedValue != null &&
            normalizedValue >= 0) {
          anchorLineIndexes[normalizedKey] = normalizedValue;
        }
      });
    }
    return _StructuredBaseTextRecovery(
      text: '${map['text'] ?? ''}'.trim(),
      anchorLineIndexes: anchorLineIndexes,
    );
  }

  final String text;
  final Map<String, int> anchorLineIndexes;
}

class _RecoveredStructuredOcrBlock {
  const _RecoveredStructuredOcrBlock({
    required this.text,
    required this.sourceTag,
  });

  final String text;
  final String sourceTag;
}
