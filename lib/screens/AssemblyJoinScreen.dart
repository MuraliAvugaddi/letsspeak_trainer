import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:letsspeak_trainer/rtc/live_room.dart'; // 🎧 LiveKit audio classes (same names as before)
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';
import 'package:letsspeak_trainer/screens/Home_PortalScreen.dart' show StreamManager;

/// 🎙 Special class — everyone (all languages, stages, sections) in ONE live class.
/// Trainers join muted but may talk ANY time (Sir's "Mute everyone" only mutes students).
/// The trainer sees who is in the class, who raised a hand and who is talking.
/// Attendance is marked for the trainer's stage.
class AssemblyJoinScreen extends StatefulWidget {
  /// ⚡ live signals from the server socket (Home_PortalScreen forwards them):
  ///   'ended' → Sir ended the special class / admin removed it → close at once
  ///   'live'  → Sir went live → join now (while waiting)
  static final StreamController<String> events = StreamController<String>.broadcast();

  final Map<String, dynamic> teacherData;
  final String title;
  final String startTime;
  const AssemblyJoinScreen({
    super.key,
    required this.teacherData,
    this.title = 'Surendra Sir Special Class',
    this.startTime = '',
  });

  @override
  State<AssemblyJoinScreen> createState() => _AssemblyJoinScreenState();
}

enum _Phase { preparing, waiting, joining, live, error }

class _AssemblyJoinScreenState extends State<AssemblyJoinScreen> {
  final Random _rnd = Random();

  _Phase phase = _Phase.preparing;
  String errorText = '';
  Call? call;
  String? attendanceId;
  Timer? _retry;
  Timer? _sync;
  Timer? _tick;
  bool _leaving = false;
  bool _micBusy = false;
  StreamSubscription<String>? _events;
  StreamSubscription<ClassSignal>? _sigSub;
  final Map<String, String> _hands = {}; // ✋ userId → name (students who raised a hand)
  int _tab = 0; // 0 Students • 1 Trainers
  DateTime? _liveSince;
  DateTime _lastSpoke = DateTime.now(); // 🔇 mic left on but quiet → turned off by itself

  String get _userId => (widget.teacherData['_id'] ?? widget.teacherData['id'] ?? '').toString();
  String get _userName => (widget.teacherData['name'] ?? 'Trainer').toString();

  Map<String, String> _headers({bool json = false}) => json ? ApiHeaders.json() : ApiHeaders.auth();

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _events = AssemblyJoinScreen.events.stream.listen(_onServerEvent);
    _connect();
  }

  void _onServerEvent(String e) {
    if (!mounted || _leaving) return;
    if (e == 'ended') {
      // ⛔ Sir ended it → leave now. (Before, the trainer phone could quietly
      //    join an EMPTY new room again and stay "live" after the class ended.)
      final wasLive = phase == _Phase.live || phase == _Phase.joining;
      _leave();
      Get.snackbar(
        'Class finished',
        wasLive ? 'The special class has ended. Thank you!' : 'The special class was ended by Sir.',
        backgroundColor: const Color(0xFF0E466D),
        colorText: Colors.white,
        snackPosition: SnackPosition.TOP,
      );
    } else if (e == 'live' && phase == _Phase.waiting) {
      _retry?.cancel();
      _retry = Timer(Duration(milliseconds: 300 + _rnd.nextInt(5000)), _connect);
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    _sync?.cancel();
    _tick?.cancel();
    _events?.cancel();
    _sigSub?.cancel();
    WakelockPlus.disable();
    if (!_leaving) _leave(pop: false);
    super.dispose();
  }

  Future<void> _connect() async {
    _retry?.cancel();
    if (mounted) setState(() => phase = _Phase.preparing);
    try {
      final res = await http
          .post(
            Uri.parse("${ApiEndpoints.baseUrl}/rtc/prepare-call"),
            headers: _headers(json: true),
            body: jsonEncode({"userId": _userId, "type": "assembly"}),
          )
          .timeout(const Duration(seconds: 25));
      final data = jsonDecode(res.body);
      if (!mounted) return;

      if (res.statusCode != 200) {
        throw Exception(data['error'] ?? 'Server busy (${res.statusCode}). Trying again…');
      }
      if (data['assembly'] == false) {
        setState(() {
          phase = _Phase.error;
          errorText = 'The special class has finished.';
        });
        return;
      }
      if (data['started'] != true) {
        // not live yet → the socket wakes us up; also check every ~30 s just in case
        setState(() => phase = _Phase.waiting);
        _retry = Timer(Duration(seconds: 12 + _rnd.nextInt(6)), _connect);
        return;
      }

      setState(() => phase = _Phase.joining);
      final client = await StreamManager.clientFor(userId: _userId, userName: _userName);
      final c = client.makeCall(callType: StreamCallType.defaultType(), id: data['callId'].toString());
      final joined = await c.join(
        connectOptions: CallConnectOptions(
          camera: TrackOption.disabled(),
          microphone: TrackOption.disabled(), // always join muted
        ),
      );
      if (joined.isFailure) throw Exception('Could not connect. Please try again.');
      call = c;
      // ✋ raised hands (students send them to the whole class)
      _sigSub?.cancel();
      _sigSub = c.signals.listen((sig) {
        if (sig.type != 'hand') return;
        final up = sig.data['up'] != false;
        if (up) {
          _hands[sig.from] = sig.fromName;
        } else {
          _hands.remove(sig.from);
        }
      });
      _liveSince = DateTime.now();
      // refresh once a second (not on every audio change) → smooth with 2,500 people
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      if (mounted) setState(() => phase = _Phase.live);
      _markAttendance();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        phase = _Phase.error;
        errorText = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  // ---- Sir's mic rules (from the call's custom data) ----
  ({bool locked, Set<String> allowed}) _rules() {
    final custom = call?.state.value.custom ?? const <String, Object>{};
    final packed = custom['state'];
    if (packed is String && packed.isNotEmpty) {
      try {
        final m = jsonDecode(packed);
        if (m is Map) {
          final a = m['allowed'];
          return (
            locked: m['micLocked'] != false,
            allowed: a is List ? a.map((e) => e.toString()).toSet() : <String>{},
          );
        }
      } catch (_) {}
    }
    return (locked: true, allowed: <String>{}); // no rules yet → stay muted
  }

  /// 👨‍🏫 trainers may always talk in Sir's class (the server gives them the mic)
  bool get _canSpeak => true;

  /// students' mics locked by Sir? (shown as information)
  bool get _studentsLocked => _rules().locked;

  bool get _micOn {
    final me = call?.state.value.callParticipants.where((p) => p.isLocal).toList() ?? const [];
    return me.isNotEmpty && me.first.isAudioEnabled;
  }

  void _onTick() {
    if (!mounted) return;
    // ⚡ Sir ended the special class (or the connection is gone) → leave at once
    final st = call?.state.value;
    if (!_leaving && st != null && (st.endedAt != null || st.status.isDisconnected)) {
      final ended = st.endedAt != null;
      _leave();
      Get.snackbar(ended ? 'Class finished' : 'Disconnected',
          ended ? 'The special class has ended. Thank you!' : 'The connection to the special class was lost.',
          backgroundColor: const Color(0xFF0E466D), colorText: Colors.white, snackPosition: SnackPosition.TOP);
      return;
    }
    // 🔇 1,500 people hear every open mic. A trainer's mic left ON in a noisy room
    //    sends sound to everyone and fills the audio server → off after 40 s of quiet
    final meNow = st?.callParticipants.firstWhereOrNull((p) => p.isLocal);
    if (meNow != null && meNow.isSpeaking) _lastSpoke = DateTime.now();
    if (_micOn && !_micBusy && DateTime.now().difference(_lastSpoke).inSeconds >= 40) {
      _lastSpoke = DateTime.now();
      call?.setMicrophoneEnabled(enabled: false);
      Get.snackbar('Mic turned off', 'You were quiet for a while. Tap the mic to talk again.',
          backgroundColor: const Color(0xFF0E466D), colorText: Colors.white, snackPosition: SnackPosition.TOP);
    }
    // ✋ students who left → their hand goes down
    final here = (call?.state.value.callParticipants ?? const []).map((p) => p.userId).toSet();
    _hands.removeWhere((id, _) => !here.contains(id));
    setState(() {});
  }

  Future<void> _toggleMic() async {
    final c = call;
    if (c == null || _micBusy) return;
    setState(() => _micBusy = true);
    _lastSpoke = DateTime.now(); // fresh 40 s after turning the mic on
    try {
      await c.setMicrophoneEnabled(enabled: !_micOn);
    } catch (e) {
      Get.snackbar('Microphone', 'Could not change the microphone. Allow mic permission and try again.',
          backgroundColor: const Color(0xFFE45757), colorText: Colors.white, snackPosition: SnackPosition.TOP);
    } finally {
      if (mounted) setState(() => _micBusy = false);
    }
  }

  // ---- attendance: join once (server marks every stage), sync every minute, leave ----
  Future<void> _markAttendance() async {
    try {
      final res = await http.post(
        Uri.parse("${ApiEndpoints.baseUrl}/user/join-online-class"),
        headers: _headers(json: true),
        body: jsonEncode({"userId": _userId, "assembly": true}),
      );
      if (res.statusCode == 200) {
        attendanceId = jsonDecode(res.body)['attendanceId']?.toString();
        _sync?.cancel();
        // spread the 2,500 syncs over the minute
        Future.delayed(Duration(seconds: _rnd.nextInt(60)), () {
          if (!mounted || attendanceId == null) return;
          _sync = Timer.periodic(const Duration(seconds: 60), (_) => _post("${ApiEndpoints.baseUrl}/user/sync-online-class"));
        });
      }
    } catch (e) {
      debugPrint('Special class attendance error: $e');
    }
  }

  Future<void> _post(String url) async {
    final id = attendanceId;
    if (id == null) return;
    try {
      await http.post(Uri.parse(url), headers: _headers(json: true), body: jsonEncode({"attendanceId": id}));
    } catch (_) {}
  }

  Future<void> _leave({bool pop = true}) async {
    _leaving = true;
    _retry?.cancel();
    _sync?.cancel();
    _tick?.cancel();
    final c = call;
    call = null;
    if (c != null) {
      try {
        await c.leave();
      } catch (_) {}
    }
    await _post("${ApiEndpoints.baseUrl}/user/leave-online-class");
    attendanceId = null;
    if (pop && mounted) Get.back();
  }

  // =====================================================================
  // 🎨 same look as the trainer's own live class (white + navy + teal)
  // =====================================================================
  static const Color navy = Color(0xFF155A88);
  static const Color deepNavy = Color(0xFF0E466D);
  static const Color blue = Color(0xFF2C6F9F);
  static const Color teal = Color(0xFF28C2C2);
  static const Color red = Color(0xFFE45757);
  static const Color amber = Color(0xFFF5C542);
  static const Color bg = Color(0xFFE8F2F8);
  static const Color ink = Color(0xFF173A52);
  static const Color muted = Color(0xFF6B8496);
  static const Color line = Color(0xFFDCE7F0);

  String get _elapsed {
    final s = _liveSince;
    if (s == null) return '';
    final d = DateTime.now().difference(s);
    String two(int v) => v.toString().padLeft(2, '0');
    return d.inHours > 0
        ? '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
        : '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      body: Column(
        children: [
          // ---- navy bar ----
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [deepNavy, navy, blue], begin: Alignment.topLeft, end: Alignment.bottomRight),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 14, 10),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => _leave(),
                      icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 28),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.title.isEmpty ? 'Special class' : widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                          Text('Everyone together • you can talk any time',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(color: Colors.white.withOpacity(.75), fontSize: 10.5)),
                        ],
                      ),
                    ),
                    if (phase == _Phase.live)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(8)),
                        child: Text('LIVE',
                            style: GoogleFonts.poppins(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: phase == _Phase.live ? _live() : Center(child: _status())),
          if (phase == _Phase.live) _bottomBar(),
        ],
      ),
    );
  }

  // ---------------- waiting / joining / error ----------------
  Widget _status() {
    final (IconData? icon, String title, String sub) = switch (phase) {
      _Phase.preparing => (null, 'Getting ready…', widget.title),
      _Phase.joining => (null, 'Joining…', widget.title),
      _Phase.waiting => (
          Icons.hourglass_top_rounded,
          'Not started yet',
          '${widget.title}${widget.startTime.isNotEmpty ? ' starts at ${widget.startTime}' : ''}.\nStay on this page — you join automatically when Sir starts.'
        ),
      _ => (Icons.error_outline_rounded, 'Could not join', errorText),
    };
    return Padding(
      padding: const EdgeInsets.all(22),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), border: Border.all(color: line)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon == null)
              const SizedBox(width: 38, height: 38, child: CircularProgressIndicator(color: navy, strokeWidth: 3))
            else
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: (phase == _Phase.error ? red : navy).withOpacity(.1), shape: BoxShape.circle),
                child: Icon(icon, color: phase == _Phase.error ? red : navy, size: 30),
              ),
            const SizedBox(height: 14),
            Text(title, textAlign: TextAlign.center, style: GoogleFonts.poppins(color: ink, fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(sub, textAlign: TextAlign.center, style: GoogleFonts.poppins(color: muted, fontSize: 12, height: 1.45)),
            if (phase == _Phase.error) ...[
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _connect,
                icon: const Icon(Icons.refresh_rounded),
                label: Text('Try again', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: navy,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ---------------- live class ----------------
  Widget _live() {
    final c = call;
    if (c == null) return const SizedBox.shrink();
    final seen = <String>{};
    final others = c.state.value.callParticipants.where((p) => !p.isLocal && seen.add(p.userId)).toList()
      ..sort((a, b) {
        int r(CallParticipantState p) => p.isSpeaking ? 0 : (p.isAudioEnabled ? 1 : 2);
        final x = r(a).compareTo(r(b));
        return x != 0 ? x : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    bool staffLike(CallParticipantState p) => p.roles.contains('trainer') || p.roles.contains('admin');
    final trainers = others.where(staffLike).toList();
    final students = others.where((p) => !staffLike(p)).toList();
    final speaker = others.firstWhereOrNull((p) => p.isSpeaking);
    final micOnCount = others.where((p) => p.isAudioEnabled).length;
    final locked = _studentsLocked;

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      children: [
        // LIVE strip
        _card(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(width: 8, height: 8, decoration: const BoxDecoration(color: red, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Text('LIVE', style: GoogleFonts.poppins(color: red, fontSize: 11, fontWeight: FontWeight.w800)),
              const SizedBox(width: 6),
              Text(_elapsed, style: GoogleFonts.poppins(color: ink, fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(width: 10),
              Container(width: 1, height: 16, color: line),
              const SizedBox(width: 10),
              const Icon(Icons.groups_rounded, size: 16, color: navy),
              const SizedBox(width: 4),
              Text('${others.length + 1} in class',
                  style: GoogleFonts.poppins(color: ink, fontSize: 12, fontWeight: FontWeight.w700)),
              const Spacer(),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: (speaker != null ? teal : (locked ? amber : teal)).withOpacity(.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    speaker != null
                        ? '🔊 ${speaker.name.isEmpty ? 'Speaking' : speaker.name}'
                        : (locked ? '🔒 Students muted' : '🎤 Mics open'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(color: ink, fontSize: 10.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // my mic
        _card(
          child: Row(
            children: [
              GestureDetector(
                onTap: _micBusy ? null : _toggleMic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 62,
                  height: 62,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _micOn ? teal : const Color(0xFFEEF4F8),
                    border: Border.all(color: _micOn ? teal.withOpacity(.4) : line, width: _micOn ? 5 : 1.5),
                  ),
                  child: _micBusy
                      ? const Padding(
                          padding: EdgeInsets.all(19),
                          child: CircularProgressIndicator(strokeWidth: 2, color: navy),
                        )
                      : Icon(_micOn ? Icons.mic_rounded : Icons.mic_off_rounded,
                          color: _micOn ? Colors.white : navy, size: 28),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_micOn ? 'You are talking' : 'Your mic is off',
                        style: GoogleFonts.poppins(color: ink, fontSize: 15, fontWeight: FontWeight.w800)),
                    Text(
                      _micOn
                          ? 'Everyone hears you • tap to mute'
                          : 'Trainers can talk any time (mic turns off by itself after 40 s of quiet)',
                      style: GoogleFonts.poppins(color: muted, fontSize: 11, height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // numbers
        Row(
          children: [
            _stat('${students.length}', 'Students', Icons.school_rounded, teal),
            const SizedBox(width: 8),
            _stat('${trainers.length + 1}', 'Trainers', Icons.co_present_rounded, navy),
            const SizedBox(width: 8),
            _stat('${micOnCount + (_micOn ? 1 : 0)}', 'Mic on', Icons.mic_rounded, const Color(0xFF16A66A)),
            const SizedBox(width: 8),
            _stat('${_hands.length}', 'Hands', Icons.pan_tool_rounded, const Color(0xFFC78B00)),
          ],
        ),
        const SizedBox(height: 10),

        // ✋ raised hands (Sir decides who talks — trainers can see them)
        if (_hands.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7DD),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: amber),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.pan_tool_rounded, color: Color(0xFFC78B00), size: 16),
                  const SizedBox(width: 6),
                  Text('Raised hands (${_hands.length})',
                      style: GoogleFonts.poppins(color: ink, fontSize: 12.5, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text('Sir allows who talks', style: GoogleFonts.poppins(color: muted, fontSize: 10)),
                ]),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final n in _hands.values)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                        child: Text('✋ ${n.isEmpty ? 'Student' : n}',
                            style: GoogleFonts.poppins(color: ink, fontSize: 11, fontWeight: FontWeight.w600)),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Students | Trainers
        _card(
          padding: const EdgeInsets.all(3),
          child: Row(children: [
            _tabBtn(0, 'Students', students.length),
            _tabBtn(1, 'Trainers', trainers.length),
          ]),
        ),
        const SizedBox(height: 10),
        _card(
          child: (_tab == 0 ? students : trainers).isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: Text(_tab == 0 ? 'No students yet' : 'No other trainers yet',
                        style: GoogleFonts.poppins(color: muted, fontSize: 12)),
                  ),
                )
              : Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in (_tab == 0 ? students : trainers).take(150))
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: p.isSpeaking ? teal.withOpacity(.16) : const Color(0xFFF2F6F9),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: p.isSpeaking ? teal : line),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(p.isAudioEnabled ? Icons.mic_rounded : Icons.mic_off_rounded,
                                size: 13, color: p.isAudioEnabled ? teal : muted),
                            const SizedBox(width: 4),
                            Text(
                              '${_hands.containsKey(p.userId) ? '✋ ' : ''}${p.name.isEmpty ? 'Guest' : p.name}',
                              style: GoogleFonts.poppins(color: ink, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        if (_tab == 0 && students.length > 150)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('+ ${students.length - 150} more students listening',
                textAlign: TextAlign.center, style: GoogleFonts.poppins(color: muted, fontSize: 11)),
          ),
        const SizedBox(height: 8),
        Center(
          child: Text('✓ Your attendance is counted',
              style: GoogleFonts.poppins(color: const Color(0xFF16A66A), fontSize: 11, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _bottomBar() {
    final micOn = _micOn;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: line))),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            SizedBox(
              width: 64,
              height: 52,
              child: ElevatedButton(
                onPressed: _micBusy ? null : _toggleMic,
                style: ElevatedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  backgroundColor: micOn ? teal : const Color(0xFFEEF4F8),
                  foregroundColor: micOn ? Colors.white : navy,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                child: Icon(micOn ? Icons.mic_rounded : Icons.mic_off_rounded, size: 26),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: () => _leave(),
                  icon: const Icon(Icons.call_end_rounded),
                  label: Text('Leave class', style: GoogleFonts.poppins(fontWeight: FontWeight.w800, fontSize: 14)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: red,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Widget child, EdgeInsets padding = const EdgeInsets.all(14)}) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: line),
        ),
        child: child,
      );

  Widget _stat(String value, String label, IconData icon, Color c) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
          child: Column(
            children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 14, color: c),
                const SizedBox(width: 4),
                Text(value, style: GoogleFonts.poppins(color: c, fontSize: 16, fontWeight: FontWeight.w800, height: 1.1)),
              ]),
              Text(label, style: GoogleFonts.poppins(color: muted, fontSize: 9.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );

  Widget _tabBtn(int i, String label, int count) {
    final sel = _tab == i;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tab = i),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(color: sel ? navy : Colors.transparent, borderRadius: BorderRadius.circular(12)),
          child: Text('$label  $count',
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(color: sel ? Colors.white : ink, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}
