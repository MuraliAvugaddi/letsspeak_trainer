// =========================================================================
// 📥 TRAINER MATERIAL CACHE — same as the student app:
//   every PDF the admin uploaded for the trainer's stage is downloaded ONCE in
//   the background and kept on the phone → opens instantly in class, even
//   with weak internet. A new version (admin re-uploads Day 25) downloads again.
//   Files: <app support>/materials/m_<id>_v<version>.pdf
//
// v2 (29 Dec): "Opening your material" looked stuck —
//   • the PDF the trainer OPENS goes first: background downloads pause
//   • real progress (45% • 1.2 / 2.6 MB) instead of a fixed bar
//   • no data for 20 s → stop and show "Try again" (was: wait 90 s + 60 s more)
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

  /// id → 0.0 … 1.0 while downloading (-1 = size unknown)
  static final RxMap<String, double> progress = <String, double>{}.obs;

  /// id → "1.2 / 2.6 MB"
  static final RxMap<String, String> sizeText = <String, String>{}.obs;

  static final Map<String, Future<File?>> _inflight = {};
  static Directory? _dir;
  static int _priority = 0; // > 0 → a trainer is waiting for a PDF → background waits

  static const _stall = Duration(seconds: 20); // no bytes for 20 s → give up

  static Future<Directory> _folder() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    _dir = Directory('${base.path}/materials');
    await _dir!.create(recursive: true);
    return _dir!;
  }

  static String _name(String id, int version) =>
      'm_${id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '')}_v$version.pdf';

  static String _mb(int b) => (b / (1024 * 1024)).toStringAsFixed(1);

  /// the saved file (or null)
  static Future<File?> saved(String id, int version) async {
    if (kIsWeb) return null;
    final f = File('${(await _folder()).path}/${_name(id, version)}');
    return (await f.exists()) && (await f.length()) > 100 ? f : null;
  }

  /// saved copy, else download now (one download per lesson at a time).
  /// [priority] = the trainer opened this PDF → background downloads wait.
  static Future<File?> ensure(String id, int version, String url, {bool priority = true}) async {
    if (kIsWeb) return null;
    final have = await saved(id, version);
    if (have != null) {
      state[id] = 'saved';
      return have;
    }
    if (priority) _priority++;
    try {
      final key = '${id}_$version';
      return await (_inflight[key] ??= _get(id, version, url).whenComplete(() => _inflight.remove(key)));
    } finally {
      if (priority) _priority--;
    }
  }

  static Future<File?> _get(String id, int version, String url) async {
    final have = await saved(id, version);
    if (have != null) {
      state[id] = 'saved';
      return have;
    }
    state[id] = 'saving';
    progress[id] = 0;
    final client = http.Client();
    IOSink? sink;
    File? tmp;
    try {
      final res = await client.send(http.Request('GET', Uri.parse(url))).timeout(_stall);
      if (res.statusCode != 200) throw 'status ${res.statusCode}';
      final total = res.contentLength ?? 0;
      final dir = await _folder();
      tmp = File('${dir.path}/${_name(id, version)}.part');
      sink = tmp.openWrite();
      int got = 0;
      // each chunk must arrive within 20 s (slow is fine, frozen is not)
      await for (final chunk in res.stream.timeout(_stall)) {
        sink.add(chunk);
        got += chunk.length;
        progress[id] = total > 0 ? got / total : -1;
        sizeText[id] = total > 0 ? '${_mb(got)} / ${_mb(total)} MB' : '${_mb(got)} MB';
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (got < 100) throw 'empty file';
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
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (tmp != null && await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return null;
    } finally {
      client.close();
      progress.remove(id);
      sizeText.remove(id);
    }
  }

  /// download every lesson of the list in the background, one after another
  static bool _running = false;
  static Future<void> prefetch(List<({String id, int version, String url})> lessons) async {
    if (kIsWeb || _running) return;
    _running = true;
    try {
      for (final l in lessons) {
        // ⏸ the trainer is opening a PDF → let that one use the internet first
        while (_priority > 0) {
          await Future.delayed(const Duration(milliseconds: 500));
        }
        if (await saved(l.id, l.version) != null) {
          state[l.id] = 'saved';
          continue;
        }
        await ensure(l.id, l.version, l.url, priority: false);
      }
    } finally {
      _running = false;
    }
  }
}
