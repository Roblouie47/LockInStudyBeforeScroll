import 'dart:convert';
import 'dart:io';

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

  static Future<String> extractTextFromFile(
    String path, {
    String? fileNameHint,
  }) async {
    final source = File(path);
    if (!await source.exists()) {
      return '';
    }
    if (await source.length() > _maxProcessableFileBytes) {
      return '';
    }

    final native = await _safeNativeExtract(path, fileNameHint: fileNameHint);
    if (native.isNotEmpty) {
      return native;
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

    if (ext == 'docx' || ext == 'docm') {
      final docx = await _extractFromDocx(path);
      if (docx.isNotEmpty) {
        return docx;
      }
    }

    if (ext == 'pptx' || ext == 'pptm') {
      final pptx = await _extractFromPptx(path);
      if (pptx.isNotEmpty) {
        return pptx;
      }
    }

    if (_textLikeExtensions.contains(ext)) {
      final text = await _extractFromTextFile(path);
      if (text.isNotEmpty) {
        return text;
      }
    }

    return _extractGenericReadableText(path);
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

    var ext = _resolveExtension(path, fileNameHint: fileNameHint);
    if (ext.isEmpty || !_isStructuredExtension(ext)) {
      final sniffed = await _sniffStructuredExtension(path);
      if (sniffed.isNotEmpty) {
        ext = sniffed;
      }
    }

    if (ext == 'docx' || ext == 'docm') {
      final images = await _extractOpenXmlImages(
        path,
        sourceFileName: normalizedSourceFileName,
        include: (name) => name.startsWith('word/media/'),
      );
      return _normalizeExtractedImages(
        images,
        enforcedSourceFileName: normalizedSourceFileName,
      );
    }

    if (ext == 'pptx' || ext == 'pptm') {
      final images = await _extractOpenXmlImages(
        path,
        sourceFileName: normalizedSourceFileName,
        include: (name) => name.startsWith('ppt/media/'),
      );
      return _normalizeExtractedImages(
        images,
        enforcedSourceFileName: normalizedSourceFileName,
      );
    }

    return const <ExtractedImageModel>[];
  }

  static Future<String> _safeNativeExtract(
    String path, {
    String? fileNameHint,
  }) async {
    try {
      final text = await NativeChannelService.extractTextFromFile(
        path,
        fileNameHint: fileNameHint,
      );
      return _normalize(text);
    } on PlatformException {
      return '';
    } catch (_) {
      return '';
    }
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
        ),
      );
    }

    return out;
  }

  static Future<List<ExtractedImageModel>> _extractOpenXmlImages(
    String path, {
    required String sourceFileName,
    required bool Function(String normalizedName) include,
  }) async {
    final parts = await _readZipBinaryParts(path, include);
    if (parts.isEmpty) {
      return const <ExtractedImageModel>[];
    }

    final outputDir = await _prepareFallbackImageOutputDirectory(
      sourceFileName,
      path,
    );

    final images = <ExtractedImageModel>[];
    for (var index = 0; index < parts.length; index += 1) {
      if (images.length >= _maxExtractedImages) {
        break;
      }

      final part = parts[index];
      if (!_looksLikeImage(part.bytes)) {
        continue;
      }

      final ext =
          _imageExtensionFromBytes(part.bytes) ??
          _extension(part.name).trim().toLowerCase();
      final suffix = ext.isEmpty ? '.png' : '.$ext';
      final fileName =
          'img_${(images.length + 1).toString().padLeft(3, '0')}$suffix';
      final outputFile = File('${outputDir.path}/$fileName');
      try {
        await outputFile.writeAsBytes(part.bytes, flush: true);
      } catch (_) {
        continue;
      }

      images.add(
        ExtractedImageModel(
          path: outputFile.path,
          sourceFileName: sourceFileName,
          mimeType: _mimeTypeFromExtension(ext),
        ),
      );
    }

    return images;
  }

  static Future<Directory> _prepareFallbackImageOutputDirectory(
    String sourceFileName,
    String path,
  ) async {
    final normalizedToken = sourceFileName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '')
        .trim();
    final token = normalizedToken.isEmpty ? 'source' : normalizedToken;
    final hash = (sourceFileName + path).hashCode.abs().toRadixString(16);
    final directory = Directory(
      '${Directory.systemTemp.path}/lockin_extracted_images/${token}_$hash',
    );
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    await directory.create(recursive: true);
    return directory;
  }

  static Future<List<_ZipBinaryPart>> _readZipBinaryParts(
    String path,
    bool Function(String normalizedName) include,
  ) async {
    final file = File(path);
    if (!await file.exists()) {
      return const <_ZipBinaryPart>[];
    }

    try {
      final bytes = await file.readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final out = <_ZipBinaryPart>[];

      for (final entry in archive.files) {
        if (!entry.isFile) {
          continue;
        }
        final name = entry.name.replaceAll('\\', '/').toLowerCase();
        if (!include(name)) {
          continue;
        }

        final content = entry.content;
        if (content is Uint8List) {
          out.add(_ZipBinaryPart(name: name, bytes: content));
        } else if (content is List<int>) {
          out.add(_ZipBinaryPart(name: name, bytes: List<int>.from(content)));
        }
      }
      return out;
    } catch (_) {
      return const <_ZipBinaryPart>[];
    }
  }

  static bool _looksLikeImage(List<int> bytes) {
    return _imageExtensionFromBytes(bytes) != null;
  }

  static String? _imageExtensionFromBytes(List<int> bytes) {
    if (bytes.length < 12) {
      return null;
    }
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return 'jpg';
    }
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
      return 'gif';
    }
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'bmp';
    }
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    if ((bytes[0] == 0x49 && bytes[1] == 0x49 && bytes[2] == 0x2A) ||
        (bytes[0] == 0x4D && bytes[1] == 0x4D && bytes[3] == 0x2A)) {
      return 'tif';
    }
    return null;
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
    final xmlParts = await _readZipXmlParts(
      path,
      (name) =>
          name == 'word/document.xml' ||
          name.startsWith('word/header') ||
          name.startsWith('word/footer') ||
          name == 'word/footnotes.xml' ||
          name == 'word/endnotes.xml',
    );
    if (xmlParts.isEmpty) {
      return '';
    }
    return _normalize(_extractTextFromDocxXmlParts(xmlParts));
  }

  static Future<String> _extractFromPptx(String path) async {
    final xmlParts = await _readZipXmlParts(
      path,
      (name) => name.startsWith('ppt/slides/slide') && name.endsWith('.xml'),
    );
    if (xmlParts.isEmpty) {
      return '';
    }
    return _normalize(_extractTextFromPptxXmlParts(xmlParts));
  }

  static Future<List<_ZipXmlPart>> _readZipXmlParts(
    String path,
    bool Function(String normalizedName) include,
  ) async {
    final file = File(path);
    if (!await file.exists()) {
      return const [];
    }

    try {
      final bytes = await file.readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final out = <_ZipXmlPart>[];

      for (final entry in archive.files) {
        if (!entry.isFile) {
          continue;
        }
        final name = entry.name.replaceAll('\\', '/').toLowerCase();
        if (!include(name)) {
          continue;
        }

        final content = entry.content;
        if (content is List<int>) {
          out.add(
            _ZipXmlPart(
              name: name,
              xml: utf8.decode(content, allowMalformed: true),
            ),
          );
          continue;
        }
        if (content is Uint8List) {
          out.add(
            _ZipXmlPart(
              name: name,
              xml: utf8.decode(content, allowMalformed: true),
            ),
          );
          continue;
        }
        if (content is String) {
          out.add(_ZipXmlPart(name: name, xml: content));
          continue;
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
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

  static Future<String> _extractGenericReadableText(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }

    try {
      final bytes = await file.readAsBytes();
      final decoded = _decodeWithFallback(bytes);
      final normalized = _normalize(decoded);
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

  static String _normalize(String input) {
    if (input.isEmpty) {
      return '';
    }
    var cleaned = _repairCommonArtifacts(input)
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), ' ')
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .split('\n')
        .map(_normalizeExtractedLine)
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

  static String _normalizeExtractedLine(String line) {
    if (line.trim().isEmpty) {
      return '';
    }
    var normalized = line.replaceAll(RegExp(r'[ \t]+'), ' ').trimRight();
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
    return normalized;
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

class _ZipBinaryPart {
  const _ZipBinaryPart({required this.name, required this.bytes});

  final String name;
  final List<int> bytes;
}
