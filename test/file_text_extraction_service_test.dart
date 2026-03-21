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

  test('normalizes em dash list markers in plain extracted text', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'lockin_extract_dash_bullets',
    );
    final file = File('${tempDir.path}/sample.txt');
    await file.writeAsString('— Photosynthesis - converts light into energy');

    final text = await FileTextExtractionService.extractTextFromFile(file.path);

    expect(text, startsWith('- Photosynthesis - converts light into energy'));
  });

  test(
    'normalizes more bullet and numbering styles for structured parsing',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_extract_list_styles',
      );
      final file = File('${tempDir.path}/sample.txt');
      await file.writeAsString('''
○ Sender
▪ Receiver
► Message
(1) Feedback
II. Noise
A. Context
''');

      final text = await FileTextExtractionService.extractTextFromFile(
        file.path,
      );

      expect(text, contains('\u2022 Sender'));
      expect(text, contains('\u2022 Receiver'));
      expect(text, contains('\u2022 Message'));
      expect(text, contains('1. Feedback'));
      expect(text, contains('II. Noise'));
      expect(text, contains('A. Context'));
    },
  );

  test('extracts text from docx via zipped XML fallback', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'lockin_extract_docx',
    );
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

  test(
    'preserves docx paragraph structure, bullets, and numbered lines',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_extract_docx_structured',
      );
      final file = File('${tempDir.path}/structured.docx');
      await file.writeAsBytes(
        _zipWithXml({
          'word/document.xml': '''
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p><w:r><w:t>Communication Basics</w:t></w:r></w:p>
    <w:p>
      <w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>
      <w:r><w:t>Sender - source of the message</w:t></w:r>
    </w:p>
    <w:p>
      <w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>
      <w:r><w:t>Receiver - person who gets the message</w:t></w:r>
    </w:p>
    <w:p><w:r><w:t>Elements of communication:</w:t></w:r></w:p>
    <w:p><w:r><w:t>1. Sender</w:t></w:r></w:p>
    <w:p><w:r><w:t>2. Receiver</w:t></w:r></w:p>
  </w:body>
</w:document>
''',
        }),
      );

      final text = await FileTextExtractionService.extractTextFromFile(
        file.path,
      );

      expect(text, contains('Communication Basics'));
      expect(text, contains('\u2022 Sender - source of the message'));
      expect(text, contains('\u2022 Receiver - person who gets the message'));
      expect(text, contains('1. Sender'));
      expect(text, contains('2. Receiver'));
    },
  );

  test('extracts text from pptx via zipped XML fallback', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'lockin_extract_pptx',
    );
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

  test(
    'preserves pptx bullets and slide paragraph breaks in XML fallback',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_extract_pptx_structured',
      );
      final file = File('${tempDir.path}/slides.pptx');
      await file.writeAsBytes(
        _zipWithXml({
          'ppt/slides/slide1.xml': '''
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <p:cSld>
    <p:spTree>
      <p:sp>
        <p:txBody>
          <a:p><a:r><a:t>Biology Review</a:t></a:r></a:p>
          <a:p>
            <a:pPr><a:buChar char="*"/></a:pPr>
            <a:r><a:t>Photosynthesis - converts light into chemical energy</a:t></a:r>
          </a:p>
        </p:txBody>
      </p:sp>
    </p:spTree>
  </p:cSld>
</p:sld>
''',
        }),
      );

      final text = await FileTextExtractionService.extractTextFromFile(
        file.path,
      );

      expect(text, contains('Biology Review'));
      expect(
        text,
        contains('\u2022 Photosynthesis - converts light into chemical energy'),
      );
    },
  );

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
