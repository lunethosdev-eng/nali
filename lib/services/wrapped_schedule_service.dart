import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Calendario del Pokke Wrapped / Rap anual.
///
/// - Desde el **1 de noviembre**: countdown visible (1 mes antes de diciembre).
/// - Desde el **1 de diciembre**: el Wrapped está disponible.
/// - Al abrir la app el 1+ de diciembre (si aún no lo vio este año): mostrar Wrapped primero.
class WrappedScheduleService extends ChangeNotifier {
  WrappedScheduleService._();
  static final instance = WrappedScheduleService._();

  static const _kSeenYear = 'pokke_wrapped_seen_year';

  /// Override only for QA (null = use real clock).
  static DateTime? debugNow;

  DateTime get now => debugNow ?? DateTime.now();

  int get seasonYear {
    final n = now;
    // Wrapped de diciembre N = año N (stats del año N).
    return n.year;
  }

  /// Countdown activo: 1 nov inclusive → 30 nov.
  bool get isCountdownPeriod {
    final n = now;
    if (n.month == 11) return true;
    // Also show countdown in late October? User said "cuando faltan un mes" = from Nov 1.
    return false;
  }

  /// Wrapped unlock: 1 dic → 31 dic (primary window).
  bool get isWrappedAvailable {
    final n = now;
    return n.month == 12;
  }

  /// Days until December 1 of [seasonYear] (if still before).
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

  /// True if we should force-show Wrapped on cold start (Dec + not seen this year).
  Future<bool> shouldForceShowOnLaunch() async {
    if (!isWrappedAvailable) return false;
    final seen = await seenYear();
    return seen != seasonYear;
  }
}
