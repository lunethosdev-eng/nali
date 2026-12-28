import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// Shared motion language for contextual navigation and related surfaces.
/// Spring values are physical references; individual animation APIs may map
/// them to their own normalized timing model.
class NaliMotion {
  NaliMotion._();

  static const SpringDescription standardSpring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 28,
  );
  static const SpringDescription bouncySpring = SpringDescription(
    mass: 1,
    stiffness: 320,
    damping: 22,
  );
  static const SpringDescription heavySpring = SpringDescription(
    mass: 1,
    stiffness: 260,
    damping: 30,
  );

  static const Duration fastDuration = Duration(milliseconds: 220);
  static const Duration standardDuration = Duration(milliseconds: 340);
  static const Duration settleDuration = Duration(milliseconds: 460);

  static const Curve entrance = Curves.easeOutCubic;
  static const Curve settle = Curves.easeOutBack;
  static const Curve dismiss = Curves.easeInCubic;

  static const Curve liquid = SpringCurve(bouncySpring, 0.6);
  static const Curve smooth = SpringCurve(standardSpring, 0.5);
}

/// Convierte un resorte físico en una curva (puede sobrepasar 1.0).
class SpringCurve extends Curve {
  const SpringCurve(this.spring, this.seconds);
  final SpringDescription spring;
  final double seconds;

  @override
  double transformInternal(double t) {
    final sim = SpringSimulation(spring, 0, 1, 0);
    return sim.x(t * seconds) + t * (1 - sim.x(seconds));
  }
}
