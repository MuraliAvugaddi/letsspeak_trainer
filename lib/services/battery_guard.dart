// =========================================================================
// 🔋 BATTERY GUARD — "the app closes by itself in the middle of class"
//
// Vivo, iQOO, Oppo, Realme, Xiaomi … close apps in the background to save
// battery, even during a live class. Before the trainer starts a class we
// check once: is this app allowed to run without battery limits?
//   • yes → nothing happens
//   • no  → a short explanation + "Allow" opens Android's "Don't optimise" popup
// Asked at most once a day (never blocks the class).
// =========================================================================
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_fonts/google_fonts.dart';

class BatteryGuard {
  static const MethodChannel _ch = MethodChannel('letsspeak/class_service');
  static const _key = 'battery_guard_asked_day';

  static Future<bool> _ok() async {
    try {
      return await _ch.invokeMethod<bool>('batteryOk') ?? true;
    } catch (_) {
      return true; // old native code → don't bother the trainer
    }
  }

  /// Call before starting a class. Never throws, never blocks for long.
  static Future<void> check() async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (await _ok()) return;
    final box = GetStorage();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (box.read(_key) == today) return;
    await box.write(_key, today);

    final brand = await _brandHint();
    await Get.dialog(
      AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Row(children: [
          const Icon(Icons.battery_alert_rounded, color: Color(0xFFE59E1B)),
          const SizedBox(width: 8),
          Expanded(child: Text('Keep the class running', style: GoogleFonts.poppins(fontWeight: FontWeight.w800, fontSize: 16))),
        ]),
        content: Text(
          'Your phone may close the app to save battery — then the class stops for your students.\n\n'
          'Tap "Allow" and choose "Allow" / "Don\'t optimise".$brand',
          style: GoogleFonts.poppins(fontSize: 13, height: 1.45),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('Later', style: GoogleFonts.poppins(fontWeight: FontWeight.w600))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF155A88),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () async {
              Get.back();
              try {
                await _ch.invokeMethod('askBattery');
              } catch (_) {}
            },
            child: Text('Allow', style: GoogleFonts.poppins(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      barrierDismissible: true,
    );
  }

  /// extra tip for phones that also have their own "background" switch
  static Future<String> _brandHint() async {
    try {
      final b = (await const MethodChannel('letsspeak/class_service').invokeMethod<String>('brand') ?? '').toLowerCase();
      if (b.contains('vivo') || b.contains('iqoo')) {
        return '\n\nVivo: also open Settings → Battery → Background power consumption → Let\'s Speak Trainer → Allow.';
      }
      if (b.contains('oppo') || b.contains('realme') || b.contains('oneplus')) {
        return '\n\nOppo / Realme: also open App info → Battery usage → Allow background activity.';
      }
      if (b.contains('xiaomi') || b.contains('redmi') || b.contains('poco')) {
        return '\n\nXiaomi: also open App info → Battery saver → No restrictions, and turn on Autostart.';
      }
    } catch (_) {}
    return '';
  }
}
