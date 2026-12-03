import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/wrapped_schedule_service.dart';

/// Recordatorio in-app del countdown de Nali Wrapped (1 nov → 1 dic).
class WrappedNotification {
  static const _kLast = 'nali_wrapped_countdown_notified_day';

  static Future<void> maybeNotifyCountdown() async {
    final ws = WrappedScheduleService.instance;
    if (!ws.isCountdownPeriod) return;
    final days = ws.daysUntilUnlock;
    if (days == null) return;
    if (!{30, 14, 7, 3, 1}.contains(days)) return;

    final p = await SharedPreferences.getInstance();
    final last = p.getInt(_kLast);
    if (last == days) return;
    await p.setInt(_kLast, days);

    final title = 'Nali Wrapped';
    final body = days == 1
        ? 'Mañana se desbloquea tu Wrapped anual.'
        : 'Faltan $days días para tu Wrapped anual.';

    try {
      NotificationService.instance.pushLocal(
        title: title,
        body: body,
        type: 'wrapped',
        extra: {'days_until': days},
      );
    } catch (e) {
      debugPrint('WrappedNotification: $e');
    }
  }
}
