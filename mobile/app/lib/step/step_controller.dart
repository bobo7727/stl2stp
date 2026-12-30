import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import 'camera.dart';
import 'geometry.dart';
import 'opening_marker.dart';
import 'size_check.dart';
import 'step_scene.dart';

enum StepPhase { loading, ready, failed }

/// Limits that keep a phone usable. Memory is limited by the engine itself.
const _maxFileBytes = 300 * 1000 * 1000;
const _maxTriangles = 4 * 1000 * 1000;

/// Everything about one open STEP file that is not drawing: loading, the parts,
/// what is selected or hidden, and the camera.
class StepController extends ChangeNotifier {
  StepController(
      {required this.path,
      this.stlSize,
      StepScene Function()? openScene,
      this.marker,
      this.stallAfter = const Duration(seconds: 20)})
      : _openScene = openScene ?? NativeStepScene.open;

  final String path;
  final StepScene Function() _openScene;
  final OpeningMarker? marker;

  /// Without progress for this long, the user is offered to give up.
  final Duration stallAfter;

  static const _poll = Duration(milliseconds: 120);

  /// Triangles taken over per poll, so that the screen stays responsive.
  static const _batch = 400000;

  StepScene? _scene;
  Timer? _timer;
  bool _closed = false;

  StepPhase phase = StepPhase.loading;
  StepInfo info = const StepInfo();
  StepLoadResult? result;
  bool lowDetail = false;

  /// True when the engine has been silent for [stallAfter].
  bool stalled = false;

  /// The error came up while drawing data was made, so less detail can help.
  bool lessDetailHelps = false;

  List<StepNode> nodes = const [];

  /// Parts only, in the order of the file.
  List<StepNode> parts = const [];
  final Map<int, StepMesh> _meshes = {};
  final Map<int, Bounds> _bounds = {};
  final Set<int> _failed = {};

  int? _selected, _isolated;
  final Set<int> _hidden = {};
  bool _edges = true, _inches = false;

  final _clock = Stopwatch();
  final _silence = Stopwatch();
  Duration? firstPartAfter, readyAfter;

  // ---- loading ----

  Future<void> start({bool lowDetail = false}) async {
    _drop();
    this.lowDetail = lowDetail;
    phase = StepPhase.loading;
    info = const StepInfo();
    result = null;
    stalled = lessDetailHelps = false;
    firstPartAfter = readyAfter = null;
    userMoved = false;
    _clock
      ..reset()
      ..start();
    _silence
      ..reset()
      ..start();
    notifyListeners();
    final StepScene scene;
    try {
      scene = _scene = _openScene();
    } catch (e) {
      _finish(StepLoadResult(StepStatus.internal, '$e'));
      return;
    }
    marker?.set(path);
    _timer = Timer.periodic(_poll, (_) => _tick());
    StepLoadResult r;
    try {
      r = await scene.load(path,
          StepLoadOptions(lowDetail: lowDetail, maxFileBytes: _maxFileBytes, maxTriangles: _maxTriangles));
    } catch (e) {
      r = StepLoadResult(StepStatus.internal, '$e');
    }
    if (!identical(scene, _scene)) return; // cancelled or started again meanwhile
    marker?.clear();
    _finish(r);
  }

  void _finish(StepLoadResult r) {
    result = r;
    stalled = false;
    if (!StepStatus.usable(r.status)) {
      final memory = r.status == StepStatus.memory || r.status == StepStatus.tooLarge;
      lessDetailHelps = memory && !lowDetail && parts.isNotEmpty;
      phase = StepPhase.failed;
      // A small file can end before the first poll; the reason is in the counts.
      info = _scene?.info() ?? info;
      _drop();
      notifyListeners();
      return;
    }
    _tick();
  }

  void _tick() {
    final scene = _scene;
    if (scene == null) return;
    final before = info.activity;
    info = scene.info();
    if (nodes.isEmpty && info.nodes > 0) {
      nodes = [for (var i = 0; i < info.nodes; i++) scene.node(i)];
      parts = [for (final n in nodes) if (n.isPart) n];
      if (info.unit == 'inch') _inches = true;
    }
    var taken = 0;
    for (final part in parts) {
      if (taken > _batch) break;
      if (_meshes.containsKey(part.index) || _failed.contains(part.index)) continue;
      final state = scene.node(part.index).state;
      if (state == StepPartState.pending) continue;
      final mesh = state == StepPartState.failed ? null : scene.mesh(part.mesh);
      final bounds = mesh == null ? null : partBounds(mesh, part.transform);
      if (mesh == null || bounds == null) {
        _failed.add(part.index);
        continue;
      }
      _meshes[part.index] = mesh;
      _bounds[part.index] = bounds;
      taken += mesh.indices.length ~/ 3 + mesh.positions.length ~/ 3;
      firstPartAfter ??= _clock.elapsed;
    }
    if (!userMoved) _fitNow();
    if (info.activity != before) {
      _silence.reset();
      stalled = false;
    } else if (result == null && _silence.elapsed > stallAfter) {
      stalled = true;
    }
    if (result != null && _meshes.length + _failed.length == parts.length) {
      readyAfter = _clock.elapsed;
      phase = StepPhase.ready;
      _timer?.cancel();
    }
    notifyListeners();
  }

  void keepWaiting() {
    _silence.reset();
    stalled = false;
    notifyListeners();
  }

  /// Lets go of the file at once; the engine finishes in the background.
  void _drop() {
    _timer?.cancel();
    _scene?.close();
    _scene = null;
    nodes = parts = const [];
    _meshes.clear();
    _bounds.clear();
    _failed.clear();
    _hidden.clear();
    _selected = _isolated = null;
    generation++;
  }

  /// Counts scenes, so that the drawing layer knows when to start from nothing.
  int generation = 0;

  /// The memory of the meshes must not go away while the drawing layer copies it.
  StepScene? get scene => _scene;

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    if (result == null) marker?.clear();
    _drop();
    camera.dispose();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_closed) super.notifyListeners();
  }

  // ---- parts ----

  StepMesh? meshOf(int part) => _meshes[part];
  Bounds? boundsOf(int part) => _bounds[part];
  int get shownParts => _meshes.length;

  /// Parts of the file that cannot be drawn at all.
  bool isFailed(int part) => _failed.contains(part);

  int? get selected => _selected;
  int? get isolated => _isolated;

  bool isVisible(int part) => _isolated != null ? part == _isolated : !_hidden.contains(part);

  /// Selected among other parts: keeps its colours and gets bright edges, while
  /// the others fade. Alone on the screen, a part needs no mark.
  bool isMarked(int part) => part == _selected && part != _isolated && isVisible(part);
  bool isFaded(int part) => part != _selected && _selected != null && isMarked(_selected!);
  int get visibleParts => parts.where((n) => isVisible(n.index)).length;
  bool get allVisible => _isolated == null && _hidden.isEmpty;

  void select(int? part) {
    if (part == _selected) return;
    _selected = part;
    // Another part from the list: it is the one to look at now.
    if (_isolated != null && part != null && part != _isolated) {
      _isolated = part;
      _moveToVisible();
    }
    notifyListeners();
  }

  void isolate(int part) {
    _isolated = _selected = part;
    _hidden.remove(part);
    _moveToVisible();
    notifyListeners();
  }

  void toggleHidden(int part) {
    if (_isolated != null) {
      // Leaving "only this part": the eye means what it shows.
      final others = parts.map((n) => n.index).where((i) => i != _isolated);
      _hidden.addAll(others);
      _isolated = null;
    }
    if (!_hidden.remove(part)) {
      _hidden.add(part);
      if (_selected == part) _selected = null;
    }
    notifyListeners();
  }

  void showAll() {
    final wasAlone = _isolated != null;
    _isolated = null;
    _hidden.clear();
    if (wasAlone) _moveToVisible();
    notifyListeners();
  }

  // ---- camera ----

  final camera = ValueNotifier(const OrbitCamera());
  Size viewport = Size.zero;

  /// Height that the size covers at the top.
  double _covered = 0;

  /// The user has turned or moved the model; do not take the camera away again.
  bool userMoved = false;

  /// Set by the screen part that can animate; without one the camera jumps.
  void Function(OrbitCamera)? animate;

  void setViewport(Size size, {double covered = 0}) {
    covered = math.min(covered, size.height * 0.65); // the model needs its place on a low screen
    if (size.isEmpty || size == viewport && covered == _covered) return;
    final resized = size != viewport;
    viewport = size;
    _covered = covered;
    // A longer text for the selected part does not move the model away under the finger.
    if (!userMoved && (resized || _selected == null)) _fitNow();
  }

  Bounds? get _wholeBounds {
    final a = info.min, b = info.max;
    if (a == null || b == null) return null;
    return Bounds(vec(a[0], a[1], a[2]), vec(b[0], b[1], b[2]));
  }

  Bounds? get visibleBounds {
    if (allVisible) return _wholeBounds;
    Bounds? all;
    for (final part in parts) {
      final b = isVisible(part.index) ? _bounds[part.index] : null;
      if (b != null) all = all?.join(b) ?? b;
    }
    return all ?? _wholeBounds;
  }

  /// Everything the camera can ever see fits in this distance from its target.
  double get depth {
    final b = _wholeBounds;
    if (b == null) return 1000;
    return b.size.length + (camera.value.middle - b.center).length;
  }

  void _fitNow() {
    final box = visibleBounds;
    if (box != null && !viewport.isEmpty) camera.value = camera.value.fit(box, viewport, top: _covered);
  }

  void _moveToVisible() {
    final box = visibleBounds;
    if (box != null && !viewport.isEmpty) moveTo(camera.value.fit(box, viewport, top: _covered));
  }

  void moveTo(OrbitCamera goal) {
    final a = animate;
    a != null ? a(goal) : camera.value = goal;
  }

  /// Back to the first view of everything that is visible.
  void resetView() => _lookFrom(StandardView.corner);

  void lookFrom(StandardView view) => _lookFrom(view);

  void _lookFrom(StandardView view) {
    final box = visibleBounds;
    final turned = camera.value.turnTo(view);
    userMoved = view != StandardView.corner;
    moveTo(box == null ? turned : turned.fit(box, viewport, top: _covered));
  }

  void zoomBy(double factor, Offset focus) {
    final size = _wholeBounds?.size.length ?? 1000;
    userMoved = true;
    camera.value = camera.value.zoom(factor, focus, viewport, min: math.max(size * 1e-4, 1e-6), max: size * 5);
  }

  void tapAt(Offset at) {
    if (parts.length < 2) return; // nothing to choose from
    final hit = pickPart(camera.value, camera.value.unproject(at, viewport), [
      for (final part in parts)
        if (isVisible(part.index))
          if (_meshes[part.index] case final StepMesh mesh)
            (index: part.index, mesh: mesh, transform: part.transform, bounds: _bounds[part.index]!)
    ]);
    select(hit);
  }

  // ---- display ----

  bool get edges => _edges;
  set edges(bool v) {
    _edges = v;
    notifyListeners();
  }

  bool get inches => _inches;
  set inches(bool v) {
    _inches = v;
    notifyListeners();
  }

  /// The file does not say its unit, so millimetres are a guess.
  bool get unitUnknown => nodes.isNotEmpty && info.unit.isEmpty;

  /// Outline of the selected part, else of the whole file. Millimetres.
  Vec3? get size => (_selected == null ? _wholeBounds : _bounds[_selected])?.size;

  /// Size of the STL that this file was made from; null for any other file.
  final List<double>? stlSize;

  /// Whether both have the same size, once the whole file is there.
  SizeCheck? get sizeCheck {
    final stl = stlSize, step = _wholeBounds?.size;
    if (stl == null || step == null || phase != StepPhase.ready) return null;
    return SizeCheck(stl, [step.x, step.y, step.z]);
  }

  /// For test builds only.
  Map<String, Object> diagnostics() {
    double seconds(Duration? d) => d == null ? -1 : (d.inMilliseconds / 100).round() / 10;
    double round(double v) => (v * 10).round() / 10;
    int bytes = -1;
    try {
      bytes = File(path).lengthSync();
    } catch (_) {}
    return {
      'file': p.basename(path),
      'file MB': round(bytes / 1e6),
      'schema': info.schema,
      'unit': info.unit,
      'status': result?.status ?? 'loading',
      'low detail': lowDetail,
      'first part s': seconds(firstPartAfter),
      'all parts s': seconds(readyAfter),
      'engine s (check / read / convert / mesh)':
          [info.secondsCheck, info.secondsRead, info.secondsConvert, info.secondsMesh].map(round).join(' / '),
      'peak memory MB': round(info.peakMemoryBytes / 1e6),
      'parts': info.parts,
      'parts failed': info.partsFailed,
      'triangles': info.trianglesDisplayed,
      'triangles in memory': info.triangles,
      'faces': info.faces,
      'faces missing': info.facesMissing,
    };
  }
}

/// A small length, never rounded to nothing: two digits that count.
String formatDifference(double mm, {required bool inches}) {
  final v = inches ? mm / 25.4 : mm;
  return v == 0 || v.abs() >= 0.1 ? formatLength(mm, inches: inches) : double.parse(v.toStringAsPrecision(2)).toString();
}

/// Length for people: 3 decimals for inches, 2 for millimetres, no useless zeros.
String formatLength(double mm, {required bool inches}) {
  final v = inches ? mm / 25.4 : mm;
  var s = v.toStringAsFixed(inches ? 3 : 2);
  s = s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
  return s == '-0' ? '0' : s;
}
