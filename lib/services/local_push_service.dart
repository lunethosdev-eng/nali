import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:nali/services/wrapped_schedule_service.dart';

/// Notificaciones OS locales (countdown Wrapped). No requiere FCM server.
/// Si más adelante conectas Firebase, puedes reenviar el mismo payload por FCM.
class LocalPushService {
  LocalPushService._();
  static final instance = LocalPushService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> init() async {
    if (kIsWeb || _ready) return;
    try {
      tzdata.initializeTimeZones();
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const ios = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      await _plugin.initialize(
        const InitializationSettings(android: android, iOS: ios),
      );
      if (Platform.isAndroid) {
        await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(const AndroidNotificationChannel(
              'nali_calls',
              'Llamadas',
              description: 'Notificaciones de llamadas y videollamadas privadas',
              importance: Importance.max,
              playSound: true,
              enableVibration: true,
            ));
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
      _ready = true;
      await scheduleWrappedCountdown();
    } catch (e) {
      debugPrint('LocalPushService.init: $e');
    }
  }

  Future<void> scheduleWrappedCountdown() async {
    if (!_ready) return;
    final ws = WrappedScheduleService.instance;
    final year = ws.seasonYear;
    // Cancel previous
    await _plugin.cancel(91001);
    await _plugin.cancel(91002);
    await _plugin.cancel(91003);

    final unlock = DateTime(year, 12, 1, 9, 0);
    final now = DateTime.now();
    if (now.isAfter(unlock.add(const Duration(days: 1)))) return;

    Future<void> at(int id, DateTime when, String body) async {
      if (when.isBefore(now)) return;
      await _plugin.zonedSchedule(
        id,
        'Nali Wrapped',
        body,
        tz.TZDateTime.from(when, tz.local),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'nali_wrapped',
            'Nali Wrapped',
            channelDescription: 'Countdown y unlock del Wrapped anual',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }

    await at(91001, unlock.subtract(const Duration(days: 7)),
        'Faltan 7 días para tu Nali Wrapped $year.');
    await at(91002, unlock.subtract(const Duration(days: 1)),
        'Mañana se desbloquea tu Nali Wrapped $year.');
    await at(91003, unlock, 'Tu Nali Wrapped $year ya está listo. Ábrelo.');
  }

  Future<void> scheduleCallReminder({required String callerName, Duration after = const Duration(minutes: 10)}) async {
    if (!_ready) await init();
    if (!_ready) return;
    const id = 92001;
    await _plugin.cancel(id);
    await _plugin.zonedSchedule(
      id,
      'Llamada pendiente',
      'Recuerda devolver la llamada a $callerName.',
      tz.TZDateTime.from(DateTime.now().add(after), tz.local),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'nali_calls',
          'Llamadas',
          channelDescription: 'Recordatorios de llamadas',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  Future<void> showNow({required String title, required String body}) async {
    if (!_ready) await init();
    if (!_ready) return;
    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch % 100000,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'nali_general',
          'Nali',
          importance: Importance.defaultImportance,
        ),
        iOS: DarwinNotificationDetails(),
      ),
    );
  }
}
