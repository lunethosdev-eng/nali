import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/utils/nali_motion.dart';
import 'package:nali/widgets/liquid_pressable.dart';

class ContextMenuItem {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
  const ContextMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });
}

Offset _lastTap = Offset.zero;

void trackMenuAnchor() {
  GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
    if (e is PointerDownEvent) _lastTap = e.position;
  });
}

Future<void> showPokkeContextMenu({
  required BuildContext context,
  required List<ContextMenuItem> items,
}) {
  HapticFeedback.mediumImpact();
  final anchor = _lastTap;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cerrar menú',
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (ctx, _, __) {
      final size = MediaQuery.sizeOf(ctx);
      const width = 260.0;
      final height = items.length * 50.0 + 12;
      final below = anchor.dy + height + 40 < size.height;
      final left = (anchor.dx - width + 24).clamp(12.0, size.width - width - 12);
      final top = (below ? anchor.dy + 18 : anchor.dy - height - 18).clamp(40.0, size.height - 80);
      return Stack(children: [
        Positioned(
          left: left,
          top: top,
          width: width,
          child: _MenuPop(
            alignment: below ? Alignment.topRight : Alignment.bottomRight,
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(26),
              blur: 24,
              child: Material(
                color: const Color(0x991c1c22),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: size.height * .7),
                  child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 6), children: [
                    for (final item in items)
                      InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Navigator.pop(ctx);
                          item.onTap();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                          child: Row(children: [
                            Expanded(child: Text(item.label, style: TextStyle(fontSize: 15, color: item.destructive ? Colors.redAccent : Colors.white))),
                            Icon(item.icon, size: 20, color: item.destructive ? Colors.redAccent : Colors.white70),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ]);
    },
  );
}

class _MenuPop extends StatelessWidget {
  const _MenuPop({required this.alignment, required this.child});
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)!.animation!;
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(scale: Tween(begin: .3, end: 1.0).animate(curved), alignment: alignment, child: child),
    );
  }
}
