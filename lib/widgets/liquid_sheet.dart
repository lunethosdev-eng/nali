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
      final curved = CurvedAnimation(
        parent: anim,
        curve: NaliMotion.liquid,
        reverseCurve: Curves.easeInCubic,
      );
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            width: width,
            child: FadeTransition(
              // Opacidad aparte: el resorte pasa de 1.0 y la opacidad no puede.
              opacity: CurvedAnimation(parent: anim, curve: const Interval(0, 0.3)),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.3, end: 1.0).animate(curved),
                alignment: Alignment.topRight,
                child: LiquidGlass(
                  blur: 40,
                  opacity: 0.18,
                  borderRadius: BorderRadius.circular(18),
                  borderWidth: 0.9,
                  enableSpecular: true,
                  elevation: 20,
                  child: Material(
                    color: Colors.transparent,
                    child: _LiquidMenuList(items: items),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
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
