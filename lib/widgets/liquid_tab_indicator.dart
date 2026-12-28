import 'package:flutter/material.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/utils/nali_motion.dart';

/// Gota que se estira entre pestañas: el frente corre y la cola la alcanza.
class LiquidTabIndicator extends StatefulWidget {
  const LiquidTabIndicator({super.key, required this.index, required this.count, this.dragSlot});
  final double? dragSlot;
  final int index;
  final int count;

  @override
  State<LiquidTabIndicator> createState() => _LiquidTabIndicatorState();
}

class _LiquidTabIndicatorState extends State<LiquidTabIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 620), value: 1);
  late double _from = widget.index.toDouble();

  @override
  void didUpdateWidget(LiquidTabIndicator old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index && old.dragSlot == widget.dragSlot) return;
    if (widget.dragSlot != null) return;
    _from = old.dragSlot ?? old.index.toDouble();
    if (SettingsService.instance.effectiveReduceAnimations) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.index < 0) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final slot = box.maxWidth / widget.count;
        return AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final lead = NaliMotion.smooth.transform(_c.value);
            final tail = Curves.easeInOutCubic.transform(_c.value);
            final to = widget.dragSlot ?? widget.index.toDouble();
            if (widget.dragSlot != null) _from = to;
            final lifted = widget.dragSlot != null;
            final forward = to >= _from;
            final l = _from + (to - _from) * (forward ? tail : lead);
            final r = _from + (to - _from) * (forward ? lead : tail);
            final squash = ((r - l).abs() * 6).clamp(0.0, 8.0);
            return Stack(
              children: [
                Positioned(
                  left: l * slot + 6,
                  width: ((r - l + 1) * slot - 12).clamp(8.0, box.maxWidth),
                  top: 5 + squash,
                  bottom: 5 + squash,
                  child: AnimatedScale(
                    scale: lifted ? 1.18 : 1,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutBack,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(40),
                        color: Colors.white.withOpacity(lifted ? 0.07 : 0.11),
                        border: Border.all(color: Colors.white.withOpacity(lifted ? 0.45 : 0)),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
