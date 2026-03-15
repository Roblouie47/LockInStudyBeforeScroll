import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

import 'native_channel_service.dart';

class FileTextExtractionService {
  FileTextExtractionService._();

  static const int _maxProcessableFileBytes = 20 * 1024 * 1024;
  static const int _maxExtractedChars = 200000;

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

    final ext = _resolveExtension(path, fileNameHint: fileNameHint);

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

  static Future<String> _extractFromTextFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }

    try {
      return _normalize(await file.readAsString());
    } catch (_) {
      try {
        final bytes = await file.readAsBytes();
        return _normalize(latin1.decode(bytes, allowInvalid: true));
      } catch (_) {
        return '';
      }
    }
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
    return _normalize(_extractTextFromXmlParts(xmlParts));
  }

  static Future<String> _extractFromPptx(String path) async {
    final xmlParts = await _readZipXmlParts(
      path,
      (name) => name.startsWith('ppt/slides/slide') && name.endsWith('.xml'),
    );
    if (xmlParts.isEmpty) {
      return '';
    }
    return _normalize(_extractTextFromXmlParts(xmlParts));
  }

  static Future<List<String>> _readZipXmlParts(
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
      final out = <String>[];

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
          out.add(utf8.decode(content, allowMalformed: true));
          continue;
        }
        if (content is Uint8List) {
          out.add(utf8.decode(content, allowMalformed: true));
          continue;
        }
        if (content is String) {
          out.add(content);
          continue;
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static String _extractTextFromXmlParts(List<String> xmlParts) {
    final chunks = <String>[];
    for (final xml in xmlParts) {
      try {
        final doc = XmlDocument.parse(xml);
        final values = doc.descendants
            .whereType<XmlText>()
            .map((node) => node.value.trim())
            .where((value) => value.isNotEmpty)
            .toList();
        if (values.isNotEmpty) {
          chunks.add(values.join(' '));
        }
      } catch (_) {
        continue;
      }
    }
    return chunks.join('\n\n');
  }

  static Future<String> _extractGenericReadableText(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return '';
    }

    try {
      final bytes = await file.readAsBytes();
      final decoded = utf8.decode(bytes, allowMalformed: true);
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
    var cleaned = input
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), ' ')
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (cleaned.length > _maxExtractedChars) {
      cleaned = cleaned.substring(0, _maxExtractedChars);
    }
    return cleaned;
  }

  static double _readableRatio(String text) {
    if (text.isEmpty) {
      return 0;
    }
    var readable = 0;
    for (final rune in text.runes) {
      final c = String.fromCharCode(rune);
      final isReadable =
          RegExp(r'[A-Za-z0-9\s\.,;:!\?\-\(\)/\[\]"\' ']').hasMatch(c);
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

  static String _resolveExtension(
    String path, {
    String? fileNameHint,
  }) {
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
