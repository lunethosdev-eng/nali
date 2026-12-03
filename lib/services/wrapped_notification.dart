import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/wrapped_schedule_service.dart';

/// Marca y loguea recordatorios del countdown de Wrapped.
/// (Integración con NotificationService del sistema cuando haya canal local.)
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

    final msg = days == 1
        ? 'Mañana se desbloquea tu Nali Wrapped anual.'
        : 'Faltan $days días para tu Nali Wrapped anual.';
    debugPrint('WrappedNotification: $msg');
    // TODO: cablear a NotificationService / FCM cuando el canal local exista.
  }
}
