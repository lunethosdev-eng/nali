import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nali/services/listening_history.dart';

/// Calendario del Nali Wrapped / Rap anual.
///
/// - Desde el **1 de noviembre**: countdown visible.
/// - Desde el **1 de diciembre**: el Wrapped está disponible.
/// - Solo se fuerza al abrir la app si hay datos reales de escucha
///   (nunca en una instalación fresca).
class WrappedScheduleService extends ChangeNotifier {
  WrappedScheduleService._();
  static final instance = WrappedScheduleService._();

  static const _kSeenYear = 'pokke_wrapped_seen_year';
  /// Mínimo de tracks en historial para considerar el Wrapped "con datos".
  static const minHistoryTracks = 5;

  static DateTime? debugNow;

  DateTime get now => debugNow ?? DateTime.now();

  int get seasonYear => now.year;

  bool get isCountdownPeriod => now.month == 11;

  bool get isWrappedAvailable => now.month == 12;

  int? get daysUntilUnlock {
    final n = now;
    final unlock = DateTime(n.year, 12, 1);
    if (!n.isBefore(unlock)) return null;
    return unlock.difference(DateTime(n.year, n.month, n.day)).inDays;
  }

  Future<int?> seenYear() async {
    final p = await SharedPreferences.getInstance();
    return p.getInt(_kSeenYear);
  }

  Future<void> markSeenThisYear() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_kSeenYear, seasonYear);
    notifyListeners();
  }

  /// Historial con suficientes plays como para un Wrapped real.
  Future<bool> hasEnoughListeningData() async {
    try {
      final recent = await ListeningHistory.instance.recent(limit: minHistoryTracks + 5);
      return recent.length >= minHistoryTracks;
    } catch (_) {
      return false;
    }
  }

  /// True solo si: diciembre + no visto este año + hay datos reales.
  Future<bool> shouldForceShowOnLaunch() async {
    if (!isWrappedAvailable) return false;
    final seen = await seenYear();
    if (seen == seasonYear) return false;
    if (!await hasEnoughListeningData()) return false;
    return true;
  }
}
