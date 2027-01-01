// =========================================================================
// 🕐 MY PERMISSIONS & 🌴 LEAVES — trainer
//
//   • "Ask for permission": reason + the time you want to go (e.g. 5:00 PM) + about how long
//   • status: waiting → approved → OUT (manager logged you out at 5:00 PM)
//             → back (manager logged you in at 6:20 PM) = 1h 20m
//   • this month: total permission hours + leave days, day by day
//   The manager logs you out / in and enters leaves from the admin app.
//
//   Uses: POST /api/trainer/permissions        { reason, fromTime, hours }
//         GET  /api/trainer/permissions?month=YYYY-MM
//         POST /api/trainer/permissions/:id/cancel
// =========================================================================
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';

const Color _text = Color(0xFF16324A);
const Color _secondary = Color(0xFF667F95);
const Color _border = Color(0xFFDCE7EF);
const Color _bg = Color(0xFFE8F2F8);
const Color _navy = Color(0xFF155A88);
const Color _green = Color(0xFF16A66A);
const Color _red = Color(0xFFE45757);
const Color _amber = Color(0xFFE59E1B);
const Color _purple = Color(0xFF7A5AF8);

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

class TrainerPermissionsScreen extends StatefulWidget {
  const TrainerPermissionsScreen({super.key});

  @override
  State<TrainerPermissionsScreen> createState() => _TrainerPermissionsScreenState();
}

class _TrainerPermissionsScreenState extends State<TrainerPermissionsScreen> {
  bool _loading = true;
  bool _sending = false;
  String? _error;
  Map<String, dynamic> _data = {};
  late String _month = _thisMonth();
  Timer? _poll;

  static String _thisMonth() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}';
  }

  String _monthLabel(String ym) {
    final p = ym.split('-');
    final m = int.tryParse(p.length > 1 ? p[1] : '') ?? 1;
    return '${_months[(m - 1).clamp(0, 11)]} ${p[0]}';
  }

  String _shiftMonth(String ym, int by) {
    final p = ym.split('-');
    var y = int.parse(p[0]);
    var m = int.parse(p[1]) + by;
    while (m < 1) {
      m += 12;
      y--;
    }
    while (m > 12) {
      m -= 12;
      y++;
    }
    return '$y-${m.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _load();
    // manager approves / logs me out → see it within 30 s
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet && mounted) setState(() => _loading = true);
    try {
      final r = await http
          .get(Uri.parse('${ApiEndpoints.baseUrl}/trainer/permissions?month=$_month'), headers: ApiHeaders.json())
          .timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw 'Could not load (${r.statusCode})';
      if (!mounted) return;
      setState(() {
        _data = Map<String, dynamic>.from(jsonDecode(r.body));
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _toast(String msg, Color c) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: GoogleFonts.poppins(color: Colors.white)),
        backgroundColor: c,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _ask() async {
    final reason = TextEditingController();
    TimeOfDay at = TimeOfDay.now();
    double hours = 1;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(18, 16, 18, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Ask for permission', style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w800, color: _text)),
              Text('Tell your manager first. They will log you out and in.',
                  style: GoogleFonts.poppins(fontSize: 12, color: _secondary)),
              const SizedBox(height: 14),
              TextField(
                controller: reason,
                maxLength: 300,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: 'Why do you need permission?',
                  hintText: 'e.g. bank work, hospital',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 6),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  final v = await showTimePicker(context: ctx, initialTime: at);
                  if (v != null) setS(() => at = v);
                },
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: _border)),
                  child: Row(children: [
                    const Icon(Icons.logout_rounded, color: _navy),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('I want to go at', style: GoogleFonts.poppins(fontSize: 13, color: _secondary)),
                    ),
                    Text(at.format(ctx), style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w800, color: _text)),
                    const SizedBox(width: 6),
                    const Icon(Icons.edit_rounded, size: 17, color: _secondary),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Text('About how long: ${hours == hours.roundToDouble() ? hours.toInt() : hours} hour${hours == 1 ? '' : 's'}',
                  style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: _text)),
              Slider(
                value: hours,
                min: 0.5,
                max: 6,
                divisions: 11,
                activeColor: _navy,
                label: '$hours h',
                onChanged: (v) => setS(() => hours = v),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _navy,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.send_rounded),
                  label: Text('Send to manager', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    if (reason.text.trim().isEmpty) return _toast('Write the reason', _red);
    setState(() => _sending = true);
    try {
      final r = await http
          .post(
            Uri.parse('${ApiEndpoints.baseUrl}/trainer/permissions'),
            headers: ApiHeaders.json(),
            body: jsonEncode({
              'reason': reason.text.trim(),
              'fromTime': '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
              'hours': hours,
            }),
          )
          .timeout(const Duration(seconds: 30));
      final d = jsonDecode(r.body);
      if (r.statusCode >= 300) throw (d is Map ? d['message'] : null) ?? 'Could not send';
      _toast('${d['message'] ?? 'Sent'}', _green);
      _load(quiet: true);
    } catch (e) {
      _toast(e.toString(), _red);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _cancel(Map p) async {
    try {
      final r = await http
          .post(Uri.parse('${ApiEndpoints.baseUrl}/trainer/permissions/${p['_id']}/cancel'), headers: ApiHeaders.json())
          .timeout(const Duration(seconds: 30));
      final d = jsonDecode(r.body);
      if (r.statusCode >= 300) throw (d is Map ? d['message'] : null) ?? 'Could not cancel';
      _toast('Cancelled', _secondary);
      _load(quiet: true);
    } catch (e) {
      _toast(e.toString(), _red);
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _data['open'] is Map ? Map<String, dynamic>.from(_data['open']) : null;
    final leaveToday = _data['leaveToday'] is Map ? Map<String, dynamic>.from(_data['leaveToday']) : null;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: _text,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: Text('Permissions & leaves', style: GoogleFonts.poppins(fontWeight: FontWeight.w800, fontSize: 17)),
      ),
      floatingActionButton: open == null && !_loading
          ? FloatingActionButton.extended(
              backgroundColor: _navy,
              foregroundColor: Colors.white,
              onPressed: _sending ? null : _ask,
              icon: const Icon(Icons.more_time_rounded),
              label: Text('Ask for permission', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _navy))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 100),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text(_error!, style: GoogleFonts.poppins(color: _red, fontSize: 12)),
                            ),
                          if (leaveToday != null) _leaveTodayCard(leaveToday),
                          if (open != null) _openCard(open),
                          const SizedBox(height: 6),
                          _monthHeader(),
                          const SizedBox(height: 8),
                          _totals(),
                          const SizedBox(height: 12),
                          ..._history(),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _box({required Widget child, Color? edge}) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: edge?.withValues(alpha: 0.5) ?? _border, width: edge == null ? 1 : 1.4),
        ),
        child: child,
      );

  Widget _leaveTodayCard(Map p) => _box(
        edge: _purple,
        child: Row(children: [
          const Text('🌴', style: TextStyle(fontSize: 26)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                p['half'] == 'morning'
                    ? 'Leave today — morning'
                    : p['half'] == 'afternoon'
                        ? 'Leave today — afternoon'
                        : 'You are on leave today',
                style: GoogleFonts.poppins(fontSize: 14.5, fontWeight: FontWeight.w800, color: _purple),
              ),
              if ('${p['reason'] ?? ''}'.isNotEmpty)
                Text('${p['reason']}', style: GoogleFonts.poppins(fontSize: 12, color: _secondary)),
            ]),
          ),
        ]),
      );

  /// the permission that is going on now
  Widget _openCard(Map p) {
    final st = '${p['status']}';
    final (String title, String sub, Color c, IconData icon) = switch (st) {
      'requested' => ('Waiting for the manager', 'You asked to go at ${p['fromLabel']}', _amber, Icons.hourglass_top_rounded),
      'approved' => ('Approved ✅', 'The manager will log you out when you go (${p['fromLabel']})', _green, Icons.verified_rounded),
      'out' => ('You are OUT', 'Logged out at ${p['outLabel']} • ${p['timeText'] == '' ? '0m' : p['timeText']} so far', _red,
          Icons.directions_walk_rounded),
      _ => ('Permission', '', _navy, Icons.schedule_rounded),
    };
    return _box(
      edge: c,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
            child: Icon(icon, color: c),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w800, color: c)),
              Text(sub, style: GoogleFonts.poppins(fontSize: 12, color: _secondary)),
            ]),
          ),
        ]),
        if ('${p['reason'] ?? ''}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('💬 ${p['reason']}', style: GoogleFonts.poppins(fontSize: 12.5, color: _text)),
          ),
        if (st == 'out')
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('When you are back, tell the manager — they will log you in.',
                style: GoogleFonts.poppins(fontSize: 11.5, color: _secondary)),
          ),
        if (st == 'requested' || st == 'approved')
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _cancel(p),
              child: Text('Cancel request', style: GoogleFonts.poppins(color: _red, fontWeight: FontWeight.w600)),
            ),
          ),
      ]),
    );
  }

  Widget _monthHeader() => Row(children: [
        IconButton(
          onPressed: () {
            setState(() => _month = _shiftMonth(_month, -1));
            _load(quiet: true);
          },
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Text(_monthLabel(_month),
              textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w800, color: _text)),
        ),
        IconButton(
          onPressed: _month == _thisMonth()
              ? null
              : () {
                  setState(() => _month = _shiftMonth(_month, 1));
                  _load(quiet: true);
                },
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ]);

  Widget _totals() {
    final t = _data['totals'] is Map ? Map<String, dynamic>.from(_data['totals']) : <String, dynamic>{};
    final num ld = (t['leaveDays'] ?? 0) as num;
    Widget stat(String v, String label, Color c) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _border)),
            child: Column(children: [
              Text(v, style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w800, color: c)),
              Text(label, style: GoogleFonts.poppins(fontSize: 10.5, color: _secondary)),
            ]),
          ),
        );
    return Row(children: [
      stat('${t['permissionText'] ?? '0h'}', 'Permission time', _navy),
      const SizedBox(width: 8),
      stat('${t['permissions'] ?? 0}', 'Permissions', _amber),
      const SizedBox(width: 8),
      stat(ld == ld.roundToDouble() ? '${ld.toInt()}' : '$ld', 'Leave days', _purple),
    ]);
  }

  List<Widget> _history() {
    final rows = ((_data['rows'] as List?) ?? []).whereType<Map>().toList();
    if (rows.isEmpty) {
      return [
        _box(
          child: Text('No permissions or leaves in ${_monthLabel(_month)}.',
              textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 12.5, color: _secondary)),
        ),
      ];
    }
    return [
      for (final r in rows)
        _box(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r['kind'] == 'leave' ? '🌴' : '🕐', style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  r['kind'] == 'leave'
                      ? 'Leave • ${r['half'] == 'morning' ? 'morning' : r['half'] == 'afternoon' ? 'afternoon' : 'full day'}'
                      : r['status'] == 'done'
                          ? '${r['outLabel']} → ${r['backLabel']}  •  ${r['timeText']}'
                          : r['status'] == 'out'
                              ? 'Out since ${r['outLabel']}'
                              : r['status'] == 'rejected'
                                  ? 'Not approved'
                                  : 'Asked for ${r['fromLabel']} • ${r['status']}',
                  style: GoogleFonts.poppins(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: r['kind'] == 'leave'
                        ? _purple
                        : r['status'] == 'rejected'
                            ? _red
                            : _navy,
                  ),
                ),
                Text('${r['date']}${'${r['reason'] ?? ''}'.isNotEmpty ? ' • ${r['reason']}' : ''}',
                    style: GoogleFonts.poppins(fontSize: 11.5, color: _secondary)),
                if ('${r['note'] ?? ''}'.isNotEmpty)
                  Text('Manager: ${r['note']}', style: GoogleFonts.poppins(fontSize: 11.5, color: _red)),
              ]),
            ),
          ]),
        ),
    ];
  }
}
