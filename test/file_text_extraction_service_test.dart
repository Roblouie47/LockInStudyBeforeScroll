import 'dart:convert';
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
          if (call.method == 'extractTextFromFile') {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            final path = (args['path'] as String).toLowerCase();
            if (path.endsWith('.pdf')) {
              return 'PDF text extracted natively';
            }

            throw PlatformException(code: 'UNAVAILABLE');
          }

          if (call.method == 'extractImagesFromFile') {
            return const <Map<String, Object?>>[];
          }

          return null;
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

  test(
    'extracts embedded images from docx while preserving text extraction',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_extract_docx_images',
      );
      final file = File('${tempDir.path}/with_images.docx');
      await file.writeAsBytes(
        _zipWithEntries({
          'word/document.xml':
              '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Word text for quiz generation</w:t></w:r></w:p></w:body></w:document>',
          'word/media/image1.png': _tinyPngBytes,
        }),
      );

      final text = await FileTextExtractionService.extractTextFromFile(
        file.path,
      );
      final images = await FileTextExtractionService.extractImagesFromFile(
        file.path,
        fileNameHint: 'with_images.docx',
        sourceFileName: 'with_images.docx',
      );

      expect(text, contains('Word text for quiz generation'));
      expect(images, hasLength(1));
      expect(images.first.sourceFileName, 'with_images.docx');
      expect(images.first.mimeType, 'image/png');
      expect(File(images.first.path).existsSync(), isTrue);
    },
  );

  test(
    'extracts embedded images from pptx while preserving text extraction',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_extract_pptx_images',
      );
      final file = File('${tempDir.path}/slides_with_images.pptx');
      await file.writeAsBytes(
        _zipWithEntries({
          'ppt/slides/slide1.xml':
              '<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree><a:t xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">Slide text for quiz generation</a:t></p:spTree></p:cSld></p:sld>',
          'ppt/media/image1.png': _tinyPngBytes,
        }),
      );

      final text = await FileTextExtractionService.extractTextFromFile(
        file.path,
      );
      final images = await FileTextExtractionService.extractImagesFromFile(
        file.path,
        fileNameHint: 'slides_with_images.pptx',
        sourceFileName: 'slides_with_images.pptx',
      );

      expect(text, contains('Slide text for quiz generation'));
      expect(images, hasLength(1));
      expect(images.first.sourceFileName, 'slides_with_images.pptx');
      expect(images.first.mimeType, 'image/png');
      expect(File(images.first.path).existsSync(), isTrue);
    },
  );

  test(
    'uses native image extraction for pdf doc and ppt and keeps source mapping accurate',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'lockin_extract_native_images',
      );

      final nativeImagePaths = <String>[];
      for (var index = 0; index < 40; index += 1) {
        final imageFile = File('${tempDir.path}/native_$index.png');
        await imageFile.writeAsBytes(_tinyPngBytes, flush: true);
        nativeImagePaths.add(imageFile.path);
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            final path = (args['path'] as String).toLowerCase();
            if (call.method == 'extractTextFromFile') {
              if (path.endsWith('.pdf') ||
                  path.endsWith('.doc') ||
                  path.endsWith('.ppt')) {
                return 'Native text available';
              }
              throw PlatformException(code: 'UNAVAILABLE');
            }

            if (call.method == 'extractImagesFromFile') {
              if (path.endsWith('.pdf') ||
                  path.endsWith('.doc') ||
                  path.endsWith('.ppt')) {
                return nativeImagePaths
                    .map(
                      (value) => <String, Object?>{
                        'path': value,
                        'source_file_name': 'wrong_source_name',
                        'mime_type': 'image/png',
                        'width': 1,
                        'height': 1,
                      },
                    )
                    .toList(growable: false);
              }
              return const <Map<String, Object?>>[];
            }

            return null;
          });

      final pdfFile = File('${tempDir.path}/native.pdf')
        ..writeAsBytesSync(const <int>[37, 80, 68, 70], flush: true);
      final docFile = File('${tempDir.path}/native.doc')
        ..writeAsBytesSync(const <int>[0xD0, 0xCF, 0x11, 0xE0], flush: true);
      final pptFile = File('${tempDir.path}/native.ppt')
        ..writeAsBytesSync(const <int>[0xD0, 0xCF, 0x11, 0xE0], flush: true);

      final pdfText = await FileTextExtractionService.extractTextFromFile(
        pdfFile.path,
      );
      final docText = await FileTextExtractionService.extractTextFromFile(
        docFile.path,
      );
      final pptText = await FileTextExtractionService.extractTextFromFile(
        pptFile.path,
      );

      expect(pdfText, equals('Native text available'));
      expect(docText, equals('Native text available'));
      expect(pptText, equals('Native text available'));

      final pdfImages = await FileTextExtractionService.extractImagesFromFile(
        pdfFile.path,
        sourceFileName: 'native.pdf',
      );
      final docImages = await FileTextExtractionService.extractImagesFromFile(
        docFile.path,
        sourceFileName: 'native.doc',
      );
      final pptImages = await FileTextExtractionService.extractImagesFromFile(
        pptFile.path,
        sourceFileName: 'native.ppt',
      );

      expect(pdfImages.length, 32);
      expect(docImages.length, 32);
      expect(pptImages.length, 32);
      expect(
        pdfImages.every((image) => image.sourceFileName == 'native.pdf'),
        isTrue,
      );
      expect(
        docImages.every((image) => image.sourceFileName == 'native.doc'),
        isTrue,
      );
      expect(
        pptImages.every((image) => image.sourceFileName == 'native.ppt'),
        isTrue,
      );
    },
  );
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

List<int> _zipWithEntries(Map<String, Object> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    final content = entry.value;
    if (content is String) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
      continue;
    }
    if (content is List<int>) {
      final bytes = Uint8List.fromList(content);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
  }
  return ZipEncoder().encode(archive)!;
}

const List<int> _tinyPngBytes = <int>[
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  1,
  8,
  6,
  0,
  0,
  0,
  31,
  21,
  196,
  137,
  0,
  0,
  0,
  12,
  73,
  68,
  65,
  84,
  120,
  156,
  99,
  248,
  15,
  4,
  0,
  9,
  251,
  3,
  253,
  160,
  67,
  187,
  154,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130,
];
