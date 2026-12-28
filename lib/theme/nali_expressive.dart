import 'package:flutter/material.dart';
import 'package:nali/services/settings_service.dart';

/// Estilo tipo Material 3 Expressive, activo cuando Liquid Glass está apagado.
ThemeData naliExpressive(ThemeData base) {
  final s = SettingsService.instance;
  if (s.liquidGlassEnabled && s.flag('ui_liquid_glass', def: true)) return base;
  final c = base.colorScheme;
  const pill = StadiumBorder();
  const size = Size(64, 52);
  RoundedRectangleBorder round(double r) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
  return base.copyWith(
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: size, shape: pill)),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: size, shape: pill)),
    elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(minimumSize: size, shape: pill)),
    chipTheme: base.chipTheme.copyWith(shape: pill, side: BorderSide.none),
    listTileTheme: ListTileThemeData(
        shape: round(24),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4)),
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith((states) => Icon(
          states.contains(WidgetState.selected) ? Icons.check : Icons.close)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(shape: round(20)),
    snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating, shape: round(20)),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
    ),
  );
}
