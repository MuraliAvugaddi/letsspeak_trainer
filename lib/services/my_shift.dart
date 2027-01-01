import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';

/// 🔁 TRAINER WITH TWO SHIFTS (same stage)
///
/// The manager can give a trainer two shifts, e.g. Raju = Stage 5:
///   🌅 before 12:00 noon → ONLINE stream E3 (join the class by 5:25 AM)
///   🌇 after 12:00 noon  → OFFLINE (GPS check-in by 3:20 PM)
/// The SERVER changes the trainer's mode by itself. This class keeps the app's
/// `teacherData` (the one map every screen reads) up to date:
///   • when the app opens / comes back
///   • when the server sends "shift_changed"
///   • when the clock passes 12:00 noon or midnight
/// Screens listen to [version] and reload their students.
class MyShift {
  MyShift._();

  static Map<String, dynamic>? _data;
  static Timer? _timer;
  static String _lastShift = '';
  static AppLifecycleListener? _life;
  static bool _busy = false;

  /// +1 every time my mode / section / two-shift setting changes
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static Map<String, dynamic> get _two {
    final t = _data?['twoShift'];
    return t is Map ? Map<String, dynamic>.from(t) : const {};
  }

  /// two shifts switched on for me?
  static bool get on => _two['on'] == true;

  /// "morning" (before 12:00 noon) or "afternoon"
  static String get shiftNow => DateTime.now().hour < 12 ? 'morning' : 'afternoon';

  static String get morningMode => _two['morning'] == 'offline' ? 'offline' : 'online';
  static String get afternoonMode => morningMode == 'online' ? 'offline' : 'online';

  /// online stream letter for the online shift ("C" = E3)
  static String get section => '${_two['section'] ?? ''}';

  static void attach(Map<String, dynamic> teacherData) {
    _data = teacherData;
    _lastShift = shiftNow;
    _timer?.cancel();
    // ⏰ passed 12:00 noon / midnight → ask the server (it switches at the same minute)
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      final s = shiftNow;
      if (s == _lastShift) return;
      _lastShift = s;
      if (on) Future.delayed(const Duration(seconds: 20), sync);
    });
    _life ??= AppLifecycleListener(onResume: sync);
    sync();
  }

  /// read my account again and update teacherData in place (every screen shares it)
  static Future<void> sync() async {
    final d = _data;
    if (d == null || _busy) return;
    _busy = true;
    try {
      final r = await http
          .get(Uri.parse('${ApiEndpoints.baseUrl}/profile'), headers: ApiHeaders.json())
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return;
      final me = jsonDecode(r.body);
      if (me is! Map) return;
      final mode = '${me['mode'] ?? d['mode'] ?? 'online'}'.toLowerCase();
      final section = '${me['teacherSection'] ?? d['teacherSection'] ?? d['section'] ?? 'None'}';
      final stage = '${me['teacherStage'] ?? d['teacherStage'] ?? d['stage'] ?? 'stage1'}';
      final two = me['twoShift'] is Map && me['twoShift']['on'] == true
          ? Map<String, dynamic>.from(me['twoShift'])
          : <String, dynamic>{'on': false};
      final changed = mode != '${d['mode']}'.toLowerCase() ||
          section != '${d['teacherSection'] ?? d['section']}' ||
          stage != '${d['teacherStage'] ?? d['stage']}' ||
          jsonEncode(two) != jsonEncode(d['twoShift'] ?? {'on': false});
      if (!changed) return;
      d['mode'] = mode;
      d['section'] = section;
      d['teacherSection'] = section;
      d['stage'] = stage;
      d['teacherStage'] = stage;
      d['twoShift'] = two;
      await GetStorage().write('teacher_profile', d);
      version.value++;
      debugPrint('🔁 My class is now $stage • $mode • $section');
    } catch (e) {
      debugPrint('MyShift sync: $e');
    } finally {
      _busy = false;
    }
  }
}
