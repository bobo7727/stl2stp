// dart:ffi bindings for the stl2stp_scene_* part of core/include/stl2stp/stl2stp.h.
// Keep the fields in the order of the header.
import 'dart:ffi';

import 'package:ffi/ffi.dart';

final class Stl2StpSceneOptions extends Struct {
  @Double()
  external double linearDeflection;
  @Double()
  external double angularDeflection;
  @Uint64()
  external int maxFileBytes;
  @Uint64()
  external int maxMemoryBytes;
  @Uint64()
  external int maxTriangles;
  @Int32()
  external int threads;
}

final class Stl2StpSceneInfo extends Struct {
  @Int32()
  external int stage;
  @Double()
  external double progress;
  @Uint64()
  external int activity;
  @Uint32()
  external int nodes;
  @Uint32()
  external int meshes;
  @Uint32()
  external int parts;
  @Uint32()
  external int partsReady;
  @Uint32()
  external int partsFailed;
  @Uint32()
  external int partsWithoutSurfaces;
  @Uint32()
  external int externalFilesMissing;
  @Uint64()
  external int faces;
  @Uint64()
  external int facesMissing;
  @Uint64()
  external int triangles;
  @Uint64()
  external int trianglesDisplayed;
  @Int32()
  external int colorsMissing;
  @Int32()
  external int hasAnnotations;
  @Int32()
  external int hasCurvedFaces;
  @Int32()
  external int hasBounds;
  @Array(3)
  external Array<Double> minimum;
  @Array(3)
  external Array<Double> maximum;
  external Pointer<Utf8> lengthUnit;
  external Pointer<Utf8> schema;
  @Double()
  external double secondsCheck;
  @Double()
  external double secondsRead;
  @Double()
  external double secondsConvert;
  @Double()
  external double secondsMesh;
  @Double()
  external double secondsMost;
  @Uint64()
  external int peakMemoryBytes;
}

final class Stl2StpSceneNode extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int parent;
  @Int32()
  external int mesh;
  @Array(12)
  external Array<Double> transform;
  @Array(4)
  external Array<Uint8> color;
  @Int32()
  external int hasColor;
  @Int32()
  external int state;
}

final class Stl2StpSceneRange extends Struct {
  @Array(4)
  external Array<Uint8> color;
  @Int32()
  external int useNodeColor;
  @Uint32()
  external int firstIndex;
  @Uint32()
  external int indexCount;
}

final class Stl2StpSceneMesh extends Struct {
  external Pointer<Float> positions;
  external Pointer<Float> normals;
  @Uint32()
  external int vertexCount;
  external Pointer<Uint32> indices;
  @Uint32()
  external int indexCount;
  external Pointer<Stl2StpSceneRange> ranges;
  @Uint32()
  external int rangeCount;
  external Pointer<Float> edgePositions;
  @Uint32()
  external int edgeVertexCount;
  @Uint64()
  external int faces;
  @Uint64()
  external int facesMissing;
}

typedef _LoadNative = Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Stl2StpSceneOptions>);
typedef SceneLoad = int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Stl2StpSceneOptions>);

/// Function lookups for reading STEP files into triangles.
class SceneBindings {
  SceneBindings(DynamicLibrary lib)
      : defaultOptions = lib.lookupFunction<Stl2StpSceneOptions Function(), Stl2StpSceneOptions Function()>(
            'stl2stp_default_scene_options'),
        create = lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('stl2stp_scene_create'),
        load = lib.lookupFunction<_LoadNative, SceneLoad>('stl2stp_scene_load'),
        cancel = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('stl2stp_scene_cancel'),
        destroy = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('stl2stp_scene_destroy'),
        error = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>), Pointer<Utf8> Function(Pointer<Void>)>(
            'stl2stp_scene_error'),
        getInfo = lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Stl2StpSceneInfo>),
            int Function(Pointer<Void>, Pointer<Stl2StpSceneInfo>)>('stl2stp_scene_get_info'),
        getNode = lib.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Stl2StpSceneNode>),
            int Function(Pointer<Void>, int, Pointer<Stl2StpSceneNode>)>('stl2stp_scene_get_node'),
        getMesh = lib.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Stl2StpSceneMesh>),
            int Function(Pointer<Void>, int, Pointer<Stl2StpSceneMesh>)>('stl2stp_scene_get_mesh');

  final Stl2StpSceneOptions Function() defaultOptions;
  final Pointer<Void> Function() create;
  final SceneLoad load;
  final void Function(Pointer<Void>) cancel;
  final void Function(Pointer<Void>) destroy;
  final Pointer<Utf8> Function(Pointer<Void>) error;
  final int Function(Pointer<Void>, Pointer<Stl2StpSceneInfo>) getInfo;
  final int Function(Pointer<Void>, int, Pointer<Stl2StpSceneNode>) getNode;
  final int Function(Pointer<Void>, int, Pointer<Stl2StpSceneMesh>) getMesh;
}
