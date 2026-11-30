import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:nali/services/settings_service.dart';

/// Apple-style Liquid Glass.
///
/// Chromatic dispersion lives **only on the inner perimeter** of the glass
/// (strictly inside the border, never on the outer outline or content area).
class LiquidGlass extends StatefulWidget {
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
    this.blur = 24.0,
    this.opacity = 0.12,
    this.borderRadius,
    this.padding,
    this.margin,
    this.tintColor,
    this.borderWidth = 0.8,
    this.enableSpecular = true,
    this.elevation = 0,
  });

  @override
  State<LiquidGlass> createState() => _LiquidGlassState();
}

class _LiquidGlassState extends State<LiquidGlass>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase;
  Offset _local = Offset.zero;
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    _phase = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SettingsService.instance;
    final enabled =
        s.liquidGlassEnabled && s.flag('ui_liquid_glass', def: true);
    final targetRadius = widget.borderRadius ?? BorderRadius.circular(20);

    return TweenAnimationBuilder<BorderRadius?>(
      tween: BorderRadiusTween(end: targetRadius),
      duration: s.effectiveReduceAnimations
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      builder: (context, radius, _) {
        final r = radius ?? targetRadius;
        return _buildGlass(context, s, enabled, r);
      },
    );
  }

  Widget _buildGlass(
    BuildContext context,
    SettingsService s,
    bool enabled,
    BorderRadius radius,
  ) {
    final tint = widget.tintColor ?? Colors.white;
    final effectiveBlur = enabled
        ? (s.flag('ui_blur_heavy', def: false)
                ? s.effectiveGlassBlur * 1.4
                : s.effectiveGlassBlur)
            .clamp(0.0, 48.0)
            .toDouble()
        : 0.0;
    final effectiveOpacity = enabled
        ? s.glassOpacity.clamp(0.02, 0.5).toDouble()
        : widget.opacity * 0.35;
    final specularOn = enabled &&
        s.allowExpensiveEffects &&
        widget.enableSpecular &&
        s.flag('ui_specular', def: true);
    final chromaticOn = enabled &&
        s.allowExpensiveEffects &&
        s.flag('ui_chromatic_rim', def: true);

    if (!enabled) {
      return Container(
        margin: widget.margin,
        padding: widget.padding,
        decoration: BoxDecoration(
          borderRadius: radius,
          color: const Color(0xFF1A1A1E).withOpacity(0.92),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        child: widget.child,
      );
    }

    final glassBody = Container(
      padding: widget.padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        color: tint.withOpacity(effectiveOpacity),
        // Relleno neutral y sutil (sin lavado de color plano ni manchas extrañas)
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withOpacity(effectiveOpacity * 0.9),
            tint.withOpacity(effectiveOpacity * 0.4),
            Colors.white.withOpacity(effectiveOpacity * 0.6),
          ],
          stops: const [0.0, 0.5, 1.0],
        ),
        border: Border.all(
          color: Colors.white.withOpacity(0.12),
          width: widget.borderWidth,
        ),
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Brillo especular superior muy sutil (evita iluminaciones indeseadas en fondo negro)
          if (specularOn)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 1.0,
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
                        Colors.white.withOpacity(0.20),
                        Colors.white.withOpacity(0.0),
                      ],
                      stops: const [0.15, 0.5, 0.85],
                    ),
                  ),
                ),
              ),
            ),
          // Radial specular muy atenuado para no generar manchas en negro
          if (specularOn)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: RadialGradient(
                      center: const Alignment(-0.55, -0.7),
                      radius: 1.15,
                      colors: [
                        Colors.white.withOpacity(0.04),
                        Colors.white.withOpacity(0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // Efecto Cromático de Prisma (Estrictamente en el borde interior, dinámico en tiempo real)
          if (chromaticOn)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _phase,
                  builder: (_, __) {
                    final nx = _size.width <= 0
                        ? 0.5
                        : (_local.dx / _size.width).clamp(0.0, 1.0);
                    final ny = _size.height <= 0
                        ? 0.5
                        : (_local.dy / _size.height).clamp(0.0, 1.0);
                    return CustomPaint(
                      painter: _InnerChromaticRimPainter(
                        radius: radius,
                        borderWidth: widget.borderWidth,
                        phase: _phase.value,
                        pointer: Offset(nx, ny),
                      ),
                    );
                  },
                ),
              ),
            ),
          widget.child,
        ],
      ),
    );

    return Container(
      margin: widget.margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: widget.elevation > 0
            ? [
                BoxShadow(
                  color: Colors.black.withOpacity(0.22),
                  blurRadius: widget.elevation * 2,
                  offset: Offset(0, widget.elevation / 2),
                ),
              ]
            : null,
      ),
      child: Listener(
        onPointerHover: (e) {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          setState(() {
            _local = e.localPosition;
            _size = box.size;
          });
        },
        onPointerMove: (e) {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          setState(() {
            _local = e.localPosition;
            _size = box.size;
          });
        },
        child: ClipRRect(
          borderRadius: radius,
          child: effectiveBlur <= 0
              ? glassBody
              : BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: effectiveBlur,
                    sigmaY: effectiveBlur,
                  ),
                  child: glassBody,
                ),
        ),
      ),
    );
  }
}

/// Dibuja el prisma óptico exclusivamente en el perímetro interno (fringe real de refracción).
class _InnerChromaticRimPainter extends CustomPainter {
  _InnerChromaticRimPainter({
    required this.radius,
    required this.borderWidth,
    required this.phase,
    required this.pointer,
  });

  final BorderRadius radius;
  final double borderWidth;
  final double phase;
  final Offset pointer; // 0..1 normalized

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 8 || size.height < 8) return;

    final outer = radius.toRRect(Offset.zero & size);
    
    // Recortamos el canvas al área interior para asegurarnos de que NADA salga al outline exterior
    canvas.saveContext(); // o save() estándar de Flutter
    canvas.clipRRect(outer);

    // Inset estricto: comienza justo después del borde exterior
    final strokeWidth = 1.25;
    final inset = borderWidth + 0.2;
    final rim = outer.deflate(inset);

    // Ángulo reactivo guiado por fase continua y la posición del cursor/pointer en tiempo real
    final angle = phase * math.pi * 2 +
        (pointer.dx - 0.5) * 1.5 +
        (pointer.dy - 0.5) * 1.0;

    void strokeRim(Color color, double dx, double dy, double width, double a) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color.withOpacity(a)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.6)
        ..blendMode = BlendMode.screen;
      
      canvas.save();
      canvas.translate(dx, dy);
      canvas.drawRRect(rim.deflate(width * 0.5), paint);
      canvas.restore();
    }

    final strength = 0.35; // Nítido sobre fondos oscuros y brillantes
    final c = math.cos(angle);
    final s = math.sin(angle);

    // Descomposición espectral real (Cian, Magenta y Amarillo/Naranja de prisma)
    strokeRim(const Color(0xFF00F2FE), c * 0.7, s * 0.5, 1.2, strength);
    strokeRim(const Color(0xFFFF007F), -c * 0.7, -s * 0.5, 1.1, strength * 0.9);
    strokeRim(const Color(0xFFFFD600), s * 0.5, -c * 0.5, 1.0, strength * 0.5);

    // Brillo sutil blanco en el borde interno simulando el reflejo de la luz
    final gloss = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = SweepGradient(
        center: Alignment(
          (pointer.dx - 0.5) * 1.6,
          (pointer.dy - 0.5) * 1.6,
        ),
        colors: [
          Colors.white.withOpacity(0.0),
          Colors.white.withOpacity(0.35),
          Colors.white.withOpacity(0.0),
          Colors.white.withOpacity(0.15),
          Colors.white.withOpacity(0.0),
        ],
        stops: const [0.0, 0.2, 0.45, 0.75, 1.0],
        transform: GradientRotation(angle * 0.5),
      ).createShader(Offset.zero & size);
    
    canvas.drawRRect(rim, gloss);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InnerChromaticRimPainter old) =>
      old.phase != phase ||
      old.pointer != pointer ||
      old.radius != radius ||
      old.borderWidth != borderWidth;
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
      borderWidth: 0.6,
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
