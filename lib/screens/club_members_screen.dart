import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';
import 'package:letsspeak_trainer/Api/stream_names.dart'; // 🧩 A → Stream E1

// =====================================================================
// 🗣 CLUB MEMBERS — the club trainer's second tab (instead of Inbox)
//
//   Members  → every student who has access to MY club: their class stage,
//              online (section) / offline, who gave access, when, why.
//              "NEW" = added since I last looked.
//              Student performing well → "Remove" (asks why). The manager /
//              admin sees the reason in Speaking Clubs → History.
//   History  → who was added / moved / removed, by whom and why.
//
//   GET    /api/clubs/access     (server returns only my club)
//   GET    /api/clubs/history
//   DELETE /api/clubs/access/:userId?language=&reason=
// =====================================================================

/// 🔴 new members since the trainer last opened the Members tab (for the nav badge)
class ClubMembersBadge {
  static final ValueNotifier<int> newCount = ValueNotifier<int>(0);
}

class ClubMembersScreen extends StatefulWidget {
  final Map<String, dynamic> teacherData;
  const ClubMembersScreen({super.key, required this.teacherData});

  @override
  State<ClubMembersScreen> createState() => ClubMembersScreenState();
}

class ClubMembersScreenState extends State<ClubMembersScreen> {
  static const Color navy = Color(0xFF155A88);
  static const Color deepNavy = Color(0xFF0E466D);
  static const Color teal = Color(0xFF28C2C2);
  static const Color green = Color(0xFF12B76A);
  static const Color red = Color(0xFFE45757);
  static const Color amber = Color(0xFFD97706);
  static const Color background = Color(0xFFE8F2F8);
  static const Color muted = Color(0xFF678196);
  static const String _seenKey = 'club_members_seen_at';

  bool _members = true;
  bool _loading = true;
  String _error = '';
  String _query = '';
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _history = [];
  DateTime? _seenAt; // last time I looked at the list
  Timer? _poll;

  String get _language =>
      (widget.teacherData['language'] ?? 'English').toString().toLowerCase() == 'hindi' ? 'Hindi' : 'English';
  String get _stageNo =>
      (widget.teacherData['teacherStage'] ?? widget.teacherData['stage'] ?? 'stage1')
          .toString()
          .replaceAll(RegExp(r'[^0-9]'), '');

  @override
  void initState() {
    super.initState();
    try {
      final v = GetStorage().read(_seenKey);
      _seenAt = v == null ? null : DateTime.tryParse(v.toString());
    } catch (_) {}
    load();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => load(silent: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// called by the navigation when this tab is opened → "NEW" goes away later
  void markSeen() {
    final now = DateTime.now();
    try {
      GetStorage().write(_seenKey, now.toIso8601String());
    } catch (_) {}
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _seenAt = now);
      ClubMembersBadge.newCount.value = 0;
    });
  }

  bool _isNew(Map<String, dynamic> r) {
    final at = DateTime.tryParse('${r['grantedAt'] ?? ''}');
    if (at == null) return false;
    return _seenAt == null ? DateTime.now().difference(at).inHours < 48 : at.isAfter(_seenAt!);
  }

  Future<void> load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final results = await Future.wait([
        http
            .get(Uri.parse('${ApiEndpoints.baseUrl}/clubs/access?language=$_language'), headers: ApiHeaders.auth())
            .timeout(const Duration(seconds: 15)),
        http
            .get(Uri.parse('${ApiEndpoints.baseUrl}/clubs/history?limit=150'), headers: ApiHeaders.auth())
            .timeout(const Duration(seconds: 15)),
      ]);
      if (!mounted) return;
      final a = results[0];
      final h = results[1];
      if (a.statusCode != 200) throw 'Error ${a.statusCode}';
      final rows = ((jsonDecode(a.body)['rows'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final hist = h.statusCode == 200
          ? ((jsonDecode(h.body)['rows'] as List?) ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      setState(() {
        _rows = rows;
        _history = hist;
        _error = '';
        _loading = false;
      });
      ClubMembersBadge.newCount.value = rows.where(_isNew).length;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_rows.isEmpty) _error = 'Could not load club members. Check your internet.';
      });
    }
  }

  // ---------------------------------------------------------------
  // remove access (asks why)
  // ---------------------------------------------------------------
  Future<void> _remove(Map<String, dynamic> r) async {
    final ctrl = TextEditingController();
    final reasons = [
      'Speaking is good now',
      'Performing well in class',
      'Not attending the club',
      'Moved to another club',
    ];
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text('Remove ${r['name'] ?? 'student'}?',
              style: GoogleFonts.poppins(fontWeight: FontWeight.w800, fontSize: 16, color: deepNavy)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'They will not see the club any more. Why are you removing them? The manager will see this.',
                  style: GoogleFonts.poppins(fontSize: 11.5, color: muted, height: 1.4),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: reasons
                      .map((t) => ActionChip(
                            label: Text(t, style: GoogleFonts.poppins(fontSize: 10.5, fontWeight: FontWeight.w600)),
                            backgroundColor: ctrl.text == t ? teal.withOpacity(.18) : const Color(0xFFF2F7FA),
                            side: BorderSide(color: ctrl.text == t ? teal : const Color(0xFFD7E7F0)),
                            onPressed: () => setD(() => ctrl.text = t),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  maxLength: 300,
                  maxLines: 3,
                  minLines: 2,
                  onChanged: (_) => setD(() {}),
                  style: GoogleFonts.poppins(fontSize: 12),
                  decoration: InputDecoration(
                    hintText: 'Reason (required)',
                    hintStyle: GoogleFonts.poppins(fontSize: 11.5, color: muted),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: ctrl.text.trim().length < 3 ? null : () => Navigator.pop(ctx, ctrl.text.trim()),
              style: ElevatedButton.styleFrom(
                backgroundColor: red,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Remove'),
            ),
          ],
        ),
      ),
    );
    if (reason == null || reason.isEmpty || !mounted) return;
    try {
      final res = await http
          .delete(
            Uri.parse('${ApiEndpoints.baseUrl}/clubs/access/${r['userId']}'
                '?language=${Uri.encodeQueryComponent('${r['language'] ?? _language}')}'
                '&reason=${Uri.encodeQueryComponent(reason)}'),
            headers: ApiHeaders.auth(),
          )
          .timeout(const Duration(seconds: 15));
      final d = jsonDecode(res.body);
      if (!mounted) return;
      if (res.statusCode != 200) throw (d is Map ? d['message'] : null) ?? 'Error ${res.statusCode}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${d['message'] ?? 'Removed'}')));
      load(silent: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(backgroundColor: red, content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  // ---------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------
  String _stage(dynamic v) {
    final n = '${v ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '');
    return n.isEmpty ? '-' : 'Stage $n';
  }

  String _where(Map<String, dynamic> r) {
    if ('${r['mode']}' == 'offline') return 'Offline';
    final sec = '${r['section'] ?? ''}';
    return sec.isEmpty ? 'Online' : 'Online • ${StreamNames.of(sec)}';
  }

  String _date(dynamic v) {
    final d = DateTime.tryParse('${v ?? ''}');
    return d == null ? '' : DateFormat('d MMM, h:mm a').format(d.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final rows = q.isEmpty ? _rows : _rows.where((r) => '${r['name']}'.toLowerCase().contains(q)).toList();
    final newOnes = _rows.where(_isNew).length;

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.white,
        automaticallyImplyLeading: false,
        titleSpacing: 18,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Club members',
                style: GoogleFonts.poppins(color: deepNavy, fontSize: 18, fontWeight: FontWeight.w800)),
            Text('$_language Club • Stage $_stageNo',
                style: GoogleFonts.poppins(color: muted, fontSize: 11, fontWeight: FontWeight.w500)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : () => load(),
            icon: const Icon(Icons.refresh_rounded, color: navy),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: RefreshIndicator(
        color: navy,
        onRefresh: () => load(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _summary(newOnes),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _tab('Members • ${_rows.length}', _members, () => setState(() => _members = true)),
                        const SizedBox(width: 8),
                        _tab('History • ${_history.length}', !_members, () => setState(() => _members = false)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_members && _rows.length > 6) ...[
                      TextField(
                        onChanged: (v) => setState(() => _query = v),
                        style: GoogleFonts.poppins(fontSize: 12.5),
                        decoration: InputDecoration(
                          hintText: 'Search a student',
                          hintStyle: GoogleFonts.poppins(fontSize: 12, color: muted),
                          prefixIcon: const Icon(Icons.search_rounded, color: muted),
                          filled: true,
                          fillColor: Colors.white,
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_loading && _rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 60),
                        child: Center(child: CircularProgressIndicator(color: navy)),
                      )
                    else if (_error.isNotEmpty)
                      _empty(Icons.wifi_off_rounded, _error)
                    else if (_members) ...[
                      if (rows.isEmpty)
                        _empty(
                          Icons.group_add_outlined,
                          _rows.isEmpty
                              ? 'No students in your club yet.\nClass trainers or the manager give club access to students who need more speaking practice.'
                              : 'No student with that name.',
                        )
                      else
                        ...rows.map(_memberCard),
                    ] else ...[
                      if (_history.isEmpty)
                        _empty(Icons.history_rounded, 'Nothing has changed in your club yet.')
                      else
                        ..._history.map(_historyCard),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summary(int newOnes) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [deepNavy, navy], begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: Colors.white.withOpacity(.15), borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.how_to_reg_rounded, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${_rows.length} student${_rows.length == 1 ? '' : 's'} have access',
                    style: GoogleFonts.poppins(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                Text(
                  newOnes > 0
                      ? '$newOnes new since you last looked'
                      : 'When a student speaks well, remove them from the club.',
                  style: GoogleFonts.poppins(color: Colors.white.withOpacity(.8), fontSize: 10.5),
                ),
              ],
            ),
          ),
          if (newOnes > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: const Color(0xFFF7DF55), borderRadius: BorderRadius.circular(20)),
              child: Text('$newOnes NEW',
                  style: GoogleFonts.poppins(color: deepNavy, fontSize: 10, fontWeight: FontWeight.w800)),
            ),
        ],
      ),
    );
  }

  Widget _tab(String label, bool sel, VoidCallback onTap) => Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 11),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: sel ? navy : Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(label,
                style: GoogleFonts.poppins(
                    color: sel ? Colors.white : deepNavy, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ),
      );

  Widget _memberCard(Map<String, dynamic> r) {
    final name = '${r['name'] ?? 'Student'}';
    final by = '${r['grantedBy'] ?? ''}';
    final note = '${r['note'] ?? ''}';
    final isNew = _isNew(r);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isNew ? const Color(0xFFF1C93B) : navy.withOpacity(.08), width: isNew ? 1.4 : 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 21,
            backgroundColor: teal.withOpacity(.14),
            child: Text(name.trim().isEmpty ? 'S' : name.trim()[0].toUpperCase(),
                style: GoogleFonts.poppins(color: deepNavy, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(color: deepNavy, fontSize: 13, fontWeight: FontWeight.w700)),
                    ),
                    if (isNew) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: const Color(0xFFF7DF55), borderRadius: BorderRadius.circular(8)),
                        child: Text('NEW',
                            style: GoogleFonts.poppins(color: deepNavy, fontSize: 8.5, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  children: [
                    _chip(Icons.layers_rounded, 'Class ${_stage(r['classStage'])}', navy),
                    _chip(
                      '${r['mode']}' == 'offline' ? Icons.location_on_rounded : Icons.wifi_rounded,
                      _where(r),
                      '${r['mode']}' == 'offline' ? amber : teal,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Added${by.isNotEmpty ? ' by $by' : ''} • ${_date(r['grantedAt'])}',
                  style: GoogleFonts.poppins(color: muted, fontSize: 10),
                ),
                if (note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('"$note"',
                        style: GoogleFonts.poppins(
                            color: deepNavy, fontSize: 10.5, fontStyle: FontStyle.italic, height: 1.35)),
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _remove(r),
            style: TextButton.styleFrom(foregroundColor: red, padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: Text('Remove', style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _chip(IconData icon, String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: c.withOpacity(.09), borderRadius: BorderRadius.circular(9)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: c),
            const SizedBox(width: 4),
            Text(text, style: GoogleFonts.poppins(color: deepNavy, fontSize: 9.5, fontWeight: FontWeight.w600)),
          ],
        ),
      );

  Widget _historyCard(Map<String, dynamic> h) {
    final action = '${h['action']}';
    final color = action == 'removed' ? red : (action == 'moved' ? amber : green);
    final icon = action == 'removed'
        ? Icons.person_remove_rounded
        : (action == 'moved' ? Icons.swap_horiz_rounded : Icons.person_add_alt_1_rounded);
    final what = action == 'removed'
        ? 'Removed from the club'
        : action == 'moved'
            ? 'Moved from Club ${_stage(h['fromStage'])} to Club ${_stage(h['stage'])}'
            : 'Added to the club';
    final reason = '${h['reason'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: color.withOpacity(.1), borderRadius: BorderRadius.circular(11)),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${h['name'] ?? 'Student'}',
                    style: GoogleFonts.poppins(color: deepNavy, fontSize: 12.5, fontWeight: FontWeight.w700)),
                Text(what, style: GoogleFonts.poppins(color: color, fontSize: 10.5, fontWeight: FontWeight.w600)),
                if (reason.isNotEmpty)
                  Text('Why: $reason',
                      style: GoogleFonts.poppins(color: deepNavy, fontSize: 10.5, height: 1.35)),
                Text(
                  '${h['by'] ?? ''}${'${h['byRole'] ?? ''}'.isNotEmpty ? ' (${h['byRole']})' : ''} • ${_date(h['at'])}',
                  style: GoogleFonts.poppins(color: muted, fontSize: 9.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(top: 50),
        child: Column(
          children: [
            Icon(icon, size: 44, color: navy.withOpacity(.45)),
            const SizedBox(height: 10),
            Text(text,
                textAlign: TextAlign.center,
                style: GoogleFonts.poppins(color: deepNavy, fontSize: 12.5, height: 1.5)),
          ],
        ),
      );
}
