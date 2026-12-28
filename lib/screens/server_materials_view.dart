import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';
import 'package:letsspeak_trainer/screens/PdfViewerScreen.dart';
import 'package:letsspeak_trainer/services/trainer_alerts.dart';
import 'package:letsspeak_trainer/services/material_cache.dart'; // 📥 saved on the phone

/// One lesson PDF uploaded by the admin.
class _Lesson {
  final String id;
  final int month;
  final int day;
  final String title;
  final String subtitle;
  final String url;
  final int version;
  final DateTime? updatedAt;

  /// uploaded / changed in the last 3 days → "NEW" on the card
  bool get isNew => updatedAt != null && DateTime.now().difference(updatedAt!).inDays < 3;

  const _Lesson({
    required this.id,
    required this.month,
    required this.day,
    required this.title,
    required this.subtitle,
    required this.url,
    required this.version,
    this.updatedAt,
  });

  factory _Lesson.fromJson(Map j) => _Lesson(
        id: '${j['id'] ?? j['_id'] ?? ''}',
        month: int.tryParse('${j['month'] ?? 0}') ?? 0,
        day: int.tryParse('${j['day'] ?? 0}') ?? 0,
        title: '${j['title'] ?? ''}'.trim(),
        subtitle: '${j['subtitle'] ?? ''}'.trim(),
        url: '${j['url'] ?? ''}',
        version: int.tryParse('${j['version'] ?? 1}') ?? 1,
        updatedAt: DateTime.tryParse('${j['updatedAt'] ?? ''}')?.toLocal(),
      );
}

/// 📚 Materials the admin uploaded (server), shown the same way students see
/// them: English Stage 5 / 6 / 7 → pick Month 1, 2, 3 → list of days.
class ServerMaterialsView extends StatefulWidget {
  final String language; // "English" | "Hindi"
  final int stageNumber; // 1..7

  const ServerMaterialsView({
    super.key,
    required this.language,
    required this.stageNumber,
  });

  @override
  State<ServerMaterialsView> createState() => _ServerMaterialsViewState();
}

class _ServerMaterialsViewState extends State<ServerMaterialsView> {
  static const Color navy = Color(0xFF155A88);
  static const Color deepNavy = Color(0xFF0E466D);
  static const Color blue = Color(0xFF2C6F9F);
  static const Color teal = Color(0xFF28C2C2);
  static const Color yellow = Color(0xFFF7DF55);
  static const Color background = Color(0xFFE8F2F8);
  static const Color backgroundDark = Color(0xFFD9EAF3);

  // Same as the server (materialController MONTHS) — used until it answers.
  static const Map<String, Map<String, int>> _defaultMonths = {
    'English': {'stage5': 3, 'stage6': 3, 'stage7': 2},
  };

  List<_Lesson> _lessons = [];
  int _months = 0; // 0 = this stage is not month-wise
  int _month = 1;
  bool _loading = true;
  String _error = '';

  String get _stageKey => 'stage${widget.stageNumber}';

  @override
  void initState() {
    super.initState();
    _months = _defaultMonths[widget.language]?[_stageKey] ?? 0;
    _load();
    TrainerAlerts.materialsTick.addListener(_onUploaded); // 📚 admin uploaded → reload by itself
  }

  @override
  void dispose() {
    TrainerAlerts.materialsTick.removeListener(_onUploaded);
    super.dispose();
  }

  // the admin uploaded / changed a lesson → quiet reload (the list stays on screen)
  void _onUploaded() {
    if (mounted) _load(quiet: true);
  }

  Future<void> _load({bool quiet = false}) async {
    if (!mounted) return;
    final before = _lessons.length;
    setState(() {
      if (!quiet) _loading = true;
      _error = '';
    });
    try {
      final uri = Uri.parse(
        '${ApiEndpoints.baseUrl}/materials'
        '?language=${Uri.encodeQueryComponent(widget.language)}'
        '&stage=$_stageKey&_t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final res = await http.get(uri, headers: ApiHeaders.auth()).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) throw 'status ${res.statusCode}';
      final data = jsonDecode(res.body);

      // months from the server (wins over the defaults)
      final m = data is Map ? data['months'] : null;
      if (m is Map && m[widget.language] is Map) {
        final n = int.tryParse('${(m[widget.language] as Map)[_stageKey] ?? 0}') ?? 0;
        _months = n;
      }

      final list = (data is Map && data['materials'] is List ? data['materials'] as List : const [])
          .whereType<Map>()
          .map(_Lesson.fromJson)
          .where((l) => l.id.isNotEmpty && l.url.startsWith('http') && l.day > 0)
          .toList()
        ..sort((a, b) => a.month != b.month ? a.month.compareTo(b.month) : a.day.compareTo(b.day));

      if (!mounted) return;
      if (quiet && list.length > before) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text('📚 New lesson added for ${_stageTitle()}'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ));
      }
      setState(() {
        _lessons = list;
        _loading = false;
        WidgetsBinding.instance.addPostFrameCallback((_) => _prefetch());
        if (_months > 0) {
          // open the newest month that already has lessons
          int newest = 1;
          for (final l in list) {
            if (l.month > newest && l.month <= _months) newest = l.month;
          }
          if (_month < 1 || _month > _months || !list.any((l) => l.month == _month)) _month = newest;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // a quiet reload failed → keep showing the list we have
        if (!quiet || _lessons.isEmpty) _error = 'Could not load materials. Check your internet and try again.';
      });
    }
  }

  List<_Lesson> get _visible => _months > 0
      ? _lessons.where((l) => l.month == _month).toList()
      : _lessons.where((l) => l.month == 0).toList();

  String _stageTitle() => 'Stage ${widget.stageNumber} (${widget.language})';

  void _open(_Lesson l) {
    final label = _months > 0 ? 'Month ${l.month} • Day ${l.day}' : 'Day ${l.day}';
    final name = l.title.isEmpty ? label : '$label – ${l.title}';
    Get.to(() => PdfViewerScreen(
          fileName: name,
          stageFolder: _stageKey,
          url: l.url,
          version: l.version,
          lessonId: l.id,
        ));
  }

  /// 📥 save every lesson of this stage on the phone (background, one by one)
  void _prefetch() {
    MaterialCache.prefetch([for (final l in _lessons) (id: l.id, version: l.version, url: l.url)]);
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: navy,
        automaticallyImplyLeading: false,
        title: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: teal, borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.menu_book_rounded, color: Colors.white, size: 23),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Learning Materials',
                      style: GoogleFonts.poppins(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                  Text(
                    '${_stageTitle()} • ${_lessons.length} lessons',
                    style: GoogleFonts.poppins(
                        color: Colors.white.withValues(alpha: 0.68), fontSize: 10.5, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loading ? null : () => _load(),
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
            ),
          ],
        ),
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [background, backgroundDark],
          ),
        ),
        child: RefreshIndicator(
          color: navy,
          onRefresh: () => _load(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 30),
            children: [
              _header(),
              if (_months > 0) ...[
                const SizedBox(height: 16),
                _monthTabs(),
              ],
              const SizedBox(height: 16),
              if (_loading && _lessons.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 60),
                  child: Center(child: CircularProgressIndicator(color: navy)),
                )
              else if (_error.isNotEmpty && _lessons.isEmpty)
                _empty(Icons.wifi_off_rounded, _error, retry: true)
              else if (visible.isEmpty)
                _empty(
                  Icons.hourglass_empty_rounded,
                  _months > 0
                      ? 'Month $_month lessons are not uploaded yet.'
                      : 'No lessons uploaded yet for ${_stageTitle()}.',
                )
              else
                ...visible.map((l) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _card(l),
                    )),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [navy, blue], begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your teaching library',
              style: GoogleFonts.poppins(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          Text(
            _months > 0
                ? 'This stage runs for $_months months. Choose a month, then open the day you are teaching.'
                : 'Open a lesson to view the PDF and start teaching.',
            style: GoogleFonts.poppins(color: Colors.white.withValues(alpha: 0.75), fontSize: 11, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _monthTabs() {
    return Row(
      children: List.generate(_months, (i) {
        final m = i + 1;
        final selected = m == _month;
        final count = _lessons.where((l) => l.month == m).length;
        return Expanded(
          child: Padding(
            padding: EdgeInsets.only(right: m == _months ? 0 : 10),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() => _month = m),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: selected ? navy : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: selected ? navy : navy.withValues(alpha: 0.12)),
                    boxShadow: [
                      if (selected)
                        BoxShadow(color: navy.withValues(alpha: 0.22), blurRadius: 12, offset: const Offset(0, 5)),
                    ],
                  ),
                  child: Column(
                    children: [
                      Text('Month $m',
                          style: GoogleFonts.poppins(
                            color: selected ? Colors.white : deepNavy,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          )),
                      Text(count == 0 ? 'Coming soon' : '$count days',
                          style: GoogleFonts.poppins(
                            color: selected ? Colors.white.withValues(alpha: 0.75) : deepNavy.withValues(alpha: 0.55),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w500,
                          )),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _card(_Lesson l) {
    final title = l.title.isEmpty ? 'Day ${l.day} lesson' : l.title;
    final isPractice = title.toLowerCase().contains('practice') || title.contains('🔴');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(19),
        onTap: () => _open(l),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: isPractice ? yellow.withValues(alpha: 0.45) : navy.withValues(alpha: 0.08)),
            boxShadow: [BoxShadow(color: navy.withValues(alpha: 0.07), blurRadius: 16, offset: const Offset(0, 7))],
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isPractice ? [yellow, const Color(0xFFF1C93B)] : [navy, blue],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('DAY',
                          style: GoogleFonts.poppins(
                              color: isPractice ? deepNavy : Colors.white.withValues(alpha: 0.68),
                              fontSize: 7,
                              fontWeight: FontWeight.w700)),
                      Text('${l.day}',
                          style: GoogleFonts.poppins(
                              color: isPractice ? deepNavy : Colors.white,
                              fontSize: 16,
                              height: 1.1,
                              fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (l.isNew)
                        Container(
                          margin: const EdgeInsets.only(bottom: 3),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: const Color(0xFF16A66A), borderRadius: BorderRadius.circular(6)),
                          child: Text('NEW', style: GoogleFonts.poppins(color: Colors.white, fontSize: 8.5, fontWeight: FontWeight.w800)),
                        ),
                      Text(title.replaceAll('🔴', '').trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(
                              color: deepNavy, fontSize: 11.5, fontWeight: FontWeight.w600, height: 1.35)),
                      if (l.subtitle.isNotEmpty)
                        Text(l.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.poppins(color: deepNavy.withValues(alpha: 0.55), fontSize: 10)),
                      // 📥 saved on the phone? (opens without internet)
                      Obx(() {
                        final st = MaterialCache.state[l.id];
                        if (st == null) return const SizedBox.shrink();
                        final saved = st == 'saved';
                        final c = saved ? const Color(0xFF16A66A) : (st == 'error' ? const Color(0xFFE45757) : blue);
                        return Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Row(children: [
                            Icon(saved ? Icons.offline_pin_rounded : (st == 'error' ? Icons.cloud_off_rounded : Icons.downloading_rounded),
                                size: 12, color: c),
                            const SizedBox(width: 4),
                            Text(saved ? 'Saved on phone' : (st == 'error' ? 'Tap to download' : 'Saving…'),
                                style: GoogleFonts.poppins(color: c, fontSize: 9.5, fontWeight: FontWeight.w600)),
                          ]),
                        );
                      }),
                    ],
                  ),
                ),
                const Icon(Icons.picture_as_pdf_rounded, color: navy, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(IconData icon, String text, {bool retry = false}) {
    return Padding(
      padding: const EdgeInsets.only(top: 50),
      child: Column(
        children: [
          Icon(icon, color: navy.withValues(alpha: 0.45), size: 44),
          const SizedBox(height: 12),
          Text(text,
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(color: deepNavy, fontSize: 13, fontWeight: FontWeight.w500)),
          if (retry) ...[
            const SizedBox(height: 12),
            TextButton(onPressed: () => _load(), child: const Text('Try again')),
          ],
        ],
      ),
    );
  }
}
