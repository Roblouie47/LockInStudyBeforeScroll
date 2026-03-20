import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'smart_quiz_models.dart';

class SmartQuizPreviewCacheService {
  SmartQuizPreviewCacheService._();

  static const _indexKey = 'smart_quiz_preview_cache_index';
  static const _maxEntries = 6;

  static String _entryKey(String fingerprint) =>
      'smart_quiz_preview_cache_$fingerprint';

  static Future<SmartQuizPreview?> read(String fingerprint) async {
    if (fingerprint.trim().isEmpty) {
      return null;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_entryKey(fingerprint.trim()));
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map<String, dynamic>) {
        return null;
      }
      return SmartQuizPreview.fromMap(Map<String, Object?>.from(parsed));
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(SmartQuizPreview preview) async {
    if (preview.fingerprint.trim().isEmpty) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final key = _entryKey(preview.fingerprint.trim());
    await prefs.setString(key, jsonEncode(preview.toMap()));

    final index = [
      preview.fingerprint.trim(),
      ..._readIndex(prefs).where((value) => value != preview.fingerprint.trim()),
    ].take(_maxEntries).toList(growable: false);
    await prefs.setStringList(_indexKey, index);

    final validKeys = index.map(_entryKey).toSet();
    for (final fingerprint in _readIndex(prefs)) {
      final candidateKey = _entryKey(fingerprint);
      if (!validKeys.contains(candidateKey)) {
        await prefs.remove(candidateKey);
      }
    }
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final fingerprint in _readIndex(prefs)) {
      await prefs.remove(_entryKey(fingerprint));
    }
    await prefs.remove(_indexKey);
  }

  static List<String> _readIndex(SharedPreferences prefs) {
    return (prefs.getStringList(_indexKey) ?? const <String>[])
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
  }
}
