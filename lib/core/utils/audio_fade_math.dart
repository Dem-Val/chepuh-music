import 'dart:math' as math;

/// Curve shape for smooth audio transitions (crossfade and end-of-track fade).
enum TransitionCurve { equalPower, smoothstep, linear }

TransitionCurve transitionCurveFromString(String? raw) {
  switch (raw) {
    case 'smoothstep':
      return TransitionCurve.smoothstep;
    case 'linear':
      return TransitionCurve.linear;
    case 'equalPower':
    default:
      return TransitionCurve.equalPower;
  }
}

/// Converts a desired linear amplitude [linearGain] in `[0, 1]` scaled by
/// [userVolume] in `[0, 1]` into an `mpv` `volume` property value in `[0, 100]`.
///
/// `libmpv` applies a cubic curve internally (`gain = (volume / 100)^3`), so
/// applying linear or equal-power curves directly creates a `-6.02 dB` midpoint
/// dip. Taking the cube root of [linearGain] restores true perceptual linearity.
double gainToMpvVolume(double userVolume, double linearGain) {
  final u = userVolume.clamp(0.0, 1.0);
  final g = linearGain.clamp(0.0, 1.0);
  if (u == 0.0 || g == 0.0) return 0.0;
  final compensated = math.pow(g, 1.0 / 3.0).toDouble();
  return (u * 100.0 * compensated).clamp(0.0, 100.0);
}

/// Returns the outgoing track's linear amplitude gain at normalized progress
/// `t` in `[0, 1]`.
double fadeOutGain(double t, TransitionCurve curve) {
  final x = t.clamp(0.0, 1.0);
  switch (curve) {
    case TransitionCurve.equalPower:
      return math.cos(x * math.pi / 2.0).clamp(0.0, 1.0);
    case TransitionCurve.smoothstep:
      final s = x * x * (3.0 - 2.0 * x);
      return math.cos(s * math.pi / 2.0).clamp(0.0, 1.0);
    case TransitionCurve.linear:
      return (1.0 - x).clamp(0.0, 1.0);
  }
}

/// Returns the incoming track's linear amplitude gain at normalized progress
/// `t` in `[0, 1]`.
double fadeInGain(double t, TransitionCurve curve) {
  final x = t.clamp(0.0, 1.0);
  switch (curve) {
    case TransitionCurve.equalPower:
      return math.sin(x * math.pi / 2.0).clamp(0.0, 1.0);
    case TransitionCurve.smoothstep:
      final s = x * x * (3.0 - 2.0 * x);
      return math.sin(s * math.pi / 2.0).clamp(0.0, 1.0);
    case TransitionCurve.linear:
      return x;
  }
}
