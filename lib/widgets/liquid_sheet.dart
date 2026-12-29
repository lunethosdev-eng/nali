import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/utils/nali_motion.dart';
import 'package:nali/widgets/liquid_pressable.dart';

/// Shows a Liquid Glass modal bottom sheet (no plain dark box).
Future<T?> showLiquidSheet<T>({
  required BuildContext context,
  required Widget child,
  double maxHeightFactor = 0.55,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    isScrollControlled: true,
    builder: (ctx) {
      return Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
        ),
        child: LiquidGlass(
          blur: 36,
          opacity: 0.16,
          borderRadius: BorderRadius.circular(22),
          borderWidth: 0.8,
          enableSpecular: true,
          elevation: 16,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * maxHeightFactor,
            ),
            child: Material(
              color: Colors.transparent,
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

/// Liquid Glass context menu that expands downward like a drop from [anchor].
/// Use for the player "⋯" button and any overflow menus.
Future<T?> showLiquidDropMenu<T>({
  required BuildContext context,
  required GlobalKey anchorKey,
  required List<LiquidMenuItem> items,
  double width = 280,
}) {
  final box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) {
    // Fallback to bottom sheet if we cannot resolve position.
    return showLiquidSheet<T>(
      context: context,
      child: _LiquidMenuList(items: items),
      maxHeightFactor: 0.5,
    );
  }

  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  final size = box.size;
  final screen = MediaQuery.of(context).size;
  final left = (topLeft.dx + size.width - width).clamp(12.0, screen.width - width - 12);
  final top = (topLeft.dy + size.height + 6).clamp(12.0, screen.height - 200);

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'menu',
    barrierColor: Colors.black38,
    transitionDuration: SettingsService.instance.effectiveReduceAnimations
        ? Duration.zero
        : const Duration(milliseconds: 480),
    pageBuilder: (ctx, anim, secondary) {
      return const SizedBox.shrink();
    },
    transitionBuilder: (ctx, anim, secondary, child) {
      // Gota: nace del botón, se estira (ancho y alto a destiempo) y vuelve a él.
      final closing = anim.status == AnimationStatus.reverse;
      final v = anim.value;
      final tw = closing
          ? Curves.easeInOutCubic.transform(v)
          : NaliMotion.liquid.transform((v * 1.25).clamp(0.0, 1.0));
      final th = closing
          ? Curves.easeInCubic.transform(v)
          : NaliMotion.liquid.transform(v);
      final from = topLeft & size;
      final menuH = (items.length * 45.0 +
              items.where((i) => i.dividerBefore).length * 12 +
              16)
          .clamp(0.0, screen.height - top - 16);
      var rect = Rect.fromLTWH(
        from.right + (left + width - from.right) * tw -
            (from.width + (width - from.width) * tw),
        from.top + (top - from.top) * th,
        from.width + (width - from.width) * tw,
        from.height + (menuH - from.height) * th,
      );
      var radius = (30 - 12 * th).clamp(14.0, 30.0);
      if (closing) {
        // 1) el panel se junta en una gota bajo el botón; 2) el botón la absorbe.
        final c = 1 - v;
        final d = from.shortestSide * 0.82;
        final drop = Rect.fromCenter(
            center: from.center.translate(0, from.height * 0.95),
            width: d,
            height: d * 1.18);
        final gather = Curves.easeInOutCubic.transform((c / 0.62).clamp(0.0, 1.0));
        final sink = Curves.easeInCubic.transform(((c - 0.62) / 0.38).clamp(0.0, 1.0));
        rect = Rect.lerp(
            Rect.fromLTWH(left, top, width, menuH), drop, gather)!;
        if (sink > 0) {
          // Se estira como líquido mientras sube hacia el centro del botón.
          final neck = 4 * sink * (1 - sink);
          rect = Rect.fromCenter(
            center: Offset.lerp(drop.center, from.center, sink)!,
            width: d * (1 - 0.55 * sink - 0.18 * neck),
            height: d * (1.18 - 0.75 * sink + 0.45 * neck),
          );
        }
        radius = 18 + (rect.shortestSide / 2 - 18) * gather;
      }
      final menu = Stack(
        children: [
          Positioned(
            left: rect.left,
            top: rect.top,
            width: rect.width,
            height: rect.height,
            child: Opacity(
              opacity: (v * (closing ? 14 : 8)).clamp(0.0, 1.0),
              child: LiquidGlass(
                blur: 40,
                opacity: 0.18,
                borderRadius: BorderRadius.circular(radius),
                enableSpecular: true,
                elevation: 20,
                child: OverflowBox(
                  alignment: Alignment.topRight,
                  minWidth: width,
                  maxWidth: width,
                  minHeight: menuH,
                  maxHeight: menuH,
                  child: Opacity(
                    opacity: (closing ? (v - 0.65) / 0.35 : (v - 0.3) / 0.5)
                        .clamp(0.0, 1.0),
                    child: Material(
                      color: Colors.transparent,
                      child: SingleChildScrollView(
                        child: _LiquidMenuList(items: items),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
      // El hueco con forma de botón hace que la gota pase "por debajo".
      return ClipPath(
        clipper: closing ? _UnderButtonClipper(from) : null,
        child: menu,
      );
    },
  );
}

class _UnderButtonClipper extends CustomClipper<Path> {
  _UnderButtonClipper(this.button);
  final Rect button;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addOval(Rect.fromCircle(
        center: button.center, radius: button.shortestSide / 2));

  @override
  bool shouldReclip(_UnderButtonClipper old) => old.button != button;
}

class LiquidMenuItem {
  const LiquidMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.dividerBefore = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
  final bool dividerBefore;
}

class _LiquidMenuList extends StatelessWidget {
  const _LiquidMenuList({required this.items});
  final List<LiquidMenuItem> items;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items) ...[
            if (item.dividerBefore)
              Divider(
                height: 12,
                thickness: 0.6,
                color: Colors.white.withOpacity(0.12),
                indent: 14,
                endIndent: 14,
              ),
            LiquidPressable(
              onTap: () {
                Navigator.of(context).maybePop();
                item.onTap();
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Icon(
                      item.icon,
                      size: 20,
                      color: item.destructive
                          ? const Color(0xffff6b6b)
                          : Colors.white.withOpacity(0.9),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        item.label,
                        style: TextStyle(
                          color: item.destructive
                              ? const Color(0xffff6b6b)
                              : Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
