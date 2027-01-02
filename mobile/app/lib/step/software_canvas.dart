import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import 'camera.dart';
import 'geometry.dart';
import 'step_controller.dart';

/// Draws the model without a graphics chip. For desktop development and tests:
/// shipped iOS builds use SceneKit. Slow above a few 100,000 triangles.
class SoftwareCanvas extends StatefulWidget {
  const SoftwareCanvas({super.key, required this.controller});
  final StepController controller;

  @override
  State<SoftwareCanvas> createState() => _SoftwareCanvasState();
}

class _SoftwareCanvasState extends State<SoftwareCanvas> {
  ui.Image? _image;
  bool _busy = false, _again = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_draw);
    widget.controller.camera.addListener(_draw);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _draw();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_draw);
    widget.controller.camera.removeListener(_draw);
    _image?.dispose();
    super.dispose();
  }

  Future<void> _draw() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    do {
      _again = false;
      final size = widget.controller.viewport;
      if (!mounted || size.isEmpty) break;
      final ratio = math.min(MediaQuery.devicePixelRatioOf(context), math.sqrt(1.2e6 / (size.width * size.height)));
      final w = (size.width * ratio).round(), h = (size.height * ratio).round();
      final pixels = renderStep(widget.controller, Tokens.of(context), w, h);
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(pixels.buffer.asUint8List(), w, h, ui.PixelFormat.bgra8888, done.complete);
      final image = await done.future;
      if (!mounted) {
        image.dispose();
        break;
      }
      setState(() {
        _image?.dispose();
        _image = image;
      });
    } while (_again);
    _busy = false;
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(child: RawImage(image: _image, fit: BoxFit.fill));
}

/// The visible parts as 0xAARRGGBB pixels.
Uint32List renderStep(StepController c, Tokens t, int w, int h) {
  final pixels = Uint32List(w * h), depth = Float32List(w * h)..fillRange(0, w * h, -double.infinity);
  int channel(double a, double b, double k) => ((a + (b - a) * k) * 255).round();
  for (var y = 0; y < h; y++) {
    final k = y / h, a = t.viewerTop, b = t.viewerBottom;
    pixels.fillRange(y * w, (y + 1) * w,
        0xFF000000 | channel(a.r, b.r, k) << 16 | channel(a.g, b.g, k) << 8 | channel(a.b, b.b, k));
  }
  final cam = c.camera.value;
  final size = Size(w.toDouble(), h.toDouble());
  final middle = cam.middle, right = cam.right, up = cam.up, back = cam.back;
  final scale = 1 / cam.millimetresPerPixel(size);
  final light = right * -0.3 + up * 0.45 + back * 0.84;
  final lift = c.depth * 0.002;
  for (final part in c.parts) {
    final mesh = c.meshOf(part.index);
    if (mesh == null || !c.isVisible(part.index)) continue;
    final p = mesh.positions, count = p.length ~/ 3;
    final sx = Float32List(count), sy = Float32List(count), sz = Float32List(count);
    void project(Float32List from, int i, Float32List x, Float32List y, Float32List z) {
      final d = transformPoint(part.transform, from[i * 3], from[i * 3 + 1], from[i * 3 + 2]) - middle;
      x[i] = w / 2 + d.dot(right) * scale;
      y[i] = h / 2 - d.dot(up) * scale;
      z[i] = d.dot(back);
    }

    for (var i = 0; i < count; i++) {
      project(p, i, sx, sy, sz);
    }
    final m = part.transform, idx = mesh.indices;
    for (final range in mesh.ranges) {
      var color = Color(range.color ?? part.color);
      if (c.isFaded(part.index)) color = Color.lerp(color, t.viewerFade, 0.72)!;
      for (var i = range.firstIndex; i < range.firstIndex + range.indexCount; i += 3) {
        final a = idx[i], b = idx[i + 1], e = idx[i + 2];
        final n = mesh.normals;
        final nx = n[a * 3] + n[b * 3] + n[e * 3], ny = n[a * 3 + 1] + n[b * 3 + 1] + n[e * 3 + 1];
        final nz = n[a * 3 + 2] + n[b * 3 + 2] + n[e * 3 + 2];
        final world = vec(m[0] * nx + m[1] * ny + m[2] * nz, m[4] * nx + m[5] * ny + m[6] * nz, m[8] * nx + m[9] * ny + m[10] * nz);
        final shade = 0.45 + 0.55 * (world.dot(light) / math.max(world.length, 1e-9)).abs();
        int part8(double v) => (v * shade * 255).round().clamp(0, 255);
        final argb = 0xFF000000 | part8(color.r) << 16 | part8(color.g) << 8 | part8(color.b);
        _triangle(pixels, depth, w, h, sx[a], sy[a], sz[a], sx[b], sy[b], sz[b], sx[e], sy[e], sz[e], argb);
      }
    }
    if (!c.edges && !c.isMarked(part.index)) continue;
    final edges = mesh.edges, ends = edges.length ~/ 3;
    final ex = Float32List(ends), ey = Float32List(ends), ez = Float32List(ends);
    for (var i = 0; i < ends; i++) {
      project(edges, i, ex, ey, ez);
    }
    final line = (c.isMarked(part.index)
            ? t.accent
            : c.isFaded(part.index)
                ? Color.lerp(t.modelEdge, t.viewerFade, 0.72)!
                : t.modelEdge)
        .toARGB32();
    for (var i = 0; i + 1 < ends; i += 2) {
      final steps = math.max((ex[i + 1] - ex[i]).abs(), (ey[i + 1] - ey[i]).abs()).ceil();
      if (steps > 4 * (w + h)) continue;
      for (var s = 0; s <= steps; s++) {
        final k = steps == 0 ? 0.0 : s / steps;
        final x = (ex[i] + (ex[i + 1] - ex[i]) * k).round(), y = (ey[i] + (ey[i + 1] - ey[i]) * k).round();
        if (x < 0 || y < 0 || x >= w || y >= h) continue;
        final z = ez[i] + (ez[i + 1] - ez[i]) * k + lift;
        if (z >= depth[y * w + x]) pixels[y * w + x] = line;
      }
    }
  }
  return pixels;
}

void _triangle(Uint32List pixels, Float32List depth, int w, int h, double x0, double y0, double z0, double x1,
    double y1, double z1, double x2, double y2, double z2, int color) {
  final area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
  if (area.abs() < 1e-9) return;
  final left = math.max(0, math.min(x0, math.min(x1, x2)).floor()), top = math.max(0, math.min(y0, math.min(y1, y2)).floor());
  final rightEnd = math.min(w - 1, math.max(x0, math.max(x1, x2)).ceil());
  final bottom = math.min(h - 1, math.max(y0, math.max(y1, y2)).ceil());
  for (var y = top; y <= bottom; y++) {
    for (var x = left; x <= rightEnd; x++) {
      final px = x + 0.5, py = y + 0.5;
      final b = ((px - x0) * (y2 - y0) - (x2 - x0) * (py - y0)) / area;
      final c = ((x1 - x0) * (py - y0) - (px - x0) * (y1 - y0)) / area;
      if (b < 0 || c < 0 || b + c > 1) continue;
      final z = z0 + (z1 - z0) * b + (z2 - z0) * c, at = y * w + x;
      if (z > depth[at]) {
        depth[at] = z;
        pixels[at] = color;
      }
    }
  }
}
