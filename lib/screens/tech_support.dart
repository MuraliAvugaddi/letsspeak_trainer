import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

// =====================================================================
// 🛠 TECHNICAL SUPPORT — a student cannot join / hear / log in? Call or
// WhatsApp the tech person directly from the trainer app.
//   • Profile screen → "Technical support" card
//   • Home (top bar)  → 🎧 headset button
//   • Login screen    → "Can't log in? Technical support"
// Change the number here once — every place uses it.
// =====================================================================
class TechSupport {
  static const String name = 'Venkat (Tech support)';
  static const String phone = '9398315945'; // 📞 10 digits, India
  static const String shown = '+91 93983 15945';

  static const Color _navy = Color(0xFF155A88);
  static const Color _green = Color(0xFF16A34A);
  static const Color _whatsapp = Color(0xFF25D366);
  static const Color _text = Color(0xFF123B57);
  static const Color _muted = Color(0xFF6B7785);

  static String _trainerName() {
    try {
      final data = GetStorage().read('teacher_profile');
      if (data is Map && '${data['name'] ?? ''}'.trim().isNotEmpty) {
        return '${data['name']}'.trim();
      }
    } catch (_) {}
    return '';
  }

  static Future<void> call() async {
    final ok = await launchUrl(Uri(scheme: 'tel', path: '+91$phone'));
    if (!ok) _failed('Could not open the phone app. Number: $shown');
  }

  /// WhatsApp with a ready message: "Hi, I am trainer Ramesh. Student issue: "
  static Future<void> whatsapp({String about = ''}) async {
    final who = _trainerName();
    final msg = [
      'Hi, I am trainer${who.isEmpty ? '' : ' $who'} (Let\'s Speak).',
      if (about.isNotEmpty) about,
      'Problem: ',
    ].join('\n');
    final uri = Uri.parse('https://wa.me/91$phone?text=${Uri.encodeComponent(msg)}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) _failed('Could not open WhatsApp. Number: $shown');
  }

  static void _failed(String text) {
    Get.snackbar(
      'Technical support',
      text,
      snackPosition: SnackPosition.BOTTOM,
      margin: const EdgeInsets.all(14),
      backgroundColor: _navy,
      colorText: Colors.white,
    );
  }

  /// bottom sheet: what to send + Call / WhatsApp
  static void showSheet() {
    Get.bottomSheet(
      SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD5DEE6),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _navy.withOpacity(.10),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(Icons.support_agent_rounded, color: _navy, size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Technical support',
                          style: GoogleFonts.poppins(color: _text, fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '$name • $shown',
                          style: GoogleFonts.poppins(color: _muted, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F8FB),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  'A student cannot join, hear, log in or open material? Send:\n'
                  '1. Student name + phone number\n'
                  '2. Stage and stream (e.g. Stage 3 • E1)\n'
                  '3. What happens (a screenshot helps)',
                  style: GoogleFonts.poppins(color: _text, fontSize: 12, height: 1.55),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Get.back();
                        call();
                      },
                      icon: const Icon(Icons.call_rounded, size: 18),
                      label: Text('Call', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _green,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Get.back();
                        whatsapp();
                      },
                      icon: const Icon(Icons.chat_rounded, size: 18),
                      label: Text('WhatsApp', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _whatsapp,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      isScrollControlled: true,
    );
  }
}

/// 🛠 card for the Profile screen
class TechSupportCard extends StatelessWidget {
  const TechSupportCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: TechSupport.showSheet,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFDCE8F0)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFF0E466D), TechSupport._navy]),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(Icons.support_agent_rounded, color: Colors.white, size: 23),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Technical support',
                      style: GoogleFonts.poppins(color: TechSupport._text, fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'Student cannot join or hear? ${TechSupport.shown}',
                      maxLines: 2,
                      style: GoogleFonts.poppins(color: TechSupport._muted, fontSize: 11),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Call',
                onPressed: TechSupport.call,
                icon: const Icon(Icons.call_rounded, color: TechSupport._green),
              ),
              IconButton(
                tooltip: 'WhatsApp',
                onPressed: () => TechSupport.whatsapp(),
                icon: const Icon(Icons.chat_rounded, color: TechSupport._whatsapp),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
