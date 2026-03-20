import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class OperationalEventService {
  OperationalEventService._();

  static const _eventCountMapKey = 'ops_event_count_map';
  static const _recentEventsKey = 'ops_recent_events';
  static const _maxRecentEvents = 200;

  static Future<void> logEvent(
    String event, {
    Map<String, Object?> fields = const <String, Object?>{},
  }) async {
    final normalizedEvent = event.trim();
    if (normalizedEvent.isEmpty) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();

    final countMap = _readCountMap(prefs.getString(_eventCountMapKey));
    countMap[normalizedEvent] = (countMap[normalizedEvent] ?? 0) + 1;
    await prefs.setString(_eventCountMapKey, jsonEncode(countMap));

    final payload = <String, Object?>{
      'event': normalizedEvent,
      'at': DateTime.now().toIso8601String(),
      ..._sanitizeFields(fields),
    };

    final recent = prefs.getStringList(_recentEventsKey) ?? <String>[];
    recent.add(jsonEncode(payload));
    final trimmed = recent.length > _maxRecentEvents
        ? recent.sublist(recent.length - _maxRecentEvents)
        : recent;
    await prefs.setStringList(_recentEventsKey, trimmed);

    if (kDebugMode) {
      debugPrint('[ops_event] ${jsonEncode(payload)}');
    }
  }

  static Future<Map<String, int>> getEventCounts() async {
    final prefs = await SharedPreferences.getInstance();
    return _readCountMap(prefs.getString(_eventCountMapKey));
  }

  static Future<List<Map<String, Object?>>> getRecentEvents() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_recentEventsKey) ?? <String>[];
    final out = <Map<String, Object?>>[];
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is Map<String, dynamic>) {
          out.add(Map<String, Object?>.from(decoded));
        }
      } catch (_) {
        continue;
      }
    }
    return out;
  }

  static Map<String, int> _readCountMap(String? raw) {
    if (raw == null || raw.isEmpty) {
      return <String, int>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return <String, int>{};
      }
      final out = <String, int>{};
      for (final entry in decoded.entries) {
        out[entry.key.toString()] = (entry.value as num?)?.toInt() ?? 0;
      }
      return out;
    } catch (_) {
      return <String, int>{};
    }
  }

  static Map<String, Object?> _sanitizeFields(Map<String, Object?> input) {
    final out = <String, Object?>{};
    for (final entry in input.entries) {
      final key = entry.key.trim();
      if (key.isEmpty) {
        continue;
      }
      final value = entry.value;
      if (value == null) {
        out[key] = null;
        continue;
      }

      if (value is num || value is bool) {
        out[key] = value;
        continue;
      }

      if (value is List) {
        out[key] = value.map((e) => e.toString()).toList(growable: false);
        continue;
      }

      if (value is String) {
        final collapsed = value.replaceAll(RegExp(r'\s+'), ' ').trim();
        out[key] = collapsed.length > 160
            ? '${collapsed.substring(0, 160)}...'
            : collapsed;
        continue;
      }

      out[key] = value.toString();
    }
    return out;
  }
}
