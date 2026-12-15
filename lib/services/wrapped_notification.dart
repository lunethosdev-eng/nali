import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/local_push_service.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/wrapped_schedule_service.dart';

class WrappedNotification {
  static const _kLast = 'nali_wrapped_countdown_notified_day';

  static Future<void> maybeNotifyCountdown() async {
    final ws = WrappedScheduleService.instance;
    if (!ws.isCountdownPeriod && !ws.isWrappedAvailable) {
      // Asegura schedule anual de OS pushes
      try {
        await LocalPushService.instance.scheduleWrappedCountdown();
      } catch (_) {}
      return;
    }
    final days = ws.daysUntilUnlock;
    if (ws.isWrappedAvailable) {
      final p = await SharedPreferences.getInstance();
      if (p.getBool('nali_wrapped_unlock_notified_${ws.seasonYear}') == true) {
        return;
      }
      await p.setBool('nali_wrapped_unlock_notified_${ws.seasonYear}', true);
      const title = 'Nali Wrapped';
      final body = 'Tu Wrapped ${ws.seasonYear} ya está listo.';
      try {
        NotificationService.instance
            .pushLocal(title: title, body: body, type: 'wrapped');
        await LocalPushService.instance.showNow(title: title, body: body);
      } catch (e) {
        debugPrint('WrappedNotification unlock: $e');
      }
      return;
    }
    if (days == null || !{30, 14, 7, 3, 1}.contains(days)) return;

    final p = await SharedPreferences.getInstance();
    if (p.getInt(_kLast) == days) return;
    await p.setInt(_kLast, days);

    final title = 'Nali Wrapped';
    final body = days == 1
        ? 'Mañana se desbloquea tu Wrapped anual.'
        : 'Faltan $days días para tu Wrapped anual.';
    try {
      NotificationService.instance
          .pushLocal(title: title, body: body, type: 'wrapped', extra: {'days_until': days});
      await LocalPushService.instance.showNow(title: title, body: body);
    } catch (e) {
      debugPrint('WrappedNotification: $e');
    }
  }
}
