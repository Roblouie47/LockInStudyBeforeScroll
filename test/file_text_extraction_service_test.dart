import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/file_text_extraction_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('lockin/native');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'extractTextFromFile') {
        return null;
      }

      final args = Map<String, dynamic>.from(call.arguments as Map);
      final path = (args['path'] as String).toLowerCase();
      if (path.endsWith('.pdf')) {
        return 'PDF text extracted natively';
      }

      throw PlatformException(code: 'UNAVAILABLE');
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('extracts text from txt via file fallback', () async {
    final tempDir = await Directory.systemTemp.createTemp('lockin_extract_txt');
    final file = File('${tempDir.path}/sample.txt');
    await file.writeAsString('Study session notes for biology chapter 1.');

    final text = await FileTextExtractionService.extractTextFromFile(file.path);

    expect(text, contains('biology chapter 1'));
  });

  test('extracts text from docx via zipped XML fallback', () async {
    final tempDir = await Directory.systemTemp.createTemp('lockin_extract_docx');
    final file = File('${tempDir.path}/sample.docx');
    await file.writeAsBytes(
      _zipWithXml({
        'word/document.xml':
            '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Lock flow reliability checklist</w:t></w:r></w:p></w:body></w:document>',
      }),
    );

    final text = await FileTextExtractionService.extractTextFromFile(file.path);

    expect(text, contains('Lock flow reliability checklist'));
  });

  test('extracts text from pptx via zipped XML fallback', () async {
    final tempDir = await Directory.systemTemp.createTemp('lockin_extract_pptx');
    final file = File('${tempDir.path}/sample.pptx');
    await file.writeAsBytes(
      _zipWithXml({
        'ppt/slides/slide1.xml':
            '<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree><a:t xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">Spaced repetition improves retention</a:t></p:spTree></p:cSld></p:sld>',
      }),
    );

    final text = await FileTextExtractionService.extractTextFromFile(file.path);

    expect(text, contains('Spaced repetition improves retention'));
  });

  test('extracts text from pdf using native channel path', () async {
    final tempDir = await Directory.systemTemp.createTemp('lockin_extract_pdf');
    final file = File('${tempDir.path}/sample.pdf');
    await file.writeAsBytes(const [37, 80, 68, 70]);

    final text = await FileTextExtractionService.extractTextFromFile(file.path);

    expect(text, equals('PDF text extracted natively'));
  });
}

List<int> _zipWithXml(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(
      ArchiveFile(entry.key, entry.value.length, entry.value.codeUnits),
    );
  }
  return ZipEncoder().encode(archive)!;
}
