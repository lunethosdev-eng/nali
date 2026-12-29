import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:nali/services/settings_service.dart';

/// Liquid Glass estilo iOS 27: difusión, saturación, refracción en el borde,
/// filo oscuro y brillo especular. Cada perfil de rendimiento quita capas.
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
    if (!enabled) {
      return Container(
        margin: margin,
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: radius,
          color: const Color(0xFF1C1C1E).withOpacity(0.94),
        ),
        child: child,
      );
    }

    final profile = s.performanceProfile;
    final ultraLow = profile == 'ultra_low';
    final lite = ultraLow || profile == 'low';
    // 0 = cristal claro, 1 = tintado (como el control de iOS 27).
    final tintAmount = ((s.glassOpacity - 0.04) / 0.36).clamp(0.0, 1.0);
    final tint = tintColor ?? Colors.white;
    final sigma = s.effectiveGlassBlur;
    // Con menos blur hace falta un poco más de base para que se lea el texto.
    final shade = (0.10 + tintAmount * 0.34 + (ultraLow ? 0.22 : lite ? 0.10 : 0.0))
        .clamp(0.0, 0.72);

    final surface = CustomPaint(
      foregroundPainter: _RimPainter(
        radius,
        enableSpecular && s.flag('ui_specular', def: true) ? 1.0 : 0.6,
        borderWidth,
        !lite,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: const Color(0xFF101012).withOpacity(shade),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                tint.withOpacity(0.05 + tintAmount * 0.08),
                tint.withOpacity(0.015 + tintAmount * 0.06),
              ],
            ),
          ),
          child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
        ),
      ),
    );

    // Con lente, un blur fuerte borraría la distorsión: se usa mucho menos.
    final refracts = s.refractionEnabled && LiquidGlassShader.available;
    final webLens = kIsWeb && s.refractionEnabled;
    final blurSigma =
        refracts || webLens ? (sigma * 0.25).clamp(0.6, 6.0) : sigma;

    ui.ImageFilter? filter;
    if (sigma >= 0.5) {
      final blurFilter = ui.ImageFilter.blur(
          sigmaX: blurSigma, sigmaY: blurSigma, tileMode: TileMode.mirror);
      filter = lite
          ? blurFilter
          : ui.ImageFilter.compose(
              outer: const ColorFilter.matrix(_saturate), inner: blurFilter);
    }

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: elevation > 0 && !ultraLow
            ? [
                BoxShadow(
                  color: Colors.black.withOpacity(0.26),
                  blurRadius: elevation * 2.4,
                  offset: Offset(0, elevation / 2),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: filter == null
            ? surface
            : refracts
                ? _LensBackdrop(
                    base: filter,
                    radius: radius.topLeft.x,
                    chroma: profile == 'ultra' ? 0.12 : 0.0,
                    // En Equilibrado solo refractan barras, botones y menús bajos.
                    maxHeight: profile == 'balanced' ? 96 : double.infinity,
                    child: surface,
                  )
                : webLens
                    ? Stack(children: [
                        // Web no admite shaders de fondo: lente por aumento.
                        Positioned.fill(
                          child: LayoutBuilder(
                            builder: (_, c) => c.maxHeight > 120
                                ? const SizedBox()
                                : RawMagnifier(
                                    size: c.biggest,
                                    magnificationScale: 1.08,
                                    decoration: MagnifierDecoration(
                                        shape: RoundedRectangleBorder(
                                            borderRadius: radius)),
                                  ),
                          ),
                        ),
                        BackdropFilter(filter: filter, child: surface),
                      ])
                    : BackdropFilter(filter: filter, child: surface),
      ),
    );
  }

  static const List<double> _saturate = [
    1.4724, -0.4291, -0.0433, 0, 0,
    -0.1276, 1.1709, -0.0433, 0, 0,
    -0.1276, -0.4291, 1.5567, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// Carga del shader una sola vez. Llamar en main() antes de runApp.
/// Gota transparente que refracta lo que tiene debajo.
class LiquidLens extends StatelessWidget {
  const LiquidLens({super.key, required this.size, required this.child});
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final r = size.shortestSide / 2;
    final enabled = SettingsService.instance.refractionEnabled;
    if (enabled && LiquidGlassShader.available) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(r),
        child: _LensBackdrop(
          base: ui.ImageFilter.blur(sigmaX: 0.2, sigmaY: 0.2),
          radius: r,
          chroma: 0.08,
          maxHeight: double.infinity,
          child: child,
        ),
      );
    }
    return Stack(fit: StackFit.expand, children: [
      if (enabled)
        RawMagnifier(
          size: size,
          magnificationScale: 1.14,
          decoration: MagnifierDecoration(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(r))),
        ),
      child,
    ]);
  }
}

class LiquidGlassShader {
  static ui.FragmentProgram? _program;

  static Future<void> load() async {
    try {
      _program =
          await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
    } catch (e) {
      debugPrint('liquid glass shader: $e');
    }
  }

  /// Solo Impeller admite shaders como filtro de fondo.
  static bool get available =>
      _program != null && ui.ImageFilter.isShaderFilterSupported;
}

class _LensBackdrop extends StatefulWidget {
  const _LensBackdrop({
    required this.base,
    required this.radius,
    required this.chroma,
    required this.maxHeight,
    required this.child,
  });
  final ui.ImageFilter base;
  final double radius, chroma, maxHeight;
  final Widget child;

  @override
  State<_LensBackdrop> createState() => _LensBackdropState();
}

class _LensBackdropState extends State<_LensBackdrop> {
  late final ui.FragmentShader _shader =
      LiquidGlassShader._program!.fragmentShader();

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LensRender(
        shader: _shader,
        base: widget.base,
        radius: widget.radius,
        chroma: widget.chroma,
        maxHeight: widget.maxHeight,
        dpr: MediaQuery.devicePixelRatioOf(context),
        child: widget.child,
      );
}

class _LensRender extends SingleChildRenderObjectWidget {
  const _LensRender({
    required this.shader,
    required this.base,
    required this.radius,
    required this.chroma,
    required this.maxHeight,
    required this.dpr,
    required super.child,
  });
  final ui.FragmentShader shader;
  final ui.ImageFilter base;
  final double radius, chroma, maxHeight, dpr;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLens(this);

  @override
  void updateRenderObject(BuildContext context, _RenderLens renderObject) {
    renderObject.config = this;
  }
}

class _RenderLens extends RenderProxyBox {
  _RenderLens(this._config);

  _LensRender _config;
  set config(_LensRender value) {
    _config = value;
    markNeedsPaint();
  }

  final LayerHandle<BackdropFilterLayer> _backdrop =
      LayerHandle<BackdropFilterLayer>();
  Offset _lastOrigin = Offset.zero;
  bool _checking = false;

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final c = _config;
    var filter = c.base;
    _lastOrigin = localToGlobal(Offset.zero);
    if (size.height <= c.maxHeight) {
      final values = <double>[
        _lastOrigin.dx * c.dpr,
        _lastOrigin.dy * c.dpr,
        size.width * c.dpr,
        size.height * c.dpr,
        c.radius * c.dpr,
        26 * c.dpr,
        24 * c.dpr,
        c.chroma,
      ];
      // Los índices 0 y 1 (uSize) los pone el motor.
      for (var i = 0; i < values.length; i++) {
        c.shader.setFloat(i + 2, values[i]);
      }
      filter = ui.ImageFilter.compose(
          outer: ui.ImageFilter.shader(c.shader), inner: c.base);
    }
    final layer = _backdrop.layer ??= BackdropFilterLayer();
    layer.filter = filter;
    context.pushLayer(layer, super.paint, offset);
    _watchPosition();
  }

  // Si una transición mueve el cristal sin repintarlo, se reajusta la lente.
  void _watchPosition() {
    if (_checking) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!attached) return;
      if ((localToGlobal(Offset.zero) - _lastOrigin).distance > 0.5) {
        markNeedsPaint();
      }
    });
  }

  @override
  void dispose() {
    _backdrop.layer = null;
    super.dispose();
  }
}

/// Borde de cristal: filo interior oscuro + brillo en dos esquinas opuestas.
class _RimPainter extends CustomPainter {
  _RimPainter(this.radius, this.strength, this.width, this.detailed);
  final BorderRadius radius;
  final double strength;
  final double width;
  final bool detailed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = radius.toRRect(rect);
    if (detailed) {
      canvas.drawRRect(
        rr.deflate(1.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.black.withOpacity(0.16),
      );
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width > 0 ? width : 1.0
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withOpacity(0.48 * strength),
          Colors.white.withOpacity(0.07),
          Colors.white.withOpacity(0.05),
          Colors.white.withOpacity(0.28 * strength),
        ],
        stops: const [0, 0.32, 0.68, 1],
      ).createShader(rect);
    canvas.drawRRect(rr.deflate(paint.strokeWidth / 2), paint);
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.radius != radius ||
      old.strength != strength ||
      old.width != width ||
      old.detailed != detailed;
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
