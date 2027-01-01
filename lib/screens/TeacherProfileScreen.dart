import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // status-bar icon colour
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:letsspeak_trainer/screens/TeacherLoginScreen.dart';
import 'package:letsspeak_trainer/screens/teacher_attdance.dart';
import 'package:letsspeak_trainer/services/push_service.dart';
import 'package:letsspeak_trainer/Api/stream_names.dart'; // 🧩 A → Stream E1
import 'package:letsspeak_trainer/screens/tech_support.dart'; // 🛠 call / WhatsApp tech support
import 'package:letsspeak_trainer/screens/TrainerPermissionsScreen.dart'; // 🕐 permissions + 🌴 leaves

// =====================================================================
// 👤 MY PROFILE (trainer) — compact:
//   [ blue card: avatar • name • phone • role / active ]
//   [ My class: Language | Stage | Stream | Mode  (one card, 2×2 small) ]
//   [ 📋 My attendance                               > ]
//   [ 🛠 Help (tech support) ]
//   [ Sign out ]
// =====================================================================
class TeacherProfileScreen extends StatelessWidget {
  final Map<String, dynamic> teacherData;

  const TeacherProfileScreen({super.key, required this.teacherData});

  // ============================================================
  // LETSSPEAK BRAND COLORS
  // ============================================================
  static const Color navy = Color(0xFF155A88);
  static const Color deepNavy = Color(0xFF0E466D);
  static const Color blue = Color(0xFF2C6F9F);
  static const Color teal = Color(0xFF28C2C2);
  static const Color yellow = Color(0xFFF7DF55);
  static const Color amber = Color(0xFFD5A800);
  static const Color periwinkle = Color(0xFF7CA4D8);
  static const Color background = Color(0xFFE8F2F8);
  static const Color white = Colors.white;
  static const Color errorRed = Color(0xFFE45757);

  /// "stage1" / "STAGE 1" → "Stage 1"
  static String _niceStage(String s) {
    final n = s.replaceAll(RegExp(r'[^0-9]'), '');
    return n.isEmpty ? s : 'Stage $n';
  }

  static String _cap(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1).toLowerCase()}';

  @override
  Widget build(BuildContext context) {
    final box = GetStorage();
    final String name = (teacherData['name'] ?? 'Trainer').toString();
    final String phone = (teacherData['phone'] ?? 'No phone number').toString();
    final String role = _cap((teacherData['role'] ?? 'Trainer').toString());
    final String mode = _cap((teacherData['mode'] ?? 'Online').toString());
    final String language = (teacherData['language'] ?? 'English').toString();
    final String stage = _niceStage(
      (teacherData['stage'] ?? teacherData['teacherStage'] ?? 'Stage 1')
          .toString(),
    );
    final String section =
        (teacherData['section'] ?? teacherData['teacherSection'] ?? 'A')
            .toString();
    final String stream = StreamNames.of(section).isEmpty
        ? section
        : StreamNames.of(section);

    final info = [
      _InfoData('Language', language, Icons.translate_rounded, teal),
      _InfoData('Stage', stage, Icons.layers_rounded, navy),
      _InfoData('Stream', stream, Icons.groups_rounded, amber),
      _InfoData(
        'Mode',
        mode,
        mode.toLowerCase() == 'offline'
            ? Icons.location_on_rounded
            : Icons.wifi_rounded,
        blue,
      ),
    ];

    return Scaffold(
      backgroundColor: background,
      appBar: _buildAppBar(),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final bool isDesktop = constraints.maxWidth >= 1000;
            return SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                isDesktop ? 40 : 16,
                14,
                isDesktop ? 40 : 16,
                24,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: isDesktop
                      ? Column(
                          children: [
                            _buildProfileHeader(name, phone, role),
                            const SizedBox(height: 16),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(flex: 3, child: _buildClassCard(info)),
                                const SizedBox(width: 16),
                                Expanded(
                                  flex: 2,
                                  child: Column(
                                    children: [
                                      _buildAttendanceRow(),
                                      const SizedBox(height: 12),
                                      _buildPermissionsRow(),
                                      const SizedBox(height: 12),
                                      const TechSupportCard(),
                                      const SizedBox(height: 12),
                                      _buildLogoutButton(box),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildProfileHeader(name, phone, role),
                            const SizedBox(height: 12),
                            _buildClassCard(info),
                            const SizedBox(height: 12),
                            _buildAttendanceRow(),
                            const SizedBox(height: 12),
                            _buildPermissionsRow(),
                            const SizedBox(height: 16),
                            _label('Help'),
                            const SizedBox(height: 8),
                            const TechSupportCard(),
                            const SizedBox(height: 18),
                            _buildLogoutButton(box),
                          ],
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ============================================================
  // APP BAR — blue (logo colours), same as the home screen
  // ============================================================
  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: navy,
      surfaceTintColor: Colors.transparent,
      flexibleSpace: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [deepNavy, navy, blue],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
      ),
      systemOverlayStyle: SystemUiOverlayStyle.light,
      automaticallyImplyLeading: false,
      titleSpacing: 16,
      title: Text(
        'My Profile',
        style: GoogleFonts.poppins(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Text(
      t,
      style: GoogleFonts.poppins(
        color: deepNavy,
        fontSize: 13.5,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  // ============================================================
  // PROFILE HEADER — compact
  // ============================================================
  Widget _buildProfileHeader(String name, String phone, String role) {
    final String initial = name.trim().isNotEmpty
        ? name.trim()[0].toUpperCase()
        : 'T';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [navy, blue],
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: navy.withValues(alpha: 0.16),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -40,
            top: -55,
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                color: teal.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Row(
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.13),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: yellow.withValues(alpha: 0.75),
                    width: 2,
                  ),
                ),
                child: Center(
                  child: Text(
                    initial,
                    style: GoogleFonts.poppins(
                      color: yellow,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Row(
                      children: [
                        Icon(
                          Icons.phone_rounded,
                          size: 12,
                          color: Colors.white.withValues(alpha: 0.7),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            phone,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.poppins(
                              color: Colors.white.withValues(alpha: 0.75),
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _buildHeaderBadge(role, Icons.school_rounded, yellow),
                        _buildHeaderBadge(
                          'Active',
                          Icons.check_circle_rounded,
                          teal,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderBadge(String text, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 12),
          const SizedBox(width: 4),
          Text(
            text,
            style: GoogleFonts.poppins(
              color: Colors.white,
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // MY CLASS — one white card, 4 small items (2 × 2)
  // ============================================================
  Widget _buildClassCard(List<_InfoData> items) {
    Widget cell(_InfoData it) => Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: it.color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(it.icon, color: it.color, size: 18),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                it.label,
                style: GoogleFonts.poppins(
                  color: navy.withValues(alpha: 0.5),
                  fontSize: 9.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                it.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.poppins(
                  color: deepNavy,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: navy.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: navy.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'My class',
            style: GoogleFonts.poppins(
              color: deepNavy,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: cell(items[0])),
              const SizedBox(width: 10),
              Expanded(child: cell(items[1])),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: navy.withValues(alpha: 0.07)),
          ),
          Row(
            children: [
              Expanded(child: cell(items[2])),
              const SizedBox(width: 10),
              Expanded(child: cell(items[3])),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // MY ATTENDANCE — one tappable row (was a big card)
  // ============================================================
  Widget _buildAttendanceRow() {
    return Material(
      color: white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () =>
            Get.to(() => TeacherAttendanceScreen(teacherData: teacherData)),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: teal.withValues(alpha: 0.28)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: teal.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.fact_check_rounded,
                  color: teal,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Stage attendance',
                      style: GoogleFonts.poppins(
                        color: deepNavy,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'See attendance records of your stage',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(
                        color: navy.withValues(alpha: 0.55),
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: teal.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.arrow_forward_rounded,
                  color: teal,
                  size: 17,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 🕐 ask for permission (a few hours out) + see my leaves this month
  Widget _buildPermissionsRow() {
    const c = Color(0xFF7A5AF8);
    return Material(
      color: white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => Get.to(() => const TrainerPermissionsScreen()),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.withValues(alpha: 0.28)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.more_time_rounded, color: c, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Permissions & leaves',
                      style: GoogleFonts.poppins(color: deepNavy, fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Ask for permission • my hours and leaves',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(color: navy.withValues(alpha: 0.55), fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: c.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: const Icon(Icons.arrow_forward_rounded, color: c, size: 17),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // LOGOUT BUTTON
  // ============================================================
  Widget _buildLogoutButton(GetStorage box) {
    return SizedBox(
      width: double.infinity,
      height: 46,
      child: OutlinedButton.icon(
        onPressed: () => _showLogoutDialog(box),
        icon: const Icon(Icons.logout_rounded, size: 18, color: errorRed),
        label: Text(
          'Sign Out',
          style: GoogleFonts.poppins(
            color: errorRed,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: errorRed,
          backgroundColor: Colors.white,
          side: BorderSide(color: errorRed.withValues(alpha: 0.30)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // LOGOUT DIALOG
  // ============================================================

  void _showLogoutDialog(GetStorage box) {
    Get.dialog(
      Dialog(
        backgroundColor: Colors.transparent,

        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),

          padding: const EdgeInsets.all(24),

          decoration: BoxDecoration(
            color: white,

            borderRadius: BorderRadius.circular(24),

            boxShadow: [
              BoxShadow(
                color: navy.withValues(alpha: 0.18),
                blurRadius: 30,
                offset: const Offset(0, 12),
              ),
            ],
          ),

          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 58,
                height: 58,

                decoration: BoxDecoration(
                  color: errorRed.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),

                child: const Icon(
                  Icons.logout_rounded,
                  color: errorRed,
                  size: 26,
                ),
              ),

              const SizedBox(height: 16),

              Text(
                'Sign out?',
                style: GoogleFonts.poppins(
                  color: deepNavy,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 7),

              Text(
                'Are you sure you want to sign out of your trainer account?',
                textAlign: TextAlign.center,

                style: GoogleFonts.poppins(
                  color: navy.withValues(alpha: 0.58),
                  fontSize: 11.5,
                  height: 1.5,
                ),
              ),

              const SizedBox(height: 22),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Get.back(),

                      style: OutlinedButton.styleFrom(
                        foregroundColor: navy,
                        side: BorderSide(color: navy.withValues(alpha: 0.18)),

                        minimumSize: const Size(0, 45),

                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),

                      child: Text(
                        'Cancel',
                        style: GoogleFonts.poppins(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 10),

                  Expanded(
                    child: ElevatedButton(
                      onPressed: () async {
                        await PushService.unregister(); // 🔕 stop notifications on this phone
                        box.erase();

                        Get.offAll(() => const TeacherLoginScreen());

                        Get.snackbar(
                          'Signed Out',
                          'You have been securely logged out.',
                          backgroundColor: teal,
                          colorText: Colors.white,
                          margin: const EdgeInsets.all(12),
                          borderRadius: 12,
                        );
                      },

                      style: ElevatedButton.styleFrom(
                        backgroundColor: errorRed,
                        foregroundColor: Colors.white,
                        elevation: 0,

                        minimumSize: const Size(0, 45),

                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),

                      child: Text(
                        'Sign Out',
                        style: GoogleFonts.poppins(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ================================================================
// INFO DATA
// ================================================================
class _InfoData {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _InfoData(this.label, this.value, this.icon, this.color);
}
