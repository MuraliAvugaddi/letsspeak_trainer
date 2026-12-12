import 'dart:convert';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:get/get.dart';
import 'package:letsspeak_trainer/screens/chat/stage_chat.dart'; // 💬
import 'package:letsspeak_trainer/Api/Apiend_points.dart';
import 'package:letsspeak_trainer/services/trainer_alerts.dart';
import 'package:letsspeak_trainer/services/trainer_requests.dart';

/// 🔔 Phone notifications for trainers ("👋 New student: Venkat").
///
///   main():                      await PushService.init();
///   after login (navigation):    PushService.register();
///   logout:                      await PushService.unregister();
///
/// Needs android/app/google-services.json for com.speakwithsurendratrainer.app
/// (Firebase console → same project as the student app → Add Android app).
/// Without it the app still works — only phone notifications are off.
class PushService {
  static bool _ready = false;
  static String? _sentToken;

  // 🔔 phone notifications (sound + pop-up). Same channel id as the server
  // (utils/push.js → channelId "letsspeak_alerts") and the student app.
  static final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'letsspeak_alerts',
    "Let's Speak alerts",
    description: 'New students, class changes and student messages',
    importance: Importance.high, // sound + pop-up on top of the screen
  );

  static Future<void> _initLocal() async {
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      // tapped a notification shown while the app was open → same as a push tap
      onDidReceiveNotificationResponse: (r) {
        try {
          final data = jsonDecode(r.payload ?? '{}');
          if (data is Map) _openFromData(Map<String, dynamic>.from(data));
        } catch (_) {}
      },
    );
    await _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_channel);
  }

  /// app OPEN → Android does not show it by itself → show a real notification (with sound)
  static void _showNow(RemoteMessage m) {
    final n = m.notification;
    if (n == null || !Platform.isAndroid) return;
    _local.show(
      id: m.hashCode & 0x7fffffff,
      title: n.title,
      body: n.body,
      payload: jsonEncode(m.data),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          styleInformation: BigTextStyleInformation(n.body ?? ''),
        ),
      ),
    );
  }

  static Future<void> init() async {
    if (kIsWeb || _ready) return;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      try {
        await _initLocal();
      } catch (e) {
        debugPrint('🔕 local notifications: $e');
      }
      final fm = FirebaseMessaging.instance;
      await fm.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      FirebaseMessaging.onMessage.listen((m) {
        // 🔔 new student · class assigned · student message → sound + notification
        //    (the live pop-ups inside the app still show too)
        _showNow(m);
        if (m.data['type'] == 'chat') {
          StageChat.changed(); // 💬 student wrote / manager replied
        } else if (m.data['type'] == 'class_request') {
          TrainerRequests.load(); // 🙋 student request / reply
        } else {
          TrainerAlerts.load();
        }
      });
      // tapped the notification → open the inbox (request chat or "New students")
      FirebaseMessaging.onMessageOpenedApp.listen(_openFrom);
      final first = await fm.getInitialMessage();
      if (first != null) _openFrom(first);
      fm.onTokenRefresh.listen((t) => _send(t));
      _ready = true;
    } catch (e) {
      debugPrint('🔕 Trainer push is off (google-services.json missing?): $e');
    }
  }

  static void _openFrom(RemoteMessage m) => _openFromData(m.data);

  static void _openFromData(Map<String, dynamic> data) {
    // 💬 tapped a chat notification → open that chat
    if (data['type'] == 'chat') {
      StageChat.changed();
      final id = '${data['id'] ?? ''}';
      if (id.isNotEmpty) {
        Future.delayed(const Duration(milliseconds: 600), () {
          Get.to(() => StageChatScreen(id: id, side: ChatSide.teacher));
        });
      }
      return;
    }
    if (data['type'] == 'class_request') {
      TrainerRequests.load();
      TrainerRequests.openId.value = '${data['id'] ?? ''}';
      TrainerAlerts.openTab.value =
          TrainerAlerts.openTab.value + 1; // → inbox tab
      return;
    }
    _openAlerts();
  }

  static void _openAlerts() {
    TrainerAlerts.load();
    TrainerAlerts.openTab.value = TrainerAlerts.openTab.value + 1;
  }

  /// Ask permission once and give this phone to the server. Safe to call often.
  static Future<void> register() async {
    if (kIsWeb || !_ready) return;
    try {
      final login = (GetStorage().read('token') ?? '').toString();
      if (login.isEmpty) return;
      final fm = FirebaseMessaging.instance;
      final perm = await fm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (perm.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('🔕 Trainer turned notifications off in phone settings');
        return;
      }
      if (Platform.isIOS) {
        for (var i = 0; i < 5 && await fm.getAPNSToken() == null; i++) {
          await Future.delayed(const Duration(seconds: 2));
        }
      }
      final t = await fm.getToken();
      if (t != null) await _send(t);
    } catch (e) {
      debugPrint('Trainer push register error: $e');
    }
  }

  static Future<void> _send(String fcmToken) async {
    final login = (GetStorage().read('token') ?? '').toString();
    if (login.isEmpty || fcmToken == _sentToken) return;
    final res = await http
        .post(
          Uri.parse('${ApiEndpoints.baseUrl}/user/push-token'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $login',
          },
          body: jsonEncode({'token': fcmToken}),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode == 200) _sentToken = fcmToken;
  }

  /// Logout: stop notifications for this account on this phone.
  static Future<void> unregister() async {
    TrainerAlerts.stop();
    if (kIsWeb || !_ready) return;
    try {
      final login = (GetStorage().read('token') ?? '').toString();
      final t = await FirebaseMessaging.instance.getToken();
      if (login.isNotEmpty && t != null) {
        await http
            .delete(
              Uri.parse('${ApiEndpoints.baseUrl}/user/push-token'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $login',
              },
              body: jsonEncode({'token': t}),
            )
            .timeout(const Duration(seconds: 8));
      }
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
    _sentToken = null;
  }
}
