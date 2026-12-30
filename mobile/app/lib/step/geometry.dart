import 'dart:math' as math;

import 'camera.dart';
import 'step_scene.dart';

Vec3 transformPoint(List<double> m, double x, double y, double z) => vec(m[0] * x + m[1] * y + m[2] * z + m[3],
    m[4] * x + m[5] * y + m[6] * z + m[7], m[8] * x + m[9] * y + m[10] * z + m[11]);

/// Exact outline of a part in model coordinates; null if it has no triangles.
Bounds? partBounds(StepMesh mesh, List<double> m) {
  final p = mesh.positions;
  if (p.isEmpty) return null;
  var x0 = double.infinity, y0 = double.infinity, z0 = double.infinity;
  var x1 = -double.infinity, y1 = -double.infinity, z1 = -double.infinity;
  for (var i = 0; i < p.length; i += 3) {
    final a = p[i], b = p[i + 1], c = p[i + 2];
    final x = m[0] * a + m[1] * b + m[2] * c + m[3];
    final y = m[4] * a + m[5] * b + m[6] * c + m[7];
    final z = m[8] * a + m[9] * b + m[10] * c + m[11];
    if (x < x0) x0 = x;
    if (x > x1) x1 = x;
    if (y < y0) y0 = y;
    if (y > y1) y1 = y;
    if (z < z0) z0 = z;
    if (z > z1) z1 = z;
  }
  return Bounds(vec(x0, y0, z0), vec(x1, y1, z1));
}

/// Distance from [origin] along [direction] to the box, or null if it misses.
double? _rayBox(Bounds b, Vec3 origin, Vec3 direction) {
  var near = -double.infinity, far = double.infinity;
  for (final (o, d, lo, hi) in [
    (origin.x, direction.x, b.min.x, b.max.x),
    (origin.y, direction.y, b.min.y, b.max.y),
    (origin.z, direction.z, b.min.z, b.max.z),
  ]) {
    if (d.abs() < 1e-12) {
      if (o < lo || o > hi) return null;
    } else {
      final a = (lo - o) / d, c = (hi - o) / d;
      near = math.max(near, math.min(a, c));
      far = math.min(far, math.max(a, c));
    }
  }
  return near <= far ? near : null;
}

/// Distance from [origin] along [direction] to the first triangle of the part.
/// The ray is moved into part coordinates, which keeps the distance the same.
double? _rayMesh(StepMesh mesh, List<double> m, Vec3 origin, Vec3 direction, double limit) {
  final a = m[0], b = m[1], c = m[2], d = m[4], e = m[5], f = m[6], g = m[8], h = m[9], i = m[10];
  final det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
  if (det.abs() < 1e-15) return null;
  Vec3 inverse(double x, double y, double z) => vec(
      ((e * i - f * h) * x + (c * h - b * i) * y + (b * f - c * e) * z) / det,
      ((f * g - d * i) * x + (a * i - c * g) * y + (c * d - a * f) * z) / det,
      ((d * h - e * g) * x + (b * g - a * h) * y + (a * e - b * d) * z) / det);
  final o = inverse(origin.x - m[3], origin.y - m[7], origin.z - m[11]);
  final r = inverse(direction.x, direction.y, direction.z);
  final p = mesh.positions, idx = mesh.indices;
  double? best;
  for (var t = 0; t + 2 < idx.length; t += 3) {
    final v0 = idx[t] * 3, v1 = idx[t + 1] * 3, v2 = idx[t + 2] * 3;
    final x0 = p[v0], y0 = p[v0 + 1], z0 = p[v0 + 2];
    final e1x = p[v1] - x0, e1y = p[v1 + 1] - y0, e1z = p[v1 + 2] - z0;
    final e2x = p[v2] - x0, e2y = p[v2 + 1] - y0, e2z = p[v2 + 2] - z0;
    final px = r.y * e2z - r.z * e2y, py = r.z * e2x - r.x * e2z, pz = r.x * e2y - r.y * e2x;
    final k = e1x * px + e1y * py + e1z * pz;
    if (k == 0) continue;
    final sx = o.x - x0, sy = o.y - y0, sz = o.z - z0;
    final u = (sx * px + sy * py + sz * pz) / k;
    if (u < 0 || u > 1) continue;
    final qx = sy * e1z - sz * e1y, qy = sz * e1x - sx * e1z, qz = sx * e1y - sy * e1x;
    final v = (r.x * qx + r.y * qy + r.z * qz) / k;
    if (v < 0 || u + v > 1) continue;
    final hit = (e2x * qx + e2y * qy + e2z * qz) / k;
    if (hit < (best ?? limit)) best = hit;
  }
  return best;
}

/// The part that is in front at a point of the screen.
int? pickPart(OrbitCamera camera, Vec3 under,
    Iterable<({int index, StepMesh mesh, List<double> transform, Bounds bounds})> parts) {
  final direction = camera.back * -1;
  final boxes = [
    for (final p in parts)
      if (_rayBox(p.bounds, under, direction) case final double near) (near: near, part: p)
  ]..sort((a, b) => a.near.compareTo(b.near));
  int? found;
  var best = double.infinity;
  for (final b in boxes) {
    if (b.near > best) break;
    final hit = _rayMesh(b.part.mesh, b.part.transform, under, direction, best);
    if (hit != null) {
      best = hit;
      found = b.part.index;
    }
  }
  return found;
}
