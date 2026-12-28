// =========================================================================
// 📥 TRAINER MATERIAL CACHE — same as the student app:
//   every PDF the admin uploaded for the trainer's stage is downloaded ONCE in
//   the background and kept on the phone → opens instantly in class, even
//   with weak internet. A new version (admin re-uploads Day 25) downloads again.
//   Files: <app support>/materials/m_<id>_v<version>.pdf
// =========================================================================
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class MaterialCache {
  /// id → "saved" | "saving" | "error" (rebuilds the list live)
  static final RxMap<String, String> state = <String, String>{}.obs;
  static final Map<String, Future<File?>> _inflight = {};
  static Directory? _dir;

  static Future<Directory> _folder() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    _dir = Directory('${base.path}/materials');
    await _dir!.create(recursive: true);
    return _dir!;
  }

  static String _name(String id, int version) => 'm_${id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '')}_v$version.pdf';

  /// the saved file (or null)
  static Future<File?> saved(String id, int version) async {
    if (kIsWeb) return null;
    final f = File('${(await _folder()).path}/${_name(id, version)}');
    return (await f.exists()) && (await f.length()) > 100 ? f : null;
  }

  /// saved copy, else download now (one download per lesson at a time)
  static Future<File?> ensure(String id, int version, String url) {
    if (kIsWeb) return Future.value(null);
    final key = '${id}_$version';
    return _inflight[key] ??= _get(id, version, url).whenComplete(() => _inflight.remove(key));
  }

  static Future<File?> _get(String id, int version, String url) async {
    final have = await saved(id, version);
    if (have != null) {
      state[id] = 'saved';
      return have;
    }
    state[id] = 'saving';
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 90));
      if (res.statusCode != 200 || res.bodyBytes.length < 100) throw 'status ${res.statusCode}';
      final dir = await _folder();
      final tmp = File('${dir.path}/${_name(id, version)}.part');
      await tmp.writeAsBytes(res.bodyBytes, flush: true);
      final file = await tmp.rename('${dir.path}/${_name(id, version)}');
      // old versions of this lesson → delete (keeps the phone clean)
      for (final f in dir.listSync().whereType<File>()) {
        final n = f.uri.pathSegments.last;
        if (n.startsWith('m_${id}_v') && n != _name(id, version)) {
          try {
            f.deleteSync();
          } catch (_) {}
        }
      }
      state[id] = 'saved';
      return file;
    } catch (e) {
      debugPrint('Material download error: $e');
      state[id] = 'error';
      return null;
    }
  }

  /// download every lesson of the list in the background, one after another
  static bool _running = false;
  static Future<void> prefetch(List<({String id, int version, String url})> lessons) async {
    if (kIsWeb || _running) return;
    _running = true;
    try {
      for (final l in lessons) {
        if (await saved(l.id, l.version) != null) {
          state[l.id] = 'saved';
          continue;
        }
        await ensure(l.id, l.version, l.url);
      }
    } finally {
      _running = false;
    }
  }
}
