import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:nali/services/settings_service.dart';
import 'package:nali/widgets/liquid_glass.dart';

/// Burbuja de vidrio sobre el nav: muelle, deformación por velocidad,
/// aplastamiento contra los bordes y disparo al soltar.
class LiquidTabIndicator extends StatefulWidget {
  const LiquidTabIndicator(
      {super.key, required this.index, required this.count, this.dragX});

  /// Posición del dedo en píxeles, sin limitar; null si no se arrastra.
  final double? dragX;
  final int index;
  final int count;

  @override
  State<LiquidTabIndicator> createState() => _LiquidTabIndicatorState();
}

class _LiquidTabIndicatorState extends State<LiquidTabIndicator>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  double _w = 0, _x = 0, _v = 0, _squash = 0, _side = 0;
  double? _fling;

  double get _slot => _w / widget.count;
  double get _home => (widget.index + 0.5) * _slot;

  void _start() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  @override
  void didUpdateWidget(LiquidTabIndicator old) {
    super.didUpdateWidget(old);
    if (widget.dragX != null) _fling = null;
    // Soltada mientras estaba aplastada: sale disparada al otro extremo.
    if (old.dragX != null && widget.dragX == null && _squash > 0.5) {
      _fling = _side < 0 ? _w - _slot / 2 : _slot / 2;
      _v = -_side * _w * 7;
      HapticFeedback.heavyImpact();
    }
    if (old.index != widget.index ||
        old.dragX != widget.dragX ||
        old.count != widget.count) {
      _start();
    }
  }

  void _tick(Duration now) {
    final dt = math.min((now - _last).inMicroseconds / 1e6, 1 / 30);
    _last = now;
    if (_w <= 0 || dt <= 0) return;
    final drag = widget.dragX;
    final min = _slot / 2, max = _w - _slot / 2;
    var squash = 0.0;
    if (drag != null) {
      final over = drag < min ? drag - min : (drag > max ? drag - max : 0.0);
      squash = (over.abs() / (_slot * 0.45)).clamp(0.0, 1.0);
      if (over != 0) _side = over.sign;
      if (squash > 0.5 && _squash <= 0.5) HapticFeedback.mediumImpact();
    }
    final target = drag != null ? drag.clamp(min, max) : (_fling ?? _home);
    final k = drag != null ? 700.0 : 380.0;
    final damping = drag != null ? 46.0 : 24.0;
    // Subpasos para que el muelle sea estable.
    for (var i = 0; i < 4; i++) {
      _v += (k * (target - _x) - damping * _v) * dt / 4;
      _x += _v * dt / 4;
    }
    _x = _x.clamp(min * 0.8, _w - min * 0.8);
    _squash += (squash - _squash) * math.min(1.0, dt * 18);
    if (_fling != null && (_x - _fling!).abs() < _slot * 0.35) {
      _fling = null;
      _v *= -0.35; // rebote en la pared antes de volver
    }
    if (drag == null &&
        _fling == null &&
        (_x - _home).abs() < 0.4 &&
        _v.abs() < 4 &&
        _squash < 0.01) {
      _x = _home;
      _v = 0;
      _squash = 0;
      _ticker.stop();
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.index < 0) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final resized = _w != box.maxWidth;
      _w = box.maxWidth;
      if (resized && !_ticker.isActive) _x = _home;
      final calm = SettingsService.instance.effectiveReduceAnimations;
      if (calm) _x = _home;
      final speed = calm ? 0.0 : _v.abs();
      final lifted = widget.dragX != null;
      final grow = lifted ? 1.1 : 1.0;
      final width = ((_slot - 10 + math.min(speed * 0.035, _slot * 0.55)) *
                  (1 - 0.42 * _squash) *
                  grow)
              .clamp(24.0, _w);
      final height = ((box.maxHeight - 10 - math.min(speed * 0.008, 12.0)) *
                  grow +
              16 * _squash)
          .clamp(24.0, box.maxHeight + 18);
      final cx = _x + _side * _squash * _slot * 0.2;
      return Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: cx - width / 2,
          top: (box.maxHeight - height) / 2,
          width: width,
          height: height,
          child: LiquidLens(
            size: Size(width, height),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(99),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withOpacity(lifted ? 0.16 : 0.14),
                    Colors.white.withOpacity(0.03),
                    Colors.white.withOpacity(0.11),
                  ],
                ),
                border: Border.all(
                    color: Colors.white.withOpacity(lifted ? 0.6 : 0.3)),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}
