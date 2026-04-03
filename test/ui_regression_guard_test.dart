import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final projectRoot = Directory.current;
  final libDirectory = Directory('${projectRoot.path}\\lib');
  final androidMainDirectory = Directory(
    '${projectRoot.path}\\android\\app\\src\\main',
  );
  final cjkPattern = RegExp(r'[\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]');
  final iconPattern = RegExp(r'Icons\.[A-Za-z0-9_]+');
  final modernIconPattern = RegExp(r'_rounded$|_outlined$');
  final gradientPattern = RegExp(
    r'LinearGradient|RadialGradient|SweepGradient|gradient\s*:|createShader|ShaderMask',
  );
  const textFileExtensions = <String>{
    '.dart',
    '.kt',
    '.java',
    '.xml',
    '.gradle',
    '.properties',
    '.txt',
    '.md',
    '.json',
    '.yaml',
    '.yml',
  };

  bool isTextFilePath(String path) {
    final normalized = path.toLowerCase();
    return textFileExtensions.any(normalized.endsWith);
  }

  List<String>? safeReadLines(File file) {
    try {
      return file.readAsLinesSync();
    } catch (_) {
      return null;
    }
  }

  test('checked-in UI source stays English-only for app-managed text', () {
    final findings = <String>[];

    for (final entity in libDirectory.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final content = entity.readAsStringSync();
      final lines = content.split('\n');
      for (var index = 0; index < lines.length; index++) {
        if (cjkPattern.hasMatch(lines[index])) {
          findings.add('${entity.path}:${index + 1}');
        }
      }
    }

    for (final entity in androidMainDirectory.listSync(recursive: true)) {
      if (entity is! File || !isTextFilePath(entity.path)) {
        continue;
      }
      final lines = safeReadLines(entity);
      if (lines == null) {
        continue;
      }
      for (var index = 0; index < lines.length; index++) {
        if (cjkPattern.hasMatch(lines[index])) {
          findings.add('${entity.path}:${index + 1}');
        }
      }
    }

    expect(
      findings,
      isEmpty,
      reason: 'Non-English CJK UI text found in: ${findings.join(', ')}',
    );
  });

  test('checked-in UI source keeps the rounded modern icon set', () {
    final findings = <String>[];

    for (final entity in libDirectory.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final lines = entity.readAsLinesSync();
      for (var index = 0; index < lines.length; index++) {
        final matches = iconPattern.allMatches(lines[index]);
        for (final match in matches) {
          final iconName = match.group(0)!;
          if (!modernIconPattern.hasMatch(iconName)) {
            findings.add('${entity.path}:${index + 1}:$iconName');
          }
        }
      }
    }

    expect(
      findings,
      isEmpty,
      reason: 'Non-modern icon usage found in: ${findings.join(', ')}',
    );
  });

  test('checked-in UI source stays solid-color only', () {
    final findings = <String>[];

    for (final entity in libDirectory.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final lines = entity.readAsLinesSync();
      for (var index = 0; index < lines.length; index++) {
        if (gradientPattern.hasMatch(lines[index])) {
          findings.add('${entity.path}:${index + 1}');
        }
      }
    }

    for (final entity in androidMainDirectory.listSync(recursive: true)) {
      if (entity is! File || !isTextFilePath(entity.path)) {
        continue;
      }
      final lines = safeReadLines(entity);
      if (lines == null) {
        continue;
      }
      for (var index = 0; index < lines.length; index++) {
        if (gradientPattern.hasMatch(lines[index])) {
          findings.add('${entity.path}:${index + 1}');
        }
      }
    }

    expect(
      findings,
      isEmpty,
      reason: 'Gradient usage found in: ${findings.join(', ')}',
    );
  });
}
