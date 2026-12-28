import 'package:flutter/material.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/utils/nali_motion.dart';

/// Gota que se estira entre pestañas: el frente corre y la cola la alcanza.
class LiquidTabIndicator extends StatefulWidget {
  const LiquidTabIndicator({super.key, required this.index, required this.count});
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
    if (old.index == widget.index) return;
    _from = old.index.toDouble();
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
            final to = widget.index.toDouble();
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
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(40),
                      color: Colors.white.withOpacity(0.11),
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
