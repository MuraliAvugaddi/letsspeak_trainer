import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/Api/api_headers.dart';
import 'package:letsspeak_trainer/Api/batch_slots.dart';
import 'package:letsspeak_trainer/screens/club_access_sheet.dart';
import 'package:letsspeak_trainer/Api/stream_names.dart'; // 🧩 A → Stream E1

const double instituteLat = 17.729417;
const double instituteLng = 83.312231;
const double allowedRadius = 40.0;

class TeacherAttendanceScreen extends StatefulWidget {
  final Map<String, dynamic> teacherData;

  const TeacherAttendanceScreen({super.key, required this.teacherData});

  @override
  State<TeacherAttendanceScreen> createState() =>
      _TeacherAttendanceScreenState();
}

class _TeacherAttendanceScreenState extends State<TeacherAttendanceScreen>
    with WidgetsBindingObserver {
  bool isLoading = true;
  bool isCheckingIn = false;

  List<Map<String, dynamic>> attendanceList = [];

  // 🗣 club access of students (userId → "stage2") in my language
  Map<String, String> _clubOf = {};

  String get _myLanguage =>
      (widget.teacherData['language']?.toString() ?? 'English').toLowerCase() ==
          'hindi'
      ? 'Hindi'
      : 'English';

  Future<void> _loadClubAccess() async {
    try {
      final res = await http
          .get(
            Uri.parse(
              '${ApiEndpoints.baseUrl}/clubs/access?language=$_myLanguage',
            ),
            headers: ApiHeaders.auth(),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200 || !mounted) return;
      final d = jsonDecode(res.body);
      final map = <String, String>{};
      for (final r in (d['rows'] as List? ?? [])) {
        if (r is Map) map['${r['userId']}'] = '${r['stage']}';
      }
      setState(() => _clubOf = map);
    } catch (_) {}
  }

  /// "Club" button on a student → choose club Stage 1–5 → student gets a notification
  Future<void> _openClubAccess(Map<String, dynamic> student) async {
    final id = (student['userId'] ?? '').toString();
    if (id.isEmpty) return;
    final changed = await showClubAccessSheet(
      context,
      userId: id,
      name: (student['userName'] ?? 'Student').toString(),
      lockLanguage: _myLanguage,
    );
    if (changed) _loadClubAccess();
  }

  Widget _clubButton(Map<String, dynamic> student) {
    final String st = _clubOf[(student['userId'] ?? '').toString()] ?? '';
    final bool has = st.isNotEmpty;
    final c = has ? const Color(0xFF12B76A) : navy;
    return Tooltip(
      message: has
          ? 'In club ${st.replaceAll('stage', 'Stage ')} • change'
          : 'Give club access',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _openClubAccess(student),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: c.withOpacity(.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.withOpacity(.25)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                has ? Icons.forum_rounded : Icons.add_comment_outlined,
                size: 13,
                color: c,
              ),
              const SizedBox(width: 4),
              Text(
                has ? 'Club ${st.replaceAll(RegExp(r'[^0-9]'), '')}' : 'Club',
                style: GoogleFonts.poppins(
                  color: c,
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String activeBatch = 'all'; // "all" | "none" | canonical batch label
  String _statusFilter =
      'all'; // all | present | late | absent  (tap the numbers)
  String _search = ''; // 🔍 student name
  Map<String, dynamic>? teacherAttendanceRecord;
  Map<String, dynamic>?
  batchSummary; // per-timing present / late / absent / other timing
  DateTime selectedDate = DateTime.now();
  Timer? _pollingTimer; // 🚀 Added background timer for auto-updates

  static const Color navy = Color(0xFF155A88);
  static const Color deepNavy = Color(0xFF0E466D);
  static const Color blue = Color(0xFF2C6F9F);
  static const Color teal = Color(0xFF28C2C2);
  static const Color yellow = Color(0xFFF7DF55);
  static const Color background = Color(0xFFE8F2F8);
  static const Color green = Color(0xFF20A879);
  static const Color red = Color(0xFFE45757);
  static const Color textSecondary = Color(0xFF6B8193);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this); // 🚀 Register lifecycle observer
    fetchTeacherAndClassroomAttendance();

    // 🚀 Auto-refresh attendance records every 10 seconds silently in the background
    _pollingTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      fetchTeacherAndClassroomAttendance(silent: true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this); // 🚀 Clean up observer
    _pollingTimer?.cancel();
    super.dispose();
  }

  // 🚀 Automatically re-fetches attendance records when returning to foreground
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      fetchTeacherAndClassroomAttendance();
    }
  }

  Future<void> fetchTeacherAndClassroomAttendance({bool silent = false}) async {
    if (!mounted) return;
    if (!silent) setState(() => isLoading = true);

    try {
      final String language =
          widget.teacherData['language']?.toString() ?? 'English';

      var rawStage =
          widget.teacherData['teacherStage'] ??
          widget.teacherData['stage'] ??
          widget.teacherData['assignedStage'] ??
          'stage1';

      final String stage = rawStage.toString().toLowerCase().replaceAll(
        RegExp(r'\s+'),
        '',
      );

      var rawSection =
          widget.teacherData['teacherSection'] ??
          widget.teacherData['section'] ??
          widget.teacherData['assignedSection'] ??
          'A';

      final String section = rawSection.toString().toUpperCase().trim();
      final String teacherMode =
          widget.teacherData['mode']?.toString().toLowerCase() ?? 'online';
      final String loggedInTeacherId =
          (widget.teacherData['_id'] ?? widget.teacherData['id'] ?? '')
              .toString();

      final String day = selectedDate.day.toString().padLeft(2, '0');
      final String month = selectedDate.month.toString().padLeft(2, '0');
      final String year = selectedDate.year.toString();
      final String dateStr = "$day-$month-$year";

      final querySection = (language.toLowerCase() == 'hindi')
          ? 'all'
          : section;

      final rosterRes = await http.get(
        Uri.parse(
          "${ApiEndpoints.baseUrl}/admin/trainer-roster?stage=$stage&language=$language&section=$querySection&mode=$teacherMode&date=$dateStr",
        ),
        headers: ApiHeaders.auth(),
      );

      final attendanceRes = await http.get(
        Uri.parse(
          "${ApiEndpoints.baseUrl}/admin/attendance?date=$dateStr&stage=$stage&language=$language&role=teacher",
        ),
        headers: ApiHeaders.auth(),
      );

      // Batch-wise summary (does not block the screen if it fails)
      _loadBatchSummary(dateStr, stage, language, querySection, teacherMode);

      if (rosterRes.statusCode == 200 && attendanceRes.statusCode == 200) {
        final decodedRoster = jsonDecode(rosterRes.body);
        List<dynamic> students = decodedRoster['students'] ?? [];
        List<dynamic> attendanceRecords = jsonDecode(attendanceRes.body);

        var myRecord = attendanceRecords.firstWhere(
          (att) => att['userId']?.toString() == loggedInTeacherId,
          orElse: () => null,
        );

        // FIRST time the class was started today (joinTime moves forward on every
        // minute sync, so it is NOT the start time)
        final String? teacherTime = myRecord == null
            ? null
            : _fmtTime(
                myRecord['joinedAt'] ??
                    myRecord['firstJoinAt'] ??
                    myRecord['markedAt'] ??
                    myRecord['joinTime'],
              );

        teacherAttendanceRecord = {
          "name": "${widget.teacherData['name'] ?? 'Trainer'} (You)",
          "status": myRecord != null
              ? (myRecord['status'] ?? "Present")
              : "Absent",
          "totalMinutes": myRecord != null
              ? (myRecord['totalMinutes'] ?? myRecord['totalMinutesSpent'] ?? 0)
              : 0,
          "markedAtTime": teacherTime,
          "inClassNow": myRecord != null && myRecord['inClassNow'] == true,
          "leftTime": myRecord == null ? null : _fmtTime(myRecord['leftAt']),
          "isGps": myRecord != null && myRecord['markedAt'] != null,
          "stage": (myRecord?['stage'] ?? stage).toString(),
        };

        List<Map<String, dynamic>> tempList = [];
        for (var student in students) {
          String? formattedTime;
          if (student['markedAt'] != null) {
            formattedTime = _fmtTime(student['markedAt']) ?? "Today";
          }

          tempList.add({
            "userId": (student['_id'] ?? student['id'] ?? '').toString(),
            "userName": student['name'] ?? "Unknown Student",
            "status": student['attendanceStatus'] ?? "Absent",
            "totalMinutes": student['totalMinutesSpent'] ?? 0,
            "markedAtTime": formattedTime,
            "batchTime": BatchSlots.labelOf(student['batchTime']),
            "practiced": student['practiced'] == true,
            "practiceRating": _toInt(student['practiceRating']),
            "inClassNow": student['inClassNow'] == true,
            "otherBatch": student['otherBatch'] == true,
            "joinedBatch": (student['joinedBatch'] ?? '').toString(),
          });
        }

        // Earliest batch first, students without a timing last
        tempList.sort((a, b) {
          final ba = BatchSlots.find(a['batchTime'])?.number ?? 99;
          final bb = BatchSlots.find(b['batchTime'])?.number ?? 99;
          if (ba != bb) return ba.compareTo(bb);
          return a['userName'].toString().compareTo(b['userName'].toString());
        });

        if (mounted) {
          setState(() {
            attendanceList = tempList;
            isLoading = false;
          });
        }
        _loadClubAccess();
      } else {
        if (mounted) setState(() => isLoading = false);
      }
    } catch (e) {
      debugPrint("Classroom Attendance Fetch Error: $e");
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _loadBatchSummary(
    String dateStr,
    String stage,
    String language,
    String section,
    String mode,
  ) async {
    try {
      final res = await http
          .get(
            Uri.parse(
              "${ApiEndpoints.baseUrl}/admin/batch-summary?date=$dateStr&stage=$stage&language=$language&section=$section&mode=$mode",
            ),
            headers: ApiHeaders.auth(),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic>) setState(() => batchSummary = data);
      }
    } catch (e) {
      debugPrint("Batch summary error: $e");
    }
  }

  Future<void> _handleTeacherGeoCheckIn() async {
    setState(() => isCheckingIn = true);

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        Get.snackbar(
          "GPS Disabled",
          "Please turn on location services.",
          backgroundColor: red,
          colorText: Colors.white,
          margin: const EdgeInsets.all(14),
          borderRadius: 14,
        );
        setState(() => isCheckingIn = false);
        return;
      }

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      double distance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        instituteLat,
        instituteLng,
      );

      if (distance > allowedRadius) {
        Get.snackbar(
          "Out of Range",
          "You are ${distance.toInt()}m away from the institute.",
          backgroundColor: red,
          colorText: Colors.white,
          margin: const EdgeInsets.all(14),
          borderRadius: 14,
        );
        setState(() => isCheckingIn = false);
        return;
      }

      final teacherId = widget.teacherData['_id'] ?? widget.teacherData['id'];

      final res = await http.post(
        Uri.parse("${ApiEndpoints.baseUrl}/user/mark-attendance"),
        headers: ApiHeaders.json(),
        body: jsonEncode({
          "userId": teacherId,
          "stage":
              widget.teacherData['stage'] ??
              widget.teacherData['teacherStage'] ??
              "Stage 1",
          "lat": position.latitude,
          "lng": position.longitude,
          "language": widget.teacherData['language'] ?? "English",
        }),
      );

      // 👔 managers have no attendance → the server saves nothing
      final bool noAttendance =
          res.statusCode == 200 &&
          (() {
            try {
              return jsonDecode(res.body)['noAttendance'] == true;
            } catch (_) {
              return false;
            }
          })();
      if (noAttendance) {
        Get.snackbar(
          "No attendance needed",
          "Managers don't mark attendance. Only trainers and students do.",
          backgroundColor: navy,
          colorText: Colors.white,
          margin: const EdgeInsets.all(14),
          borderRadius: 14,
        );
      } else if (res.statusCode == 200) {
        Get.snackbar(
          "Attendance Marked",
          "Your attendance was marked successfully.",
          backgroundColor: green,
          colorText: Colors.white,
          margin: const EdgeInsets.all(14),
          borderRadius: 14,
          icon: const Icon(Icons.check_circle_rounded, color: Colors.white),
        );
        fetchTeacherAndClassroomAttendance();
      } else {
        final data = jsonDecode(res.body);
        Get.snackbar(
          "Check-In Notice",
          data['message'] ?? "Check-in failed.",
          backgroundColor: yellow,
          colorText: deepNavy,
          margin: const EdgeInsets.all(14),
          borderRadius: 14,
        );
      }
    } catch (e) {
      Get.snackbar(
        "Check-In Error",
        "Unable to complete GPS check-in.",
        backgroundColor: red,
        colorText: Colors.white,
        margin: const EdgeInsets.all(14),
        borderRadius: 14,
      );
    } finally {
      if (mounted) setState(() => isCheckingIn = false);
    }
  }

  Future<void> _selectDate(BuildContext context) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: selectedDate.isAfter(today) ? today : selectedDate,
      firstDate: DateTime(2024),
      lastDate: today,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: navy,
              onPrimary: Colors.white,
              surface: Colors.white,
              onSurface: deepNavy,
            ),
            dialogTheme: const DialogThemeData(backgroundColor: Colors.white),
          ),
          child: child!,
        );
      },
    );

    if (picked != null && picked != selectedDate) {
      setState(
        () => selectedDate = DateTime(picked.year, picked.month, picked.day),
      );
      fetchTeacherAndClassroomAttendance();
    }
  }

  @override
  Widget build(BuildContext context) {
    final String stageName =
        (widget.teacherData['teacherStage'] ??
                widget.teacherData['stage'] ??
                'Stage 1')
            .toString()
            .toUpperCase();

    final String section =
        (widget.teacherData['teacherSection'] ??
                widget.teacherData['section'] ??
                'A')
            .toString()
            .toUpperCase();

    final String language =
        widget.teacherData['language']?.toString() ?? 'English';

    final String teacherMode = (widget.teacherData['mode'] ?? 'online')
        .toString()
        .toLowerCase();

    final String dateLabel = DateFormat('EEE, d MMM yyyy').format(selectedDate);

    final List<Map<String, dynamic>> visibleList = activeBatch == 'all'
        ? attendanceList
        : attendanceList
              .where(
                (s) =>
                    (s['batchTime'] ?? '') ==
                    (activeBatch == 'none' ? '' : activeBatch),
              )
              .toList();

    // 🔢 tap a number (Present / Late / Absent) + 🔍 search → the list below
    bool isLate(Map s) => s['status'] == 'Late' || s['status'] == 'Partial';
    final q = _search.trim().toLowerCase();
    final List<Map<String, dynamic>> shownList = visibleList.where((s) {
      if (_statusFilter == 'present' && s['status'] != 'Present') return false;
      if (_statusFilter == 'late' && !isLate(s)) return false;
      if (_statusFilter == 'absent' && s['status'] != 'Absent') return false;
      if (q.isNotEmpty &&
          !(s['userName'] ?? '').toString().toLowerCase().contains(q))
        return false;
      return true;
    }).toList();

    final int totalCount = visibleList.length;
    final int presentCount = visibleList
        .where((s) => s['status'] == 'Present')
        .length;
    final int lateCount = visibleList
        .where((s) => s['status'] == 'Late' || s['status'] == 'Partial')
        .length;
    final int absentCount = visibleList
        .where((s) => s['status'] == 'Absent')
        .length;
    final int practicedCount = visibleList
        .where((s) => s['practiced'] == true)
        .length;

    String trainerStatus =
        teacherAttendanceRecord?['status']?.toString() ?? "ABSENT";
    Color trainerStatusColor = _statusColor(trainerStatus);

    return Scaffold(
      backgroundColor: background,
      appBar: _buildAppBar(context, language, stageName, section),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final bool desktop = constraints.maxWidth >= 1000;
            final bool tablet =
                constraints.maxWidth >= 650 && constraints.maxWidth < 1000;

            final double horizontal = desktop
                ? 38
                : tablet
                ? 26
                : 16;

            return RefreshIndicator(
              color: teal,
              backgroundColor: Colors.white,
              onRefresh: fetchTeacherAndClassroomAttendance,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      horizontal,
                      18,
                      horizontal,
                      30,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1320),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 📅 slim date row (+ GPS button for offline)
                            _buildDateRow(dateLabel, teacherMode),
                            const SizedBox(height: 10),
                            if (teacherAttendanceRecord != null) ...[
                              _buildTrainerStatus(
                                trainerStatus,
                                trainerStatusColor,
                                teacherMode,
                                desktop,
                              ),
                              const SizedBox(height: 10),
                            ],
                            _buildBatchChips(),
                            const SizedBox(height: 10),
                            // 🔢 one card: Total • Present • Late • Absent (tap = filter) + practice
                            _buildCountsCard(
                              totalCount,
                              presentCount,
                              lateCount,
                              absentCount,
                              practicedCount,
                            ),
                            const SizedBox(height: 14),
                            _buildBatchSummary(),
                            const SizedBox(height: 16),
                            _buildListHeader(shownList.length),
                            const SizedBox(height: 10),
                            if (isLoading)
                              _buildLoading()
                            else if (shownList.isEmpty)
                              (visibleList.isEmpty
                                  ? _buildEmptyState()
                                  : _noMatch())
                            else if (desktop)
                              _buildDesktopStudents(shownList)
                            else
                              _buildMobileStudents(shownList),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    String language,
    String stage,
    String section,
  ) {
    return AppBar(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: navy,
      foregroundColor: Colors.white,
      automaticallyImplyLeading: true,
      toolbarHeight: 68,
      titleSpacing: 4,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Classroom Attendance',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.poppins(
              color: Colors.white,
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            [
              language,
              'Stage ${stage.replaceAll(RegExp(r'[^0-9]'), '')}',
              StreamNames.of(section),
            ].where((e) => e.trim().isNotEmpty).join(' • '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.poppins(
              color: Colors.white.withOpacity(.70),
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Choose date',
          onPressed: () => _selectDate(context),
          icon: const Icon(Icons.calendar_month_rounded, size: 21),
        ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: fetchTeacherAndClassroomAttendance,
          icon: const Icon(Icons.refresh_rounded, size: 22),
        ),
        const SizedBox(width: 6),
      ],
    );
  }

  // =====================================================================
  // 📅 slim date row — tap to change the day (offline: GPS button beside it)
  // =====================================================================
  Widget _buildDateRow(String dateLabel, String teacherMode) {
    final bool today = DateUtils.isSameDay(selectedDate, DateTime.now());
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _selectDate(context),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: navy.withOpacity(.10)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event_rounded, color: navy, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      today ? 'Today • $dateLabel' : dateLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(
                        color: deepNavy,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: navy,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (teacherMode == 'offline') ...[
          const SizedBox(width: 8),
          SizedBox(
            height: 44,
            child: ElevatedButton.icon(
              onPressed: isCheckingIn ? null : _handleTeacherGeoCheckIn,
              icon: isCheckingIn
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.location_on_rounded, size: 17),
              label: Text(
                isCheckingIn ? 'Checking…' : 'Check-in',
                style: GoogleFonts.poppins(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: teal,
                foregroundColor: Colors.white,
                disabledBackgroundColor: teal.withOpacity(.45),
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  // =====================================================================
  // 🔢 COUNTS — one card. Tap a number → the list shows only those students.
  // =====================================================================
  Widget _buildCountsCard(
    int total,
    int present,
    int late,
    int absent,
    int practiced,
  ) {
    Widget tile(String key, String label, int value, Color color) {
      final bool sel = _statusFilter == key;
      final Color txt = color == yellow ? const Color(0xFF9A7B00) : color;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(
            () => _statusFilter = (sel && key != 'all') ? 'all' : key,
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: sel
                  ? (color == yellow ? const Color(0xFFE5B800) : color)
                  : color.withOpacity(.09),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                Text(
                  '$value',
                  style: GoogleFonts.poppins(
                    color: sel ? Colors.white : txt,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    color: sel ? Colors.white.withOpacity(.9) : textSecondary,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final double progress = total == 0 ? 0 : practiced / total;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: navy.withOpacity(.08)),
        boxShadow: [
          BoxShadow(
            color: navy.withOpacity(.045),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              tile('all', 'Total', total, navy),
              const SizedBox(width: 6),
              tile('present', 'Present', present, teal),
              const SizedBox(width: 6),
              tile('late', 'Late', late, yellow),
              const SizedBox(width: 6),
              tile('absent', 'Absent', absent, red),
            ],
          ),
          const SizedBox(height: 11),
          // 🎤 speaking practice — one line
          Row(
            children: [
              const Icon(
                Icons.record_voice_over_rounded,
                color: teal,
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(
                'Practice',
                style: GoogleFonts.poppins(
                  color: deepNavy,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: const Color(0xFFE7EEF5),
                    valueColor: const AlwaysStoppedAnimation<Color>(teal),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '$practiced/$total',
                style: GoogleFonts.poppins(
                  color: teal,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // =====================================================================
  // 👥 "Students" + count + 🔍 search (find a student → give club access)
  // =====================================================================
  Widget _buildListHeader(int count) {
    String f = '';
    if (_statusFilter == 'present') f = 'Present';
    if (_statusFilter == 'late') f = 'Late';
    if (_statusFilter == 'absent') f = 'Absent';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'Students',
              style: GoogleFonts.poppins(
                color: deepNavy,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: navy.withOpacity(.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$count',
                style: GoogleFonts.poppins(
                  color: navy,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Spacer(),
            if (f.isNotEmpty)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _statusFilter = 'all'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: navy.withOpacity(.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        f,
                        style: GoogleFonts.poppins(
                          color: navy,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 3),
                      const Icon(Icons.close_rounded, size: 13, color: navy),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 44,
          child: TextField(
            onChanged: (v) => setState(() => _search = v),
            textInputAction: TextInputAction.search,
            style: GoogleFonts.poppins(fontSize: 13, color: deepNavy),
            decoration: InputDecoration(
              hintText: 'Search student → give club access',
              hintStyle: GoogleFonts.poppins(
                fontSize: 12,
                color: textSecondary,
              ),
              prefixIcon: const Icon(
                Icons.search_rounded,
                size: 20,
                color: textSecondary,
              ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: EdgeInsets.zero,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: navy.withOpacity(.12)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: navy, width: 1.2),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _noMatch() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 34),
    child: Center(
      child: Column(
        children: [
          Icon(Icons.search_off_rounded, size: 34, color: navy.withOpacity(.4)),
          const SizedBox(height: 8),
          Text(
            'No student found',
            style: GoogleFonts.poppins(
              color: deepNavy,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            'Check the name or clear the filter.',
            style: GoogleFonts.poppins(color: textSecondary, fontSize: 11),
          ),
        ],
      ),
    ),
  );

  Widget _buildTrainerStatus(
    String status,
    Color statusColor,
    String teacherMode,
    bool desktop,
  ) {
    final String? markedTime = teacherAttendanceRecord?['markedAtTime'];
    final int minutes = teacherAttendanceRecord?['totalMinutes'] ?? 0;
    String subtitle;

    final bool live = teacherAttendanceRecord?['inClassNow'] == true;
    final String? leftTime = teacherAttendanceRecord?['leftTime']?.toString();
    final String stageText = _stageLabel(teacherAttendanceRecord?['stage']);
    if (markedTime != null && teacherAttendanceRecord?['isGps'] == true) {
      subtitle = 'Checked in at $markedTime (GPS) • $stageText';
    } else if (markedTime != null) {
      subtitle =
          'Started class at $markedTime • $minutes mins in class • $stageText'
          '${live ? ' • 🔴 Live now' : (leftTime != null ? ' • Left $leftTime' : '')}';
    } else if (teacherMode == 'online') {
      subtitle = 'Start the live audio class to record your presence.';
    } else {
      subtitle = 'Complete GPS check-in to mark your attendance.';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [navy, blue],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: navy.withOpacity(.16),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: desktop ? 48 : 38,
            height: desktop ? 48 : 38,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(.12),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: Colors.white.withOpacity(.12)),
            ),
            child: Icon(
              status == 'Present'
                  ? Icons.check_circle_rounded
                  : status == 'Absent'
                  ? Icons.person_off_rounded
                  : Icons.schedule_rounded,
              color: statusColor == yellow ? yellow : statusColor,
              size: 21,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your attendance',
                  style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    color: Colors.white.withOpacity(.68),
                    fontSize: 10.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _statusBadge(status.toUpperCase(), statusColor, darkBackground: true),
        ],
      ),
    );
  }

  Widget _buildBatchChips() {
    int countFor(String key) {
      if (key == 'all') return attendanceList.length;
      final want = key == 'none' ? '' : key;
      return attendanceList.where((s) => (s['batchTime'] ?? '') == want).length;
    }

    final items = <(String, String)>[
      ('all', 'All timings'),
      ...BatchSlots.all.map((b) => (b.label, b.shortLabel)),
      ('none', 'No timing'),
    ];

    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 7),
        itemBuilder: (context, index) {
          final key = items[index].$1;
          final label = items[index].$2;
          final count = countFor(key);
          final selected = activeBatch == key;
          if (key == 'none' && count == 0 && !selected)
            return const SizedBox.shrink();

          return InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: () => setState(() => activeBatch = key),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: selected ? navy : Colors.white,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: selected ? navy : navy.withOpacity(.12),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 13,
                    color: selected ? yellow : navy,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: GoogleFonts.poppins(
                      color: selected ? Colors.white : deepNavy,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: GoogleFonts.poppins(
                      color: selected ? yellow : textSecondary,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // =====================================================================
  // ⏰ BATCH-WISE SUMMARY — every timing: total, on time, late, absent,
  // came from another timing, attended another timing (still counted)
  // =====================================================================
  Widget _buildBatchSummary() {
    final data = batchSummary;
    final List all = (data?['batches'] as List?) ?? [];
    final batches = all
        .whereType<Map>()
        .map((b) => Map<String, dynamic>.from(b))
        .where((b) {
          final c = Map<String, dynamic>.from(b['counts'] ?? {});
          return _toInt(c['total']) > 0 || _toInt(c['fromOther']) > 0;
        })
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.schedule_rounded, color: navy, size: 17),
            const SizedBox(width: 6),
            Text(
              'By timing',
              style: GoogleFonts.poppins(
                color: deepNavy,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            Text(
              'Tap for names',
              style: GoogleFonts.poppins(color: textSecondary, fontSize: 10),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (data == null)
          Container(
            height: 70,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: teal),
            ),
          )
        else if (batches.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              'No students with a timing in this class yet.',
              style: GoogleFonts.poppins(color: textSecondary, fontSize: 11),
            ),
          )
        else
          SizedBox(
            height: 104,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: batches.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) => _batchCard(batches[i]),
            ),
          ),
      ],
    );
  }

  Widget _batchCard(Map<String, dynamic> b) {
    final c = Map<String, dynamic>.from(b['counts'] ?? {});
    final label = BatchSlots.shortOf(b['batch'], fallback: 'No timing');
    final total = _toInt(c['total']);
    final attended = _toInt(c['attended']);
    final double progress = total == 0 ? 0 : attended / total;

    Widget pill(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: GoogleFonts.poppins(
          color: color == yellow ? const Color(0xFF9A7B00) : color,
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => _showBatchDetails(b),
      child: Container(
        width: 210,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: navy.withOpacity(.10)),
          boxShadow: [
            BoxShadow(
              color: navy.withOpacity(.05),
              blurRadius: 12,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(
                      color: deepNavy,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  '$attended/$total',
                  style: GoogleFonts.poppins(
                    color: teal,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: const Color(0xFFE7EEF5),
                valueColor: const AlwaysStoppedAnimation<Color>(teal),
              ),
            ),
            const SizedBox(height: 8),
            // one line: ✅ on time • ⏰ late • ❌ absent
            Row(
              children: [
                pill('✓ ${_toInt(c['present'])}', green),
                const SizedBox(width: 5),
                pill('⏰ ${_toInt(c['late']) + _toInt(c['partial'])}', yellow),
                const SizedBox(width: 5),
                pill('✕ ${_toInt(c['absent'])}', red),
              ],
            ),
            if (_toInt(c['fromOther']) > 0 || _toInt(c['elsewhere']) > 0) ...[
              const SizedBox(height: 5),
              Text(
                [
                  if (_toInt(c['fromOther']) > 0)
                    '+${_toInt(c['fromOther'])} from other timing',
                  if (_toInt(c['elsewhere']) > 0)
                    '${_toInt(c['elsewhere'])} joined other timing',
                ].join(' • '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.poppins(
                  color: blue,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showBatchDetails(Map<String, dynamic> b) {
    final label = BatchSlots.shortOf(b['batch'], fallback: 'No timing');
    List<Map<String, dynamic>> listOf(String key) => ((b[key] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final sections = <List<dynamic>>[
      ['On time', listOf('present'), green, Icons.check_circle_rounded],
      [
        'Late',
        [...listOf('late'), ...listOf('partial')],
        const Color(0xFFC78B00),
        Icons.schedule_rounded,
      ],
      ['Absent', listOf('absent'), red, Icons.cancel_rounded],
      [
        'Came from another timing',
        listOf('fromOther'),
        blue,
        Icons.login_rounded,
      ],
      [
        'Attended another timing (counted)',
        listOf('elsewhere'),
        navy,
        Icons.swap_horiz_rounded,
      ],
    ];

    Get.bottomSheet(
      Container(
        constraints: BoxConstraints(maxHeight: Get.height * .8),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD5E1EA),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '$label batch',
              style: GoogleFonts.poppins(
                color: deepNavy,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final sec in sections)
                    if ((sec[1] as List).isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 6),
                        child: Row(
                          children: [
                            Icon(
                              sec[3] as IconData,
                              size: 16,
                              color: sec[2] as Color,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${sec[0]} • ${(sec[1] as List).length}',
                              style: GoogleFonts.poppins(
                                color: sec[2] as Color,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (final p
                          in (sec[1] as List).cast<Map<String, dynamic>>())
                        _batchPersonRow(p, sec[0] as String),
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
      isScrollControlled: true,
    );
  }

  Widget _batchPersonRow(Map<String, dynamic> p, String group) {
    final name = (p['name'] ?? 'Student').toString();
    final mins = _toInt(p['minutes']);
    String detail;
    if (group.startsWith('Came from')) {
      detail =
          'Own timing ${BatchSlots.shortOf(p['ownBatch'], fallback: 'not set')}';
    } else if (group.startsWith('Attended another')) {
      detail =
          'Joined ${BatchSlots.shortOf(p['joinedBatch'], fallback: 'another timing')}';
    } else if (group == 'Absent') {
      detail = 'Not joined';
    } else {
      detail = '$mins mins';
    }
    if (!group.startsWith('Absent') && mins > 0 && !detail.contains('mins')) {
      detail = '$detail • $mins mins';
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          _studentAvatar(name, navy, radius: 15),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(
                color: deepNavy,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            detail,
            style: GoogleFonts.poppins(color: textSecondary, fontSize: 10.5),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopStudents(List<Map<String, dynamic>> students) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: navy.withOpacity(.10)),
        boxShadow: [
          BoxShadow(
            color: navy.withOpacity(.045),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: DataTable(
          headingRowHeight: 52,
          dataRowMinHeight: 70,
          dataRowMaxHeight: 78,
          horizontalMargin: 20,
          columnSpacing: 35,
          headingRowColor: const WidgetStatePropertyAll(Color(0xFFF2F7FA)),
          headingTextStyle: GoogleFonts.poppins(
            color: textSecondary,
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            letterSpacing: .5,
          ),
          dataTextStyle: GoogleFonts.poppins(color: deepNavy, fontSize: 11),
          columns: const [
            DataColumn(label: Text('STUDENT')),
            DataColumn(label: Text('TIMING')),
            DataColumn(label: Text('STATUS')),
            DataColumn(label: Text('TIME')),
            DataColumn(label: Text('ACTIVE')),
            DataColumn(label: Text('PRACTICE')),
            DataColumn(label: Text('CLUB')),
          ],
          rows: students.map((student) {
            final String name =
                student['userName']?.toString().trim().isNotEmpty == true
                ? student['userName'].toString()
                : 'Unknown Student';
            final String status = student['status']?.toString() ?? 'Absent';
            final String? time = student['markedAtTime']?.toString();
            final int mins = _toInt(student['totalMinutes']);
            final Color color = _statusColor(status);

            return DataRow(
              cells: [
                DataCell(
                  Row(
                    children: [
                      _studentAvatar(name, color),
                      const SizedBox(width: 11),
                      SizedBox(
                        width: 210,
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(
                            color: deepNavy,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                DataCell(
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        BatchSlots.shortOf(
                          student['batchTime'],
                          fallback: 'No timing',
                        ),
                        style: GoogleFonts.poppins(
                          color: navy,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (student['otherBatch'] == true)
                        Text(
                          'Joined ${BatchSlots.shortOf(student['joinedBatch'], fallback: 'another timing')}',
                          style: GoogleFonts.poppins(
                            color: const Color(0xFFC78B00),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                ),
                DataCell(_statusBadge(status.toUpperCase(), color)),
                DataCell(
                  Text(
                    time ?? 'Not joined',
                    style: GoogleFonts.poppins(
                      color: textSecondary,
                      fontSize: 10.5,
                    ),
                  ),
                ),
                DataCell(
                  Text(
                    '$mins mins',
                    style: GoogleFonts.poppins(
                      color: deepNavy,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                DataCell(
                  student['practiced'] == true
                      ? _statusBadge(
                          _toInt(student['practiceRating']) > 0
                              ? 'PRACTICED ★${_toInt(student['practiceRating'])}'
                              : 'PRACTICED',
                          teal,
                        )
                      : Text(
                          '—',
                          style: GoogleFonts.poppins(
                            color: textSecondary,
                            fontSize: 11,
                          ),
                        ),
                ),
                DataCell(_clubButton(student)),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildMobileStudents(List<Map<String, dynamic>> students) {
    return Column(
      children: students.map((student) {
        final String name =
            student['userName']?.toString().trim().isNotEmpty == true
            ? student['userName'].toString()
            : 'Unknown Student';
        final String status = student['status']?.toString() ?? 'Absent';
        final String? time = student['markedAtTime']?.toString();
        final int mins = _toInt(student['totalMinutes']);
        final Color color = _statusColor(status);

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withOpacity(.18)),
            boxShadow: [
              BoxShadow(
                color: navy.withOpacity(.045),
                blurRadius: 12,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              _studentAvatar(name, color, radius: 19),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(
                        color: deepNavy,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    // ⏰ every detail fully visible (wraps to the next line, never "…")
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: [
                        _miniInfo(
                          Icons.schedule_rounded,
                          BatchSlots.shortOf(
                            student['batchTime'],
                            fallback: 'No timing',
                          ),
                          navy,
                        ),
                        if (time != null) ...[
                          _miniInfo(
                            Icons.login_rounded,
                            'Joined $time',
                            const Color(0xFF16A66A),
                          ),
                          _miniInfo(Icons.timer_outlined, '$mins mins', navy),
                        ] else
                          _miniInfo(
                            Icons.hourglass_empty_rounded,
                            'Not joined yet',
                            textSecondary,
                          ),
                        if (student['practiced'] == true)
                          _miniInfo(
                            Icons.mic_rounded,
                            'Practiced${_toInt(student['practiceRating']) > 0 ? ' ★${_toInt(student['practiceRating'])}' : ''}',
                            const Color(0xFF7A5AF8),
                          ),
                        if (student['otherBatch'] == true)
                          _miniInfo(
                            Icons.swap_horiz_rounded,
                            'Joined ${BatchSlots.shortOf(student['joinedBatch'], fallback: 'another timing')}',
                            const Color(0xFFD97706),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _statusBadge(status.toUpperCase(), color),
                  const SizedBox(height: 6),
                  _clubButton(student),
                ],
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  /// small "⏰ 5:30 – 7:00 AM" pill — text is never cut
  Widget _miniInfo(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              softWrap: true,
              style: GoogleFonts.poppins(
                color: deepNavy,
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _studentAvatar(String name, Color color, {double radius = 19}) {
    final String initial = name.trim().isNotEmpty
        ? name.trim()[0].toUpperCase()
        : 'S';
    return CircleAvatar(
      radius: radius,
      backgroundColor: color.withOpacity(.12),
      child: Text(
        initial,
        style: GoogleFonts.poppins(
          color: color,
          fontSize: radius * .62,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _statusBadge(
    String label,
    Color color, {
    bool darkBackground = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: darkBackground ? color.withOpacity(.18) : color.withOpacity(.10),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: darkBackground
              ? color.withOpacity(.45)
              : color.withOpacity(.18),
        ),
      ),
      child: Text(
        label,
        style: GoogleFonts.poppins(
          color: darkBackground ? Colors.white : color,
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: .2,
        ),
      ),
    );
  }

  Widget _buildLoading() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(45),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Center(
        child: CircularProgressIndicator(color: teal, strokeWidth: 2.5),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 55),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: navy.withOpacity(.08)),
      ),
      child: Column(
        children: [
          Container(
            width: 70,
            height: 70,
            decoration: BoxDecoration(
              color: teal.withOpacity(.10),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.groups_outlined, color: teal, size: 32),
          ),
          const SizedBox(height: 15),
          Text(
            'No students enrolled',
            style: GoogleFonts.poppins(
              color: deepNavy,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'There are no students assigned to this classroom for the selected date.',
            textAlign: TextAlign.center,
            style: GoogleFonts.poppins(
              color: textSecondary,
              fontSize: 10.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Color _statusColor(String status) {
    switch (status.toLowerCase()) {
      case 'present':
        return teal;
      case 'late':
      case 'partial':
        return yellow;
      case 'absent':
      default:
        return red;
    }
  }

  String? _fmtTime(dynamic iso) {
    if (iso == null) return null;
    try {
      return DateFormat(
        'hh:mm a',
      ).format(DateTime.parse(iso.toString()).toLocal());
    } catch (_) {
      return null;
    }
  }

  String _stageLabel(dynamic stage) {
    final m = RegExp(r'(\d)').firstMatch((stage ?? '').toString());
    return m != null ? 'Stage ${m.group(1)}' : (stage ?? '').toString();
  }

  int _toInt(dynamic value) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '0') ?? 0;
  }
}
