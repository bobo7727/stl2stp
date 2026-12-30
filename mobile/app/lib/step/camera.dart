import 'dart:math' as math;
import 'dart:ui';

typedef Vec3 = ({double x, double y, double z});

Vec3 vec(double x, double y, double z) => (x: x, y: y, z: z);

extension Vec3Math on Vec3 {
  Vec3 operator +(Vec3 o) => vec(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => vec(x - o.x, y - o.y, z - o.z);
  Vec3 operator *(double s) => vec(x * s, y * s, z * s);
  double dot(Vec3 o) => x * o.x + y * o.y + z * o.z;
  double get length => math.sqrt(dot(this));
}

/// A box in model coordinates, millimetres.
class Bounds {
  const Bounds(this.min, this.max);
  final Vec3 min, max;

  Vec3 get center => (min + max) * 0.5;
  Vec3 get size => max - min;

  Bounds join(Bounds o) => Bounds(
      vec(math.min(min.x, o.min.x), math.min(min.y, o.min.y), math.min(min.z, o.min.z)),
      vec(math.max(max.x, o.max.x), math.max(max.y, o.max.y), math.max(max.z, o.max.z)));

  Iterable<Vec3> get corners sync* {
    for (var i = 0; i < 8; i++) {
      yield vec(i & 1 == 0 ? min.x : max.x, i & 2 == 0 ? min.y : max.y, i & 4 == 0 ? min.z : max.z);
    }
  }
}

enum StandardView { front, back, left, right, top, bottom, corner }

/// Parallel projection that turns around a point, with Z up as in CAD. A value:
/// every change returns a new camera.
class OrbitCamera {
  const OrbitCamera(
      {this.target = (x: 0, y: 0, z: 0),
      this.yaw = _cornerYaw,
      this.pitch = _cornerPitch,
      this.halfHeight = 100,
      this.drop = 0});

  static const _cornerYaw = math.pi / 4;
  static const _cornerPitch = 0.6154797086703873; // atan(1/√2): all three axes look equally long

  /// Model point that everything turns around.
  final Vec3 target;

  /// Around Z; 0 looks at the front (along +Y).
  final double yaw;

  /// Height of the eye; π/2 looks straight down.
  final double pitch;

  /// Millimetres from the middle to the top edge of the screen.
  final double halfHeight;

  /// How far below the middle of the screen the target is, as a share of
  /// [halfHeight]: the top of the screen is covered by the size.
  final double drop;

  /// Model point in the middle of the screen.
  Vec3 get middle => target + up * (drop * halfHeight);

  Vec3 get right => vec(math.cos(yaw), math.sin(yaw), 0);
  Vec3 get up => vec(-math.sin(yaw) * math.sin(pitch), math.cos(yaw) * math.sin(pitch), math.cos(pitch));

  /// From the model towards the eye.
  Vec3 get back => vec(math.sin(yaw) * math.cos(pitch), -math.cos(yaw) * math.cos(pitch), math.sin(pitch));

  OrbitCamera copyWith({Vec3? target, double? yaw, double? pitch, double? halfHeight, double? drop}) => OrbitCamera(
      target: target ?? this.target,
      yaw: yaw ?? this.yaw,
      pitch: pitch ?? this.pitch,
      halfHeight: halfHeight ?? this.halfHeight,
      drop: drop ?? this.drop);

  double millimetresPerPixel(Size size) => 2 * halfHeight / math.max(size.height, 1);

  OrbitCamera orbit(Offset drag) => copyWith(
      yaw: yaw - drag.dx * 0.009, pitch: (pitch + drag.dy * 0.009).clamp(-math.pi / 2, math.pi / 2));

  OrbitCamera pan(Offset drag, Size size) {
    final s = millimetresPerPixel(size);
    return copyWith(target: target - right * (drag.dx * s) + up * (drag.dy * s));
  }

  /// [factor] > 1 enlarges; the model point under [focus] stays there.
  OrbitCamera zoom(double factor, Offset focus, Size size, {required double min, required double max}) {
    final h = (halfHeight / factor).clamp(min, max);
    final before = millimetresPerPixel(size), after = before * h / halfHeight;
    final d = focus - size.center(Offset.zero);
    return copyWith(
        target: target +
            right * (d.dx * (before - after)) -
            up * (d.dy * (before - after)) +
            up * (drop * (halfHeight - h)),
        halfHeight: h);
  }

  OrbitCamera turnTo(StandardView view) {
    final (y, p) = switch (view) {
      StandardView.front => (0.0, 0.0),
      StandardView.back => (math.pi, 0.0),
      StandardView.right => (math.pi / 2, 0.0),
      StandardView.left => (-math.pi / 2, 0.0),
      StandardView.top => (0.0, math.pi / 2),
      StandardView.bottom => (0.0, -math.pi / 2),
      StandardView.corner => (_cornerYaw, _cornerPitch),
    };
    return copyWith(yaw: y, pitch: p);
  }

  /// Same direction, moved so that [box] fills the screen below [top] with a margin.
  OrbitCamera fit(Bounds box, Size size, {double top = 0}) {
    final c = box.center;
    var w = 0.0, h = 0.0;
    for (final corner in box.corners) {
      final d = corner - c;
      w = math.max(w, d.dot(right).abs());
      h = math.max(h, d.dot(up).abs());
    }
    if (size.isEmpty) return copyWith(target: c);
    final free = size.height - top;
    final half = math.max(h, w * free / size.width) * 1.12 * size.height / free;
    return copyWith(target: c, halfHeight: half > 1e-9 ? half : 1, drop: top / size.height);
  }

  /// Part of the way to [end], turning the short way round.
  OrbitCamera towards(OrbitCamera end, double t) {
    var turn = (end.yaw - yaw) % (2 * math.pi);
    if (turn > math.pi) turn -= 2 * math.pi;
    double mix(double a, double b) => a + (b - a) * t;
    return OrbitCamera(
      target: target + (end.target - target) * t,
      yaw: t >= 1 ? end.yaw : yaw + turn * t,
      pitch: mix(pitch, end.pitch),
      halfHeight: halfHeight * math.pow(end.halfHeight / halfHeight, t),
      drop: mix(drop, end.drop),
    );
  }

  Offset project(Vec3 p, Size size) {
    final d = p - middle, s = millimetresPerPixel(size);
    return size.center(Offset.zero) + Offset(d.dot(right) / s, -d.dot(up) / s);
  }

  /// The model point under [at], in the plane through [middle].
  Vec3 unproject(Offset at, Size size) {
    final d = at - size.center(Offset.zero), s = millimetresPerPixel(size);
    return middle + right * (d.dx * s) - up * (d.dy * s);
  }

  @override
  bool operator ==(Object other) =>
      other is OrbitCamera &&
      other.target == target &&
      other.yaw == yaw &&
      other.pitch == pitch &&
      other.halfHeight == halfHeight &&
      other.drop == drop;

  @override
  int get hashCode => Object.hash(target, yaw, pitch, halfHeight, drop);
}
