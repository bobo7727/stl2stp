import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/ffi/native_library.dart';
import '../core/ffi/scene_bindings.dart';

/// Results of loading a STEP file (stl2stp_status in the C header).
abstract final class StepStatus {
  static const ok = 0;
  static const partial = 1;
  static const argument = -1;
  static const io = -2;
  static const format = -3;
  static const empty = -4;
  static const cancelled = -5;
  static const occt = -6;
  static const memory = -7;
  static const internal = -8;
  static const truncated = -9;
  static const tooLarge = -10;
  static const busy = -12;

  static bool usable(int status) => status == ok || status == partial;
}

enum StepStage { waiting, checking, reading, converting, meshing, finished }

/// State of a load at one moment.
class StepInfo {
  const StepInfo({
    this.stage = StepStage.waiting,
    this.progress = 0,
    this.activity = 0,
    this.nodes = 0,
    this.parts = 0,
    this.partsReady = 0,
    this.partsFailed = 0,
    this.partsWithoutSurfaces = 0,
    this.externalFilesMissing = 0,
    this.faces = 0,
    this.facesMissing = 0,
    this.triangles = 0,
    this.trianglesDisplayed = 0,
    this.colorsMissing = false,
    this.hasAnnotations = false,
    this.curved = false,
    this.min,
    this.max,
    this.unit = '',
    this.schema = '',
    this.secondsCheck = 0,
    this.secondsRead = 0,
    this.secondsConvert = 0,
    this.secondsMesh = 0,
    this.secondsMost = 0,
    this.peakMemoryBytes = 0,
  });

  final StepStage stage;
  final double progress;

  /// Changes while the engine is making progress.
  final int activity;
  final int nodes, parts, partsReady, partsFailed, partsWithoutSurfaces, externalFilesMissing;
  final int faces, facesMissing, triangles, trianglesDisplayed;
  final bool colorsMissing, hasAnnotations, curved;

  /// Outline in millimetres; an estimate while loading.
  final List<double>? min, max;

  /// Unit written in the file ("millimetre", "inch", ...), empty if there is none.
  final String unit;
  final String schema;
  final double secondsCheck, secondsRead, secondsConvert, secondsMesh, secondsMost;
  final int peakMemoryBytes;
}

enum StepPartState { pending, ready, failed }

/// A part or an assembly of the file.
class StepNode {
  const StepNode({
    required this.index,
    required this.name,
    required this.parent,
    required this.mesh,
    required this.transform,
    required this.color,
    this.state = StepPartState.ready,
  });

  final int index;
  final String name;

  /// Index of the parent assembly, -1 at the top.
  final int parent;

  /// -1 for an assembly.
  final int mesh;

  /// 3 rows of 4: part to model coordinates, millimetres.
  final List<double> transform;

  /// 0xAARRGGBB
  final int color;
  final StepPartState state;

  bool get isPart => mesh >= 0;
}

/// Triangles that share a colour.
class StepRange {
  const StepRange(this.firstIndex, this.indexCount, this.color);
  final int firstIndex, indexCount;

  /// 0xAARRGGBB, or null for the colour of the part.
  final int? color;
}

/// Triangles and edges of one part, in part coordinates. The lists are views of
/// the engine's memory: do not use them after the scene is closed.
class StepMesh {
  const StepMesh({
    required this.positions,
    required this.normals,
    required this.indices,
    required this.ranges,
    required this.edges,
    this.positionsAddress = 0,
    this.normalsAddress = 0,
    this.indicesAddress = 0,
    this.edgesAddress = 0,
  });

  final Float32List positions, normals, edges;
  final Uint32List indices;
  final List<StepRange> ranges;

  /// Where the lists are, for the native drawing layer (0 in tests).
  final int positionsAddress, normalsAddress, indicesAddress, edgesAddress;
}

class StepLoadResult {
  const StepLoadResult(this.status, this.message);
  final int status;

  /// English text of the engine, for the details.
  final String message;
}

class StepLoadOptions {
  const StepLoadOptions({this.lowDetail = false, this.maxFileBytes = 0, this.maxTriangles = 0, this.maxMemoryBytes = 0});
  final bool lowDetail;
  final int maxFileBytes, maxTriangles, maxMemoryBytes;
}

/// One STEP file being read. Everything except [load] returns at once and also
/// works while the file is loading.
abstract class StepScene {
  Future<StepLoadResult> load(String path, StepLoadOptions options);
  StepInfo info();
  StepNode node(int index);

  /// Null while the part is not ready.
  StepMesh? mesh(int index);

  /// The memory stays valid until every hold is released.
  void hold();
  void release();

  /// Returns at once. A load that is still running stops by itself and its
  /// result is dropped.
  void close();
}

/// The real engine through dart:ffi. [load] blocks an isolate of its own.
class NativeStepScene implements StepScene {
  NativeStepScene._(this._path, this._api, this._scene);

  /// Throws if the engine is missing or was built without STEP support.
  factory NativeStepScene.open() {
    final path = resolveCoreLibraryPath();
    final api = SceneBindings(_library(path));
    final scene = api.create();
    if (scene == nullptr) throw StateError('stl2stp_scene_create failed');
    return NativeStepScene._(path, api, scene);
  }

  static DynamicLibrary _library(String? path) => path == null ? DynamicLibrary.process() : DynamicLibrary.open(path);

  final String? _path;
  final SceneBindings _api;
  final Pointer<Void> _scene;
  int _holds = 0;
  bool _closed = false, _destroyed = false;

  @override
  Future<StepLoadResult> load(String path, StepLoadOptions options) async {
    final library = _path;
    final address = _scene.address;
    // The isolate may not have started yet when the user leaves again, so the
    // scene must outlive this call; close() cancels it meanwhile.
    hold();
    try {
      final status = await _runLoad(library, address, path, options);
      return StepLoadResult(status, _api.error(_scene).toDartString());
    } finally {
      release();
    }
  }

  /// Static, so that the isolate gets only these values and not this object.
  static Future<int> _runLoad(String? library, int address, String path, StepLoadOptions options) =>
      Isolate.run(() {
        final api = SceneBindings(_library(library));
        final native = path.toNativeUtf8();
        final o = calloc<Stl2StpSceneOptions>();
        try {
          o.ref = api.defaultOptions();
          if (options.lowDetail) {
            o.ref.linearDeflection *= 4;
            o.ref.angularDeflection *= 2.3;
          }
          o.ref.maxFileBytes = options.maxFileBytes;
          o.ref.maxTriangles = options.maxTriangles;
          if (options.maxMemoryBytes > 0) o.ref.maxMemoryBytes = options.maxMemoryBytes;
          return api.load(Pointer.fromAddress(address), native, o);
        } finally {
          calloc.free(o);
          calloc.free(native);
        }
      });

  @override
  StepInfo info() {
    if (_closed) return const StepInfo();
    final p = calloc<Stl2StpSceneInfo>();
    try {
      _api.getInfo(_scene, p);
      final i = p.ref;
      List<double> vector(Array<Double> a) => [a[0], a[1], a[2]];
      return StepInfo(
        stage: StepStage.values[i.stage],
        progress: i.progress,
        activity: i.activity,
        nodes: i.nodes,
        parts: i.parts,
        partsReady: i.partsReady,
        partsFailed: i.partsFailed,
        partsWithoutSurfaces: i.partsWithoutSurfaces,
        externalFilesMissing: i.externalFilesMissing,
        faces: i.faces,
        facesMissing: i.facesMissing,
        triangles: i.triangles,
        trianglesDisplayed: i.trianglesDisplayed,
        colorsMissing: i.colorsMissing != 0,
        hasAnnotations: i.hasAnnotations != 0,
        curved: i.hasCurvedFaces != 0,
        min: i.hasBounds == 0 ? null : vector(i.minimum),
        max: i.hasBounds == 0 ? null : vector(i.maximum),
        unit: i.lengthUnit == nullptr ? '' : i.lengthUnit.toDartString(),
        schema: i.schema == nullptr ? '' : i.schema.toDartString(),
        secondsCheck: i.secondsCheck,
        secondsRead: i.secondsRead,
        secondsConvert: i.secondsConvert,
        secondsMesh: i.secondsMesh,
        secondsMost: i.secondsMost,
        peakMemoryBytes: i.peakMemoryBytes,
      );
    } finally {
      calloc.free(p);
    }
  }

  static int _argb(Array<Uint8> c) => c[3] << 24 | c[0] << 16 | c[1] << 8 | c[2];

  @override
  StepNode node(int index) {
    if (_closed) throw StateError('scene closed');
    final p = calloc<Stl2StpSceneNode>();
    try {
      final status = _api.getNode(_scene, index, p);
      if (status < 0) throw StateError('stl2stp_scene_get_node: $status');
      final n = p.ref;
      return StepNode(
        index: index,
        name: n.name == nullptr ? '' : n.name.toDartString(),
        parent: n.parent,
        mesh: n.mesh,
        transform: [for (var i = 0; i < 12; i++) n.transform[i]],
        color: _argb(n.color),
        state: StepPartState.values[n.state],
      );
    } finally {
      calloc.free(p);
    }
  }

  @override
  StepMesh? mesh(int index) {
    if (_closed) return null;
    final p = calloc<Stl2StpSceneMesh>();
    try {
      if (_api.getMesh(_scene, index, p) < 0) return null;
      final m = p.ref;
      Float32List floats(Pointer<Float> at, int vertices) =>
          vertices == 0 ? Float32List(0) : at.asTypedList(vertices * 3);
      return StepMesh(
        positions: floats(m.positions, m.vertexCount),
        normals: floats(m.normals, m.vertexCount),
        indices: m.indexCount == 0 ? Uint32List(0) : m.indices.asTypedList(m.indexCount),
        ranges: [
          for (var i = 0; i < m.rangeCount; i++)
            StepRange((m.ranges + i).ref.firstIndex, (m.ranges + i).ref.indexCount,
                (m.ranges + i).ref.useNodeColor != 0 ? null : _argb((m.ranges + i).ref.color)),
        ],
        edges: floats(m.edgePositions, m.edgeVertexCount),
        positionsAddress: m.positions.address,
        normalsAddress: m.normals.address,
        indicesAddress: m.indices.address,
        edgesAddress: m.edgePositions.address,
      );
    } finally {
      calloc.free(p);
    }
  }

  @override
  void hold() => _holds++;

  @override
  void release() {
    _holds--;
    _destroyIfUnused();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _api.cancel(_scene);
    _destroyIfUnused();
  }

  void _destroyIfUnused() {
    if (!_closed || _destroyed || _holds > 0) return;
    _destroyed = true;
    _api.destroy(_scene);
  }
}
