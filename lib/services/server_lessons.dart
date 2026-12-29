// =========================================================================
// 📚 SERVER LESSONS for stages that ALSO have built-in PDFs (English 1–4,
// Hindi 1–6). Same rule as the student app:
//   • admin uploads Day 5 again  → the trainer's Day 5 card opens the NEW pdf
//     (same place in the list, "UPDATED" badge)
//   • admin uploads a day the app doesn't have → shown below as "More lessons"
// Reloads by itself when the admin uploads (TrainerAlerts.materialsTick).
// =========================================================================
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';
import 'package:letsspeak_trainer/services/material_cache.dart';
import 'package:letsspeak_trainer/services/trainer_alerts.dart';

class ServerLesson {
  final String id;
  final int day;
  final String title;
  final String url;
  final int version;
  final DateTime? updatedAt;

  const ServerLesson({
    required this.id,
    required this.day,
    required this.title,
    required this.url,
    required this.version,
    this.updatedAt,
  });

  /// changed in the last 3 days → "NEW" instead of "UPDATED"
  bool get isFresh =>
      updatedAt != null && DateTime.now().difference(updatedAt!).inDays < 3;

  static ServerLesson? fromJson(Map j) {
    final id = '${j['id'] ?? j['_id'] ?? ''}';
    final url = '${j['url'] ?? ''}';
    final day = int.tryParse('${j['day'] ?? 0}') ?? 0;
    final month = int.tryParse('${j['month'] ?? 0}') ?? 0;
    if (id.isEmpty || !url.startsWith('http') || day <= 0 || month != 0)
      return null;
    return ServerLesson(
      id: id,
      day: day,
      title: '${j['title'] ?? ''}'.trim(),
      url: url,
      version: int.tryParse('${j['version'] ?? 1}') ?? 1,
      updatedAt: DateTime.tryParse('${j['updatedAt'] ?? ''}')?.toLocal(),
    );
  }
}

/// Loads the server lessons and rebuilds [builder] with
///   byDay  → day number → newest server lesson for that day
class LiveLessons extends StatefulWidget {
  final String language; // English / Hindi
  final String stageKey; // stage3
  final Widget Function(BuildContext context, Map<int, ServerLesson> byDay)
  builder;

  const LiveLessons({
    super.key,
    required this.language,
    required this.stageKey,
    required this.builder,
  });

  @override
  State<LiveLessons> createState() => _LiveLessonsState();
}

class _LiveLessonsState extends State<LiveLessons> {
  static final Map<String, Map<int, ServerLesson>> _memory =
      {}; // shows last list instantly
  Map<int, ServerLesson> _byDay = {};

  String get _key => '${widget.language}_${widget.stageKey}';

  @override
  void initState() {
    super.initState();
    _byDay = _memory[_key] ?? {};
    _load();
    TrainerAlerts.materialsTick.addListener(
      _load,
    ); // 📚 admin uploaded → reload
  }

  @override
  void dispose() {
    TrainerAlerts.materialsTick.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final uri = Uri.parse(
        '${ApiEndpoints.baseUrl}/materials'
        '?language=${Uri.encodeQueryComponent(widget.language)}'
        '&stage=${widget.stageKey}&_t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final res = await http
          .get(uri, headers: ApiHeaders.auth())
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final data = jsonDecode(res.body);
      final list =
          (data is Map && data['materials'] is List
                  ? data['materials'] as List
                  : const [])
              .whereType<Map>()
              .map(ServerLesson.fromJson)
              .whereType<ServerLesson>()
              .toList();
      final map = <int, ServerLesson>{};
      for (final l in list) {
        final old = map[l.day];
        // two uploads for the same day → the newest one wins
        if (old == null ||
            (l.updatedAt ?? DateTime(2000)).isAfter(
              old.updatedAt ?? DateTime(2000),
            ) ||
            l.version > old.version) {
          map[l.day] = l;
        }
      }
      _memory[_key] = map;
      if (!mounted) return;
      setState(() => _byDay = map);
      // 📥 keep them on the phone (opens fast in class)
      MaterialCache.prefetch([
        for (final l in map.values) (id: l.id, version: l.version, url: l.url),
      ]);
    } catch (_) {
      // no internet → keep the built-in PDFs / last list
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _byDay);
}
