import 'package:flutter/material.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/utils/nali_motion.dart';

/// Al tocar: se hunde, se ilumina y rebota al soltar.
class LiquidPressable extends StatefulWidget {
  const LiquidPressable({super.key, required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  @override
  State<LiquidPressable> createState() => _LiquidPressableState();
}

class _LiquidPressableState extends State<LiquidPressable> {
  bool _down = false;
  void _set(bool v) => setState(() => _down = v);

  @override
  Widget build(BuildContext context) {
    final still = SettingsService.instance.effectiveReduceAnimations;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapUp: (_) => _set(false),
        onTapCancel: () => _set(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down && !still ? 0.95 : 1,
          duration: still
              ? Duration.zero
              : (_down ? const Duration(milliseconds: 100) : const Duration(milliseconds: 600)),
          curve: _down ? NaliMotion.entrance : NaliMotion.liquid,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            margin: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: Colors.white.withOpacity(_down ? 0.12 : 0),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
