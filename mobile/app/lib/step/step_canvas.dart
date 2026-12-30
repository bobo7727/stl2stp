import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';

import '../theme/tokens.dart';
import 'camera.dart';
import 'software_canvas.dart';
import 'step_controller.dart';
import 'step_scene.dart';

/// The model with its gestures: one finger turns, two fingers move and zoom, a
/// tap selects a part. Gestures and camera are the same everywhere; only the
/// drawing below differs (SceneKit on iOS, [SoftwareCanvas] elsewhere).
class StepCanvas extends StatefulWidget {
  const StepCanvas({super.key, required this.controller, this.covered});
  final StepController controller;

  /// Height at the top that something else covers, asked after every layout.
  final double Function()? covered;

  @override
  State<StepCanvas> createState() => _StepCanvasState();
}

class _StepCanvasState extends State<StepCanvas> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
  OrbitCamera? _from, _to;
  double _lastScale = 1;

  StepController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.animate = _animate;
    _move.addListener(() {
      final from = _from, to = _to;
      if (from != null && to != null) _c.camera.value = from.towards(to, Curves.easeInOut.transform(_move.value));
    });
  }

  @override
  void dispose() {
    _c.animate = null;
    _move.dispose();
    super.dispose();
  }

  void _animate(OrbitCamera goal) {
    _from = _c.camera.value;
    _to = goal;
    _move.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      // Not during build: the camera notifies its listeners.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _c.setViewport(size, covered: widget.covered?.call() ?? 0);
      });
      return Listener(
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) _c.zoomBy(e.scrollDelta.dy > 0 ? 0.9 : 1 / 0.9, e.localPosition);
        },
        child: GestureDetector(
          key: const Key('stepCanvas'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _c.tapAt(d.localPosition),
          onScaleStart: (_) {
            _move.stop();
            _lastScale = 1;
          },
          onScaleUpdate: (d) {
            _c.userMoved = true;
            if (d.pointerCount < 2) {
              _c.camera.value = _c.camera.value.orbit(d.focalPointDelta);
            } else {
              _c.camera.value = _c.camera.value.pan(d.focalPointDelta, size);
              _c.zoomBy(d.scale / _lastScale, d.localFocalPoint);
              _lastScale = d.scale;
            }
          },
          // The drawing never takes part in gestures.
          child: IgnorePointer(
            child: Platform.isIOS ? SceneKitCanvas(controller: _c) : SoftwareCanvas(controller: _c),
          ),
        ),
      );
    });
  }
}

/// Counted by the native view, for the test page.
class FrameStats {
  const FrameStats(this.frames, this.longestMs);
  final int frames;
  final double longestMs;
}

/// Sends what [StepController] knows to the native SceneKit view
/// (ios/Runner/StepView.swift). The view copies the triangles straight from the
/// engine's memory into graphics memory; they never pass through Dart.
class SceneKitCanvas extends StatefulWidget {
  const SceneKitCanvas({super.key, required this.controller});
  final StepController controller;

  @override
  State<SceneKitCanvas> createState() => SceneKitCanvasState();
}

class SceneKitCanvasState extends State<SceneKitCanvas> {
  MethodChannel? _channel;
  int _generation = -1;
  final _sent = <int>{};
  final _states = <int, int>{};
  Object? _style;

  StepController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_sync);
    _c.camera.addListener(_sendCamera);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void dispose() {
    _c.removeListener(_sync);
    _c.camera.removeListener(_sendCamera);
    super.dispose();
  }

  Future<Object?> _call(String method, [Object? arguments]) async {
    try {
      return await _channel?.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null; // the view is already gone
    }
  }

  /// Frames drawn since the last call.
  Future<FrameStats> takeStats() async {
    final m = await _call('stats') as Map?;
    return FrameStats(m?['frames'] as int? ?? 0, m?['longestMs'] as double? ?? 0);
  }

  void _created(int id) {
    _channel = MethodChannel('stl2stp/step_view_$id');
    _generation = -1; // a new view knows nothing
    _sync();
  }

  void _sync() {
    if (_channel == null || !mounted) return;
    if (_generation != _c.generation) {
      _generation = _c.generation;
      _sent.clear();
      _states.clear();
      _style = null;
      unawaited(_call('clear'));
    }
    final t = Tokens.of(context);
    final style = (_c.edges, t);
    if (style != _style) {
      _style = style;
      unawaited(_call('style', {
        'edges': _c.edges,
        'top': t.viewerTop.toARGB32(),
        'bottom': t.viewerBottom.toARGB32(),
        'accent': t.accent.toARGB32(),
        'line': t.modelEdge.toARGB32(),
        'fade': t.viewerFade.toARGB32(),
      }));
    }
    final added = [for (final n in _c.parts) if (!_sent.contains(n.index) && _c.meshOf(n.index) != null) n];
    if (added.isNotEmpty) _add(added);
    final changed = Int32List.fromList([
      for (final id in _sent)
        if (_stateOf(id) != (_states[id] ?? 0)) ...[id, _states[id] = _stateOf(id)]
    ]);
    if (changed.isNotEmpty) unawaited(_call('states', changed));
    _sendCamera();
  }

  /// 0 = normal, 1 = selected, 2 = hidden, 3 = faded because another one is selected
  int _stateOf(int part) => !_c.isVisible(part) ? 2 : (_c.isMarked(part) ? 1 : (_c.isFaded(part) ? 3 : 0));

  Future<void> _add(List<StepNode> parts) async {
    final scene = _c.scene;
    if (scene == null) return;
    _sent.addAll(parts.map((n) => n.index));
    scene.hold(); // until the native side has copied everything
    try {
      await _call('add', [for (final n in parts) _describe(n, _c.meshOf(n.index)!)]);
    } finally {
      scene.release();
    }
  }

  static Map<String, Object> _describe(StepNode n, StepMesh m) => {
        'id': n.index,
        'mesh': n.mesh, // repeated parts share one copy
        'transform': Float64List.fromList(n.transform),
        'positions': m.positionsAddress,
        'normals': m.normalsAddress,
        'vertices': m.positions.length ~/ 3,
        'indices': m.indicesAddress,
        'ranges': Int64List.fromList([
          for (final r in m.ranges) ...[r.firstIndex, r.indexCount, r.color ?? n.color]
        ]),
        'edges': m.edgesAddress,
        'edgeVertices': m.edges.length ~/ 3,
      };

  void _sendCamera() {
    if (_channel == null) return;
    final c = _c.camera.value;
    final r = c.right, u = c.up, b = c.back, m = c.middle;
    unawaited(_call('camera', Float64List.fromList(
        [r.x, r.y, r.z, u.x, u.y, u.z, b.x, b.y, b.z, m.x, m.y, m.z, c.halfHeight, _c.depth])));
  }

  @override
  Widget build(BuildContext context) => UiKitView(
        viewType: 'stl2stp/step_view',
        onPlatformViewCreated: _created,
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        creationParamsCodec: const StandardMessageCodec(),
      );
}
