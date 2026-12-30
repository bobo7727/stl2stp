import 'dart:math' as math;

/// Sizes of an STL and of the STEP file made from it, along X, Y and Z in
/// millimetres. A conversion never scales, so they have to agree.
class SizeCheck {
  const SizeCheck(this.stl, this.step);
  final List<double> stl, step;

  /// The largest difference along one axis.
  double get difference => [for (var i = 0; i < 3; i++) (stl[i] - step[i]).abs()].reduce(math.max);

  /// 0.1 % of the longest side, but at least 0.01 mm: less than that is lost in
  /// writing and drawing. For tiny models that floor is 1 % of the longest side.
  double get tolerance {
    final longest = stl.reduce(math.max);
    return math.max(longest * 0.001, math.min(0.01, longest * 0.01));
  }

  bool get matches => difference <= tolerance; // false for NaN too
}
