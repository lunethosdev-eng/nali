import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:nali/services/settings_service.dart';

/// Liquid Glass (versión original limpia).
/// Sin cromático externo: blur + tint + specular opcional.
/// El borde solo se pinta si [borderWidth] > 0 (por defecto 0).
class LiquidGlass extends StatelessWidget {
  final Widget child;
  final double blur;
  final double opacity;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? tintColor;
  final double borderWidth;
  final bool enableSpecular;
  final double elevation;

  const LiquidGlass({
    super.key,
    required this.child,
    this.blur = 18.0,
    this.opacity = 0.12,
    this.borderRadius,
    this.padding,
    this.margin,
    this.tintColor,
    this.borderWidth = 0.0,
    this.enableSpecular = true,
    this.elevation = 0,
  });

  @override
  Widget build(BuildContext context) {
    final s = SettingsService.instance;
    final enabled =
        s.liquidGlassEnabled && s.flag('ui_liquid_glass', def: true);
    final targetRadius = borderRadius ?? BorderRadius.circular(20);
    return TweenAnimationBuilder<BorderRadius?>(
      tween: BorderRadiusTween(end: targetRadius),
      duration: s.effectiveReduceAnimations
          ? Duration.zero
          : const Duration(milliseconds: 460),
      curve: Curves.easeInOutCubic,
      builder: (context, radius, _) =>
          _buildGlass(context, s, enabled, radius ?? targetRadius),
    );
  }

  Widget _buildGlass(
    BuildContext context,
    SettingsService s,
    bool enabled,
    BorderRadius radius,
  ) {
    final tint = tintColor ?? Colors.white;
    final effectiveBlur = enabled
        ? (s.flag('ui_blur_heavy', def: false)
                ? s.effectiveGlassBlur * 1.4
                : s.effectiveGlassBlur)
            .clamp(0.0, 48.0)
            .toDouble()
        : 0.0;
    final effectiveOpacity = enabled
        ? s.glassOpacity.clamp(0.02, 0.5).toDouble()
        : opacity * 0.35;
    final specularOn = enabled &&
        s.allowExpensiveEffects &&
        enableSpecular &&
        s.flag('ui_specular', def: true);

    if (!enabled) {
      return Container(
        margin: margin,
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: radius,
          color: const Color(0xFF1A1A1E).withOpacity(0.92),
        ),
        child: child,
      );
    }

    // effectiveOpacity actúa como el control "transparente → tintado" de iOS 27.
    final glassSurface = CustomPaint(
      foregroundPainter: _RimPainter(radius, specularOn ? 1.0 : 0.55, borderWidth),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: radius,
          // Capa oscura para que el texto se lea sobre fondos claros.
          color: Colors.black.withOpacity((0.08 + effectiveOpacity * 0.6).clamp(0.0, 0.4)),
        ),
        foregroundDecoration: specularOn
            ? BoxDecoration(
                borderRadius: radius,
                gradient: RadialGradient(
                  center: const Alignment(-0.7, -1.2),
                  radius: 1.4,
                  colors: [Colors.white.withOpacity(0.05), Colors.transparent],
                ),
              )
            : null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: tint.withOpacity(effectiveOpacity * 0.8),
          ),
          child: child,
        ),
      ),
    );

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: elevation > 0
            ? [
                BoxShadow(
                  color: Colors.black.withOpacity(0.28),
                  blurRadius: elevation * 2.4,
                  offset: Offset(0, elevation / 2),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: effectiveBlur <= 0
            ? glassSurface
            : effectiveBlur < 0.5
            ? glassSurface
            : BackdropFilter(
                filter: ImageFilter.compose(
                  outer: const ColorFilter.matrix(_saturate),
                  inner: ImageFilter.blur(sigmaX: effectiveBlur, sigmaY: effectiveBlur),
                ),
                child: glassSurface,
              ),
      ),
    );
  }

  // Saturación 1.6: el color del fondo "vive" dentro del cristal.
  static const List<double> _saturate = [
    1.4724, -0.4291, -0.0433, 0, 0,
    -0.1276, 1.1709, -0.0433, 0, 0,
    -0.1276, -0.4291, 1.5567, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// Borde de luz: brilla en dos esquinas opuestas y se apaga en los lados.
class _RimPainter extends CustomPainter {
  _RimPainter(this.radius, this.strength, this.width);
  final BorderRadius radius;
  final double strength;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withOpacity(0.24 * strength),
          Colors.white.withOpacity(0.03),
          Colors.white.withOpacity(0.02),
          Colors.white.withOpacity(0.12 * strength),
        ],
        stops: const [0, 0.35, 0.65, 1],
      ).createShader(rect);
    canvas.drawRRect(radius.toRRect(rect).deflate(paint.strokeWidth / 2), paint);
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.radius != radius || old.strength != strength || old.width != width;
}

class LiquidGlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final List<Widget>? actions;
  final double height;
  final PreferredSizeWidget? bottom;

  const LiquidGlassAppBar({
    super.key,
    this.title,
    this.actions,
    this.height = 90,
    this.bottom,
  });

  @override
  Size get preferredSize =>
      Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    return LiquidGlass(
      blur: 28,
      opacity: 0.08,
      borderRadius: const BorderRadius.only(
        bottomLeft: Radius.circular(24),
        bottomRight: Radius.circular(24),
      ),
      borderWidth: 0,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: height - MediaQuery.of(context).padding.top,
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  if (title != null) Expanded(child: title!),
                  if (actions != null) ...actions!,
                  const SizedBox(width: 8),
                ],
              ),
            ),
            if (bottom != null) bottom!,
          ],
        ),
      ),
    );
  }
}
