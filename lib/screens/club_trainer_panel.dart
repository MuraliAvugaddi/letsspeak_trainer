import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';
import 'package:letsspeak_trainer/Api/stream_names.dart'; // 🧩 A → Stream E1

/// 🗣 CLUB TRAINER HOME
///
/// A club trainer (Section = "Club") runs ONE club: e.g. "English Stage 3 Club".
/// Students of every section / timing of that stage (online + offline) join.
/// • Start the club any time (the server decides if CLUB_HOURS is set)
/// • Club attendance is separate — the list below is today's club visitors
///   (no phone numbers are shown to trainers)
class ClubTrainerPanel extends StatefulWidget {
  final Map<String, dynamic> teacherData;
  final bool isLive; // this phone is in the club call right now
  final bool isStarting;
  final VoidCallback onStartOrReturn;

  const ClubTrainerPanel({
    super.key,
    required this.teacherData,
    required this.isLive,
    required this.isStarting,
    required this.onStartOrReturn,
  });

  @override
  State<ClubTrainerPanel> createState() => _ClubTrainerPanelState();
}

class _ClubTrainerPanelState extends State<ClubTrainerPanel> {
  static const Color navy = Color(0xff155A88);
  static const Color deepNavy = Color(0xff0E466D);
  static const Color teal = Color(0xff28C2C2);
  static const Color green = Color(0xff12B76A);
  static const Color muted = Color(0xff71859A);
  static const Color line = Color(0xffD4E2EC);

  Map<String, dynamic> _club = {};
  List<dynamic> _rows = [];
  int _totalMinutes = 0;
  bool _loading = true;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _load());
  }

  @override
  void didUpdateWidget(covariant ClubTrainerPanel old) {
    super.didUpdateWidget(old);
    if (old.isLive != widget.isLive) _load(); // started / ended → fresh numbers
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        http
            .get(Uri.parse('${ApiEndpoints.baseUrl}/clubs/trainer'), headers: ApiHeaders.auth())
            .timeout(const Duration(seconds: 12)),
        http
            .get(Uri.parse('${ApiEndpoints.baseUrl}/clubs/attendance'), headers: ApiHeaders.auth())
            .timeout(const Duration(seconds: 12)),
      ]);
      if (!mounted) return;
      final a = results[0], b = results[1];
      setState(() {
        if (a.statusCode == 200) {
          final d = jsonDecode(a.body);
          if (d is Map) _club = Map<String, dynamic>.from(d);
        }
        if (b.statusCode == 200) {
          final d = jsonDecode(b.body);
          if (d is Map) {
            _rows = (d['rows'] is List) ? d['rows'] as List : [];
            _totalMinutes = (d['totalMinutes'] is num) ? (d['totalMinutes'] as num).toInt() : 0;
          }
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _title {
    final t = (_club['title'] ?? '').toString();
    if (t.isNotEmpty) return t;
    final lang = (widget.teacherData['language'] ?? 'English').toString();
    final st = (widget.teacherData['teacherStage'] ?? widget.teacherData['stage'] ?? 'stage1')
        .toString()
        .replaceAll(RegExp(r'[^0-9]'), '');
    return '$lang Stage $st Club';
  }

  static String _time(dynamic iso) {
    if (iso == null) return '';
    final d = DateTime.tryParse(iso.toString())?.toLocal();
    if (d == null) return '';
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final bool serverLive = _club['live'] == true;
    final bool live = widget.isLive || serverLive;
    final bool inHours = _club['inHours'] != false; // unknown → let the server decide
    final String hours = (_club['hours'] ?? '').toString();
    final int inNow = (_club['inRoomNow'] is num) ? (_club['inRoomNow'] as num).toInt() : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _hero(live: live, inHours: inHours, hours: hours),
        const SizedBox(height: 14),
        Row(
          children: [
            _stat(Icons.groups_rounded, '${_rows.length}', 'Today • ${_totalMinutes} min', navy),
            const SizedBox(width: 10),
            _stat(Icons.podcasts_rounded, '$inNow', 'In the club now', green),
            const SizedBox(width: 10),
            _stat(Icons.how_to_reg_rounded, '${_club['members'] ?? 0}', 'Have access', teal),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Text(
                'Today in the club',
                style: GoogleFonts.poppins(color: deepNavy, fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, color: navy),
            ),
          ],
        ),
        Text(
          'Club attendance is separate from class attendance. Only students with club access can join.',
          style: GoogleFonts.poppins(color: muted, fontSize: 10.5),
        ),
        const SizedBox(height: 10),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
          )
        else if (_rows.isEmpty)
          _empty()
        else
          ..._rows.map((r) => _studentTile(r is Map ? r : const {})),
      ],
    );
  }

  Widget _hero({required bool live, required bool inHours, required String hours}) {
    final bool canStart = widget.isLive || inHours;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: live ? [const Color(0xff0E7A55), green] : [deepNavy, navy],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(color: (live ? green : navy).withOpacity(.22), blurRadius: 18, offset: const Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: Colors.white.withOpacity(.16), borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.forum_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      style: GoogleFonts.poppins(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'Club trainer • students with club access',
                      style: GoogleFonts.poppins(color: Colors.white.withOpacity(.8), fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(live ? .95 : .16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  live ? '● LIVE' : 'Closed',
                  style: GoogleFonts.poppins(
                    color: live ? const Color(0xff0E7A55) : Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            live
                ? 'Your club is open. Students with club access can join now.'
                : inHours
                ? 'Start the club any time. Students with club access join and practise speaking.'
                : 'The club can be started only in club hours${hours.isNotEmpty ? ': $hours' : ''}.',
            style: GoogleFonts.poppins(color: Colors.white.withOpacity(.9), fontSize: 11.5, height: 1.4),
          ),
          if (hours.isNotEmpty && hours.toLowerCase() != 'any time') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.schedule_rounded, color: Colors.white.withOpacity(.85), size: 14),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Club hours: $hours',
                    style: GoogleFonts.poppins(color: Colors.white.withOpacity(.85), fontSize: 10),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: widget.isStarting || !canStart ? null : widget.onStartOrReturn,
              icon: widget.isStarting
                  ? const SizedBox(
                      width: 19,
                      height: 19,
                      child: CircularProgressIndicator(strokeWidth: 2, color: navy),
                    )
                  : Icon(widget.isLive ? Icons.open_in_new_rounded : Icons.mic_rounded, size: 20),
              label: Text(
                widget.isStarting
                    ? 'Starting the club…'
                    : widget.isLive
                    ? 'Return to the club'
                    : canStart
                    ? 'Start the club'
                    : 'Opens in club hours',
                style: GoogleFonts.poppins(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: live ? const Color(0xff0E7A55) : navy,
                disabledBackgroundColor: Colors.white.withOpacity(.45),
                disabledForegroundColor: navy.withOpacity(.7),
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(IconData icon, String value, String label, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 19),
            const SizedBox(height: 6),
            Text(value, style: GoogleFonts.poppins(color: deepNavy, fontSize: 18, fontWeight: FontWeight.w800, height: 1)),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(color: muted, fontSize: 9.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _studentTile(Map r) {
    final name = (r['name'] ?? 'Student').toString();
    final mode = (r['mode'] ?? 'online').toString().toLowerCase();
    final section = (r['section'] ?? '').toString();
    final minutes = (r['minutes'] is num) ? (r['minutes'] as num).toInt() : 0;
    final bool now = r['inClubNow'] == true;
    final first = _time(r['firstJoinAt']);
    final tag = mode == 'offline' ? 'Offline' : (section.isNotEmpty && section != 'NONE' ? '${StreamNames.of(section)}' : 'Online');

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: now ? green.withOpacity(.5) : line),
      ),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              CircleAvatar(
                radius: 19,
                backgroundColor: navy.withOpacity(.10),
                child: Text(
                  name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(),
                  style: GoogleFonts.poppins(color: navy, fontWeight: FontWeight.w800),
                ),
              ),
              if (now)
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      color: green,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(color: deepNavy, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                Text(
                  '$tag${first.isNotEmpty ? ' • joined $first' : ''}${now ? ' • in the club now' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(color: now ? green : muted, fontSize: 9.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(color: teal.withOpacity(.12), borderRadius: BorderRadius.circular(10)),
            child: Text(
              '$minutes min',
              style: GoogleFonts.poppins(color: deepNavy, fontSize: 10.5, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: line),
      ),
      child: Column(
        children: [
          const Icon(Icons.forum_outlined, color: muted, size: 30),
          const SizedBox(height: 8),
          Text(
            'No students in the club yet today',
            style: GoogleFonts.poppins(color: deepNavy, fontSize: 13, fontWeight: FontWeight.w700),
          ),
          Text(
            'Students appear here when they join the club.',
            style: GoogleFonts.poppins(color: muted, fontSize: 10.5),
          ),
        ],
      ),
    );
  }
}
