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

    final glassSurface = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        color: tint.withOpacity(effectiveOpacity),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tint.withOpacity(effectiveOpacity * 1.4),
            tint.withOpacity(effectiveOpacity * 0.6),
            tint.withOpacity(effectiveOpacity * 0.9),
          ],
          stops: const [0.0, 0.5, 1.0],
        ),
        border: borderWidth > 0
            ? Border.all(
                color: Colors.white.withOpacity(0.18),
                width: borderWidth,
              )
            : null,
      ),
      child: Stack(
        children: [
          if (specularOn)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        const Color(0xffff526b).withOpacity(.035),
                        const Color(0xffffd166).withOpacity(.025),
                        const Color(0xffa78bfa).withOpacity(.04),
                        const Color(0xff67d7ff).withOpacity(.025),
                      ],
                      stops: const [0, .32, .68, 1],
                    ),
                  ),
                ),
              ),
            ),
          if (specularOn)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 1.5,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.only(
                      topLeft: radius.topLeft,
                      topRight: radius.topRight,
                    ),
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withOpacity(0.0),
                        Colors.white.withOpacity(0.35),
                        Colors.white.withOpacity(0.0),
                      ],
                      stops: const [0.1, 0.5, 0.9],
                    ),
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: elevation > 0
            ? [
                BoxShadow(
                  color: Colors.black.withOpacity(0.25),
                  blurRadius: elevation * 2,
                  offset: Offset(0, elevation / 2),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: effectiveBlur <= 0
            ? glassSurface
            : BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: effectiveBlur,
                  sigmaY: effectiveBlur,
                ),
                child: glassSurface,
              ),
      ),
    );
  }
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
