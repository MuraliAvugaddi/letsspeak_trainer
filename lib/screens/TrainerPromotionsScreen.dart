import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';
import 'package:letsspeak_trainer/services/trainer_alerts.dart';

// =========================================================================
// 📝 PROMOTIONS (trainer) — once a month, for each of MY students:
//    ⬆️ Promote · 🔁 Stay back · 🚪 Dropout (reason) · 📞 Need to talk
//
//   3 tabs:  To decide  →  Waiting for admin  →  Approved
//   • "Send to admin" → the admin checks and approves
//   • the screen updates BY ITSELF when the admin decides (no refresh button
//     needed): live signal + every 30 s + when the app comes back
//   • 📅 month button (top right) → see what happened in past months
// =========================================================================

const _navy = Color(0xff155A88);
const _ink = Color(0xff16324A);
const _muted = Color(0xff71859A);
const _bg = Color(0xffEEF4F9);
const _line = Color(0xffDDE6EE);
const _green = Color(0xff1E9E6A);
const _blue = Color(0xff2F6FDB);
const _red = Color(0xffD64545);
const _orange = Color(0xffE08A1E);

/// The trainer app uses a dark theme → dialogs here use this light one,
/// so text is always dark on white (readable).
final ThemeData _light = ThemeData(
  useMaterial3: true,
  brightness: Brightness.light,
  colorSchemeSeed: _navy,
  scaffoldBackgroundColor: _bg,
  dialogTheme: const DialogThemeData(backgroundColor: Colors.white, surfaceTintColor: Colors.white),
  bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Colors.white, surfaceTintColor: Colors.white),
);

class _Opt {
  final String key, label, done;
  final IconData icon;
  final Color color;
  const _Opt(this.key, this.label, this.done, this.icon, this.color);
}

const _options = [
  _Opt('promote', 'Promote', 'Promoted', Icons.arrow_upward_rounded, _green),
  _Opt('stay', 'Stay back', 'Stays back', Icons.replay_rounded, _blue),
  _Opt('dropout', 'Dropout', 'Dropped out', Icons.logout_rounded, _red),
  _Opt('talk', 'Need to talk', 'Talked', Icons.phone_in_talk_rounded, _orange),
];

_Opt? _optOf(dynamic key) {
  for (final o in _options) {
    if (o.key == key) return o;
  }
  return null;
}

const _dropReasons = ['Fees problem', 'Timing problem', 'Moving to another place', 'Health reasons', 'Not interested', 'Joined job / college'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _when(dynamic iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  return d == null ? '' : '${d.day} ${_months[d.month - 1]}';
}

class _Choice {
  String decision;
  String reason;
  String note;
  _Choice(this.decision, {this.reason = '', this.note = ''});
}

class TrainerPromotionsScreen extends StatefulWidget {
  const TrainerPromotionsScreen({super.key});

  @override
  State<TrainerPromotionsScreen> createState() => _TrainerPromotionsScreenState();
}

class _TrainerPromotionsScreenState extends State<TrainerPromotionsScreen> with WidgetsBindingObserver {
  bool _loading = true;
  bool _sending = false;
  String? _error;

  String _month = ''; // '' = this month
  String _monthLabel = '';
  bool _isCurrent = true;
  List<Map<String, dynamic>> _monthsList = [];
  String _title = '';
  List<Map<String, dynamic>> _batches = [];
  List<Map<String, dynamic>> _history = [];

  int _tab = 0; // 0 To decide · 1 Waiting · 2 Approved
  String _batch = 'All';

  /// what the trainer picked on this screen (student id → choice)
  final Map<String, _Choice> _picked = {};

  /// students the trainer changed here and has not sent yet (kept on auto-refresh)
  final Set<String> _dirty = {};

  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TrainerAlerts.promotionsTick.addListener(_silent);
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _silent());
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TrainerAlerts.promotionsTick.removeListener(_silent);
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _silent();
  }

  void _silent() {
    if (mounted && !_sending) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final q = _month.isEmpty ? '' : '?month=$_month';
      final r = await http
          .get(Uri.parse('${ApiEndpoints.baseUrl}/trainer/promotions/students$q'), headers: ApiHeaders.auth())
          .timeout(const Duration(seconds: 20));
      final body = jsonDecode(r.body);
      if (r.statusCode != 200) throw (body is Map ? body['message'] : null) ?? 'Could not load your students';
      if (!mounted) return;
      setState(() {
        _error = null;
        _title = '${body['class']?['title'] ?? ''}';
        _monthLabel = '${body['monthLabel'] ?? ''}';
        _isCurrent = body['isCurrent'] != false;
        _monthsList = List<Map<String, dynamic>>.from((body['months'] ?? []).map((m) => Map<String, dynamic>.from(m)));
        _batches = List<Map<String, dynamic>>.from((body['batches'] ?? []).map((b) => Map<String, dynamic>.from(b)));
        _history = List<Map<String, dynamic>>.from((body['history'] ?? []).map((h) => Map<String, dynamic>.from(h)));
        // what is waiting at the admin → shown as picked (unless changed here)
        for (final s in _allStudents) {
          final id = '${s['id']}';
          if (_dirty.contains(id)) continue;
          final req = s['request'];
          if (req is Map && req['status'] == 'pending') {
            _picked[id] = _Choice('${req['decision']}', reason: '${req['reason'] ?? ''}', note: '${req['note'] ?? ''}');
          } else {
            _picked.remove(id);
          }
        }
        if (_batch != 'All' && !_batches.any((b) => b['batchTime'] == _batch)) _batch = 'All';
      });
    } catch (e) {
      if (!silent && mounted) setState(() => _error = e.toString());
    }
    if (mounted && !silent) setState(() => _loading = false);
  }

  // ------------------------------------------------------------- data
  List<Map<String, dynamic>> get _allStudents => [
        for (final b in _batches)
          ...List<Map<String, dynamic>>.from((b['students'] ?? []).map((s) => Map<String, dynamic>.from(s)))
      ];

  String? _statusOf(Map<String, dynamic> s) {
    final r = s['request'];
    return r is Map ? '${r['status']}' : null;
  }

  /// To decide = nothing sent this month, or the admin said no
  List<Map<String, dynamic>> get _toDecide =>
      _allStudents.where((s) => _statusOf(s) == null || _statusOf(s) == 'rejected').toList();
  List<Map<String, dynamic>> get _waiting => _allStudents.where((s) => _statusOf(s) == 'pending').toList();

  /// Approved this month (also students who already moved up to the next stage)
  List<Map<String, dynamic>> get _approved => _history.where((h) => h['status'] == 'approved').toList();

  List<Map<String, dynamic>> _filterBatch(List<Map<String, dynamic>> list) =>
      _batch == 'All' ? list : list.where((s) => s['batchTime'] == _batch).toList();

  /// choices that differ from what the server has
  List<Map<String, dynamic>> get _changes {
    final out = <Map<String, dynamic>>[];
    for (final s in _allStudents) {
      final id = '${s['id']}';
      if (_statusOf(s) == 'approved') continue;
      final req = s['request'];
      final pending = (req is Map && req['status'] == 'pending') ? req : null;
      final c = _picked[id];
      if (c == null) {
        if (pending != null) out.add({'userId': id, 'decision': 'clear', 'name': s['name']});
        continue;
      }
      if (pending == null ||
          pending['decision'] != c.decision ||
          '${pending['reason'] ?? ''}' != c.reason ||
          '${pending['note'] ?? ''}' != c.note) {
        out.add({'userId': id, 'decision': c.decision, 'reason': c.reason, 'note': c.note, 'name': s['name']});
      }
    }
    return out;
  }

  // ------------------------------------------------------------- actions
  void _set(String id, _Choice? c) => setState(() {
        _dirty.add(id);
        if (c == null) {
          _picked.remove(id);
        } else {
          _picked[id] = c;
        }
      });

  Future<void> _pick(Map<String, dynamic> s, _Opt o) async {
    final id = '${s['id']}';
    final cur = _picked[id];
    if (o.key == 'dropout') {
      final reason = await _askText(
        title: 'Why is ${s['name']} dropping out?',
        hint: 'Write the reason…',
        initial: cur?.decision == 'dropout' ? cur!.reason : '',
        required: true,
        color: _red,
        suggestions: _dropReasons,
        allowRemove: cur?.decision == 'dropout',
      );
      if (reason == null) return;
      _set(id, reason == '__remove__' ? null : _Choice('dropout', reason: reason));
      return;
    }
    if (o.key == 'talk') {
      final note = await _askText(
        title: 'Need to talk — ${s['name']}',
        hint: 'What should the manager talk about? (optional)',
        initial: cur?.decision == 'talk' ? cur!.note : '',
        required: false,
        color: _orange,
        allowRemove: cur?.decision == 'talk',
      );
      if (note == null) return;
      _set(id, note == '__remove__' ? null : _Choice('talk', note: note));
      return;
    }
    // tap the same again → un-pick
    _set(id, cur?.decision == o.key ? null : _Choice(o.key));
  }

  Future<String?> _askText({
    required String title,
    required String hint,
    required String initial,
    required bool required,
    required Color color,
    List<String> suggestions = const [],
    bool allowRemove = false,
  }) {
    final ctrl = TextEditingController(text: initial);
    return Get.dialog<String>(
      Theme(
        data: _light,
        child: StatefulBuilder(builder: (context, setLocal) {
          final ok = !required || ctrl.text.trim().length >= 3;
          return AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Text(title, style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w700, color: _ink)),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (suggestions.isNotEmpty) ...[
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final t in suggestions)
                        ActionChip(
                          label: Text(t, style: GoogleFonts.poppins(fontSize: 11.5, color: _ink)),
                          backgroundColor: color.withOpacity(0.08),
                          side: BorderSide(color: color.withOpacity(0.25)),
                          onPressed: () => setLocal(() => ctrl.text = t),
                        ),
                    ]),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: ctrl,
                    autofocus: suggestions.isEmpty,
                    maxLines: 3,
                    maxLength: 500,
                    onChanged: (_) => setLocal(() {}),
                    style: GoogleFonts.poppins(fontSize: 13.5, color: _ink),
                    decoration: InputDecoration(
                      hintText: hint,
                      hintStyle: GoogleFonts.poppins(fontSize: 12.5, color: _muted),
                      filled: true,
                      fillColor: const Color(0xffF6F9FC),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                      enabledBorder:
                          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: color, width: 1.6)),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              if (allowRemove)
                TextButton(
                  onPressed: () => Get.back(result: '__remove__'),
                  child: Text('Remove choice', style: GoogleFonts.poppins(color: _red)),
                ),
              TextButton(onPressed: () => Get.back(), child: Text('Cancel', style: GoogleFonts.poppins(color: _muted))),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: color,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: color.withOpacity(0.3),
                  disabledForegroundColor: Colors.white,
                ),
                onPressed: ok ? () => Get.back(result: ctrl.text.trim()) : null,
                child: Text('Save', style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
              ),
            ],
          );
        }),
      ),
    );
  }

  /// quick start: everyone in "To decide" without a choice → Promote
  void _restPromote() {
    var n = 0;
    for (final s in _filterBatch(_toDecide)) {
      final id = '${s['id']}';
      if (!_picked.containsKey(id)) {
        _picked[id] = _Choice('promote');
        _dirty.add(id);
        n++;
      }
    }
    setState(() {});
    _toast(n == 0 ? 'Everyone already has a choice' : '$n marked as Promote',
        n == 0 ? '' : 'Change the ones who should stay back, drop out or need a talk.', _green);
  }

  void _toast(String title, String msg, Color c) => Get.snackbar(title, msg,
      backgroundColor: c,
      colorText: Colors.white,
      snackPosition: SnackPosition.BOTTOM,
      margin: const EdgeInsets.all(12),
      borderRadius: 14,
      duration: const Duration(seconds: 3));

  Future<void> _send() async {
    final items = _changes;
    if (items.isEmpty) return;
    final yes = await Get.dialog<bool>(Theme(
      data: _light,
      child: AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Send ${items.length} to admin?', style: GoogleFonts.poppins(fontWeight: FontWeight.w700, color: _ink)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final i in items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Icon(_optOf(i['decision'])?.icon ?? Icons.undo_rounded,
                          size: 18, color: _optOf(i['decision'])?.color ?? _muted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('${i['name']}', style: GoogleFonts.poppins(fontSize: 13, color: _ink, fontWeight: FontWeight.w600)),
                      ),
                      Text(_optOf(i['decision'])?.label ?? 'Take back',
                          style: GoogleFonts.poppins(fontSize: 12, color: _optOf(i['decision'])?.color ?? _muted, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: const Color(0xffF1F6FA), borderRadius: BorderRadius.circular(12)),
                  child: Text('The admin checks and approves. Students move only after approval.',
                      style: GoogleFonts.poppins(fontSize: 12, color: _muted)),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: Text('Cancel', style: GoogleFonts.poppins(color: _muted))),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: _navy, foregroundColor: Colors.white),
            onPressed: () => Get.back(result: true),
            icon: const Icon(Icons.send_rounded, size: 18),
            label: Text('Send', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    ));
    if (yes != true) return;
    setState(() => _sending = true);
    try {
      final r = await http
          .post(Uri.parse('${ApiEndpoints.baseUrl}/trainer/promotions'),
              headers: ApiHeaders.json(),
              body: jsonEncode({
                'items': [for (final i in items) Map.of(i)..remove('name')]
              }))
          .timeout(const Duration(seconds: 30));
      final body = jsonDecode(r.body);
      final skipped = List.from(body is Map ? (body['skipped'] ?? []) : []);
      if (r.statusCode == 200) {
        _dirty.clear();
        _toast(
          'Sent to admin ✅',
          skipped.isEmpty
              ? 'You will see "Approved" here when the admin decides.'
              : skipped.map((x) => '${x['name'] ?? ''}: ${x['reason']}').join('\n'),
          skipped.isEmpty ? _green : _orange,
        );
        setState(() => _tab = 1); // → Waiting for admin
      } else {
        _toast('Could not send', '${body is Map ? body['message'] : ''}', _red);
      }
      await _load(silent: true);
    } catch (e) {
      _toast('Could not send', 'Check the internet and try again.', _red);
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _pickMonth() async {
    if (_monthsList.isEmpty) return;
    final m = await Get.bottomSheet<String>(
      Theme(
        data: _light,
        child: Container(
          decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
          child: SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(height: 10),
              Container(width: 40, height: 4, decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(4))),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text('Choose month', style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w700, color: _ink)),
              ),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final (i, x) in _monthsList.indexed)
                    ListTile(
                      leading: Icon(i == 0 ? Icons.today_rounded : Icons.history_rounded, color: i == 0 ? _navy : _muted),
                      title: Text('${x['label']}${i == 0 ? '  (this month)' : ''}',
                          style: GoogleFonts.poppins(fontWeight: FontWeight.w600, color: _ink)),
                      subtitle: (x['count'] ?? 0) > 0
                          ? Text('${x['count']} sent', style: GoogleFonts.poppins(fontSize: 11.5, color: _muted))
                          : null,
                      trailing: (_month.isEmpty ? i == 0 : _month == x['month'])
                          ? const Icon(Icons.check_circle_rounded, color: _green)
                          : null,
                      onTap: () => Get.back(result: i == 0 ? '' : '${x['month']}'),
                    ),
                ]),
              ),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      ),
      isScrollControlled: true,
    );
    if (m == null || m == _month) return;
    setState(() {
      _month = m;
      _batch = 'All';
      _tab = 0;
    });
    _load();
  }

  // ---------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    final changes = _isCurrent ? _changes.length : 0;
    return Theme(
      data: _light,
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          leading: IconButton(icon: const Icon(Icons.arrow_back_rounded, color: _ink), onPressed: () => Get.back()),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Promotions', style: GoogleFonts.poppins(color: _navy, fontSize: 17, fontWeight: FontWeight.w700)),
              if (_title.isNotEmpty)
                Text(_title, style: GoogleFonts.poppins(color: _muted, fontSize: 11, fontWeight: FontWeight.w500)),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: _pickMonth,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: _navy.withOpacity(0.08), borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.calendar_month_rounded, size: 17, color: _navy),
                    const SizedBox(width: 6),
                    Text(_monthLabel.isEmpty ? 'Month' : _monthLabel,
                        style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: _navy)),
                    const Icon(Icons.expand_more_rounded, size: 18, color: _navy),
                  ]),
                ),
              ),
            ),
          ],
          bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider(height: 1, color: _line)),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? _errorView()
                      : RefreshIndicator(onRefresh: _load, child: _isCurrent ? _currentView() : _historyView()),
            ),
          ),
        ),
        bottomNavigationBar: changes == 0
            ? null
            : SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    boxShadow: [BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, -2))],
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Text('$changes change${changes == 1 ? '' : 's'} not sent yet',
                          style: GoogleFonts.poppins(fontSize: 12.5, color: _ink, fontWeight: FontWeight.w600)),
                    ),
                    SizedBox(
                      height: 46,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _navy,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: _sending ? null : _send,
                        icon: _sending
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.send_rounded, size: 18),
                        label: Text('Send to admin', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ]),
                ),
              ),
      ),
    );
  }

  Widget _errorView() => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 60),
          const Icon(Icons.cloud_off_rounded, size: 46, color: _muted),
          const SizedBox(height: 12),
          Text(_error ?? '', textAlign: TextAlign.center, style: GoogleFonts.poppins(color: _ink)),
          const SizedBox(height: 16),
          Center(child: OutlinedButton(onPressed: _load, child: const Text('Try again'))),
        ],
      );

  // ---------------------------------------------------- this month
  Widget _currentView() {
    final total = _allStudents.length + _approved.where((a) => !_allStudents.any((s) => s['id'] == a['userId'])).length;
    final decided = _approved.length + _waiting.length;
    final lists = [_toDecide, _waiting, _approved];
    final list = _tab == 2 ? _approved : _filterBatch(lists[_tab]);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 30),
      children: [
        _summaryCard(total, decided),
        const SizedBox(height: 12),
        _tabs([_toDecide.length, _waiting.length, _approved.length]),
        const SizedBox(height: 10),
        if (_tab != 2 && _batches.length > 1) _batchChips(lists[_tab]),
        if (_tab == 0 && _toDecide.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _restPromote,
              icon: const Icon(Icons.done_all_rounded, size: 18, color: _green),
              label: Text('Mark the rest as Promote',
                  style: GoogleFonts.poppins(color: _green, fontWeight: FontWeight.w600, fontSize: 12)),
            ),
          ),
        if (list.isEmpty) _emptyTab(),
        if (_tab == 2) for (final h in list) _doneCard(h) else for (final s in list) _studentCard(s),
      ],
    );
  }

  Widget _summaryCard(int total, int decided) {
    final pct = total == 0 ? 0.0 : (decided / total).clamp(0.0, 1.0);
    final counts = <String, int>{for (final o in _options) o.key: 0};
    for (final c in _picked.values) {
      counts[c.decision] = (counts[c.decision] ?? 0) + 1;
    }
    for (final a in _approved) {
      final k = '${(a['finalDecision'] ?? '').toString().isEmpty ? a['decision'] : a['finalDecision']}';
      counts[k] = (counts[k] ?? 0) + 1;
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(colors: [Color(0xff155A88), Color(0xff1F78B4)]),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('$_monthLabel promotions',
                style: GoogleFonts.poppins(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          Text('$decided / $total done',
              style: GoogleFonts.poppins(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 8,
            backgroundColor: Colors.white24,
            valueColor: const AlwaysStoppedAnimation(Color(0xff7CE0B0)),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final o in _options)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.16), borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(o.icon, size: 13, color: Colors.white),
                const SizedBox(width: 4),
                Text('${o.label} ${counts[o.key] ?? 0}',
                    style: GoogleFonts.poppins(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w600)),
              ]),
            ),
        ]),
      ]),
    );
  }

  Widget _tabs(List<int> n) {
    const labels = ['To decide', 'Waiting for admin', 'Approved'];
    const icons = [Icons.edit_note_rounded, Icons.hourglass_top_rounded, Icons.verified_rounded];
    const colors = [_navy, _orange, _green];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: _line)),
      child: Row(children: [
        for (var i = 0; i < 3; i++)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => _tab = i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                decoration: BoxDecoration(
                  color: _tab == i ? colors[i] : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(children: [
                  Icon(icons[i], size: 18, color: _tab == i ? Colors.white : colors[i]),
                  const SizedBox(height: 2),
                  FittedBox(
                    child: Text('${labels[i]} (${n[i]})',
                        style: GoogleFonts.poppins(
                            fontSize: 11.5, fontWeight: FontWeight.w700, color: _tab == i ? Colors.white : _ink)),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _batchChips(List<Map<String, dynamic>> list) {
    final times = <String>{for (final s in list) '${s['batchTime']}'}.toList()..sort();
    if (times.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final t in ['All', ...times])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                showCheckmark: false,
                selectedColor: _navy,
                backgroundColor: Colors.white,
                side: BorderSide(color: _batch == t ? _navy : _line),
                label: Text(
                  t == 'All' ? 'All timings (${list.length})' : '$t (${list.where((s) => s['batchTime'] == t).length})',
                  style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w600, color: _batch == t ? Colors.white : _ink),
                ),
                selected: _batch == t,
                onSelected: (_) => setState(() => _batch = t),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _emptyTab() {
    final msgs = [
      ['All done for this month 🎉', 'Every student has a decision. Check "Waiting for admin" and "Approved".'],
      ['Nothing waiting', 'Pick for your students in "To decide" and send them to the admin.'],
      ['Nothing approved yet', 'When the admin approves, students show here automatically.'],
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Column(children: [
        Icon([Icons.celebration_rounded, Icons.hourglass_empty_rounded, Icons.verified_outlined][_tab], size: 44, color: _muted),
        const SizedBox(height: 10),
        Text(msgs[_tab][0], style: GoogleFonts.poppins(fontWeight: FontWeight.w700, color: _ink)),
        const SizedBox(height: 4),
        Text(msgs[_tab][1], textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 12, color: _muted)),
      ]),
    );
  }

  Widget _avatar(String name, Color c) => CircleAvatar(
        radius: 19,
        backgroundColor: c.withOpacity(0.12),
        child: Text(name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(),
            style: GoogleFonts.poppins(color: c, fontWeight: FontWeight.w700)),
      );

  Widget _badge(String t, Color c, {IconData? icon}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: c.withOpacity(0.1), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 13, color: c), const SizedBox(width: 4)],
          Text(t, style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: c)),
        ]),
      );

  /// a student I can still decide for (To decide / Waiting)
  Widget _studentCard(Map<String, dynamic> s) {
    final id = '${s['id']}';
    final c = _picked[id];
    final picked = _optOf(c?.decision);
    final att = Map<String, dynamic>.from(s['attendance'] ?? {});
    final pct = (att['percent'] ?? 0) as num;
    final total = (att['total'] ?? 0) as num;
    final req = s['request'] is Map ? Map<String, dynamic>.from(s['request']) : null;
    final status = req?['status'];
    final changedHere = _dirty.contains(id);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: picked?.color.withOpacity(0.6) ?? _line, width: picked == null ? 1 : 1.6),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _avatar('${s['name']}', _navy),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${s['name']}', style: GoogleFonts.poppins(fontSize: 14.5, fontWeight: FontWeight.w700, color: _ink)),
              Text(
                [
                  if (s['isGuestStage'] == true) '${s['stageLabel']}',
                  '${s['batchTime']}',
                  total > 0 ? 'Attendance $pct%' : 'No attendance yet',
                ].join('  •  '),
                style: GoogleFonts.poppins(fontSize: 11, color: _muted),
              ),
            ]),
          ),
          if (status == 'pending' && !changedHere)
            _badge('Waiting', _orange, icon: Icons.hourglass_top_rounded)
          else if (changedHere && _changes.any((x) => x['userId'] == id))
            _badge('Not sent', _navy, icon: Icons.edit_rounded),
        ]),
        if (status == 'rejected')
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: _red.withOpacity(0.07), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              const Icon(Icons.info_outline_rounded, size: 16, color: _red),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Admin said no to "${_optOf(req!['decision'])?.label ?? ''}"'
                  '${'${req['adminNote'] ?? ''}'.isNotEmpty ? ': ${req['adminNote']}' : ''} — choose again',
                  style: GoogleFonts.poppins(fontSize: 11.5, color: _red, fontWeight: FontWeight.w600),
                ),
              ),
            ]),
          ),
        const SizedBox(height: 12),
        Row(children: [
          for (final o in _options)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _optButton(o, selected: c?.decision == o.key, onTap: () => _pick(s, o)),
              ),
            ),
        ]),
        if (c != null && (c.reason.isNotEmpty || c.note.isNotEmpty))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(c.decision == 'dropout' ? 'Reason: ${c.reason}' : 'Note: ${c.note}',
                style: GoogleFonts.poppins(fontSize: 11.5, color: picked?.color ?? _muted, fontWeight: FontWeight.w500)),
          ),
      ]),
    );
  }

  Widget _optButton(_Opt o, {required bool selected, required VoidCallback onTap}) => Material(
        color: selected ? o.color : o.color.withOpacity(0.07),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(children: [
              Icon(selected ? Icons.check_circle_rounded : o.icon, size: 19, color: selected ? Colors.white : o.color),
              const SizedBox(height: 3),
              FittedBox(
                child: Text(o.label,
                    style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? Colors.white : o.color)),
              ),
            ]),
          ),
        ),
      );

  /// approved / history row — read only
  Widget _doneCard(Map<String, dynamic> h) {
    final status = '${h['status']}';
    final finalKey = '${h['finalDecision'] ?? ''}'.isEmpty ? h['decision'] : h['finalDecision'];
    final o = _optOf(finalKey) ?? _options.first;
    final asked = _optOf(h['decision']);
    String result;
    Color color;
    IconData icon;
    if (status == 'approved') {
      color = _green;
      icon = Icons.verified_rounded;
      result = finalKey == 'promote'
          ? 'Promoted → ${h['toStageLabel']}${'${h['toStream'] ?? ''}'.isNotEmpty ? ' • ${h['toStream']}' : ''}'
          : finalKey == 'stay'
              ? 'Stays in ${h['stageLabel']}'
              : finalKey == 'dropout'
                  ? 'Dropped out'
                  : 'Talked — no change';
    } else if (status == 'rejected') {
      color = _red;
      icon = Icons.cancel_rounded;
      result = 'Admin said no${'${h['adminNote'] ?? ''}'.isNotEmpty ? ': ${h['adminNote']}' : ''}';
    } else {
      color = _orange;
      icon = Icons.hourglass_top_rounded;
      result = 'Waiting for admin';
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _avatar('${h['name']}', o.color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${h['name']}', style: GoogleFonts.poppins(fontSize: 14.5, fontWeight: FontWeight.w700, color: _ink)),
            Text('${h['stageLabel']}  •  ${h['batchTime'] ?? ''}', style: GoogleFonts.poppins(fontSize: 11, color: _muted)),
            const SizedBox(height: 6),
            Row(children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(result, style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
              ),
            ]),
            if (asked != null && asked.key != finalKey && status == 'approved')
              Text('You asked: ${asked.label}', style: GoogleFonts.poppins(fontSize: 11, color: _muted)),
            if ('${h['reason'] ?? ''}'.isNotEmpty)
              Text('Reason: ${h['reason']}', style: GoogleFonts.poppins(fontSize: 11, color: _muted)),
            if ('${h['note'] ?? ''}'.isNotEmpty) Text('Note: ${h['note']}', style: GoogleFonts.poppins(fontSize: 11, color: _muted)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _badge(asked?.label ?? '', asked?.color ?? _muted),
          const SizedBox(height: 4),
          Text(_when(status == 'pending' ? h['sentAt'] : h['decidedAt']),
              style: GoogleFonts.poppins(fontSize: 10.5, color: _muted)),
        ]),
      ]),
    );
  }

  // ---------------------------------------------------- past month
  Widget _historyView() {
    final counts = <String, int>{'approved': 0, 'rejected': 0, 'pending': 0};
    for (final h in _history) {
      counts['${h['status']}'] = (counts['${h['status']}'] ?? 0) + 1;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 30),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: _line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.history_rounded, color: _navy),
              const SizedBox(width: 8),
              Expanded(
                child: Text('$_monthLabel — history',
                    style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: _ink)),
              ),
              TextButton(
                onPressed: () {
                  setState(() {
                    _month = '';
                    _tab = 0;
                  });
                  _load();
                },
                child: Text('This month →', style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: _navy)),
              ),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              _badge('Approved ${counts['approved']}', _green, icon: Icons.verified_rounded),
              _badge('Said no ${counts['rejected']}', _red, icon: Icons.cancel_rounded),
              if ((counts['pending'] ?? 0) > 0) _badge('Still waiting ${counts['pending']}', _orange, icon: Icons.hourglass_top_rounded),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        if (_history.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Text('Nothing was sent in $_monthLabel.', textAlign: TextAlign.center, style: GoogleFonts.poppins(color: _muted)),
          ),
        for (final h in _history) _doneCard(h),
      ],
    );
  }
}
