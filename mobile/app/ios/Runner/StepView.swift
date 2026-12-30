import Flutter
import SceneKit
import UIKit

/// Draws the parts of a STEP file with SceneKit, and nothing else: the camera,
/// gestures, selection and part list live in Dart (lib/step). Dart sends
/// addresses of the engine's triangles, which are copied into Metal buffers
/// before the call returns. To replace SceneKit, replace this file.
final class StepViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    StepView(frame: frame, id: viewId, messenger: messenger)
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

final class StepView: NSObject, FlutterPlatformView, SCNSceneRendererDelegate {
  /// Buffers of a part; repeated parts share them.
  private struct Mesh {
    let sources: [SCNGeometrySource]
    let elements: [SCNGeometryElement]
    let edges: SCNGeometry?
    let bounds: (min: SCNVector3, max: SCNVector3)
  }

  private struct Part {
    let body: SCNNode
    let edges: SCNNode?
    let colors: [UInt32]
    let lines: SCNGeometry?
  }

  private let sceneView: SCNView
  private let device: MTLDevice?
  private let channel: FlutterMethodChannel
  private let scene = SCNScene()
  private let bodies = SCNNode()
  private let edges = SCNNode()
  private let cameraNode = SCNNode()
  private var meshes: [Int: Mesh] = [:]
  private var parts: [Int: Part] = [:]
  private var materials: [UInt64: SCNMaterial] = [:]
  private let edgeMaterial = SCNMaterial()
  /// Edges of the selected part; always shown, also when edges are switched off.
  private let markedEdgeMaterial = SCNMaterial()
  private let markedEdges = SCNNode()
  private var marked: Int?
  private var line: UInt32 = 0xFF00_0000
  private var fade: UInt32 = 0xFFFF_FFFF

  // Written by SceneKit's render thread.
  private let statsLock = NSLock()
  private var frames = 0
  private var lastFrame: TimeInterval = 0
  private var longestFrame: TimeInterval = 0

  init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger) {
    sceneView = SCNView(frame: frame)
    device = sceneView.device ?? MTLCreateSystemDefaultDevice()
    channel = FlutterMethodChannel(name: "stl2stp/step_view_\(id)", binaryMessenger: messenger)
    super.init()

    sceneView.scene = scene
    sceneView.antialiasingMode = .multisampling4X
    sceneView.preferredFramesPerSecond = UIScreen.main.maximumFramesPerSecond
    sceneView.isUserInteractionEnabled = false
    sceneView.autoenablesDefaultLighting = false
    // Dart describes the model to VoiceOver.
    sceneView.isAccessibilityElement = false
    sceneView.accessibilityElementsHidden = true
    sceneView.delegate = self

    let camera = SCNCamera()
    camera.usesOrthographicProjection = true
    cameraNode.camera = camera
    let ambient = SCNNode()
    ambient.light = SCNLight()
    ambient.light?.type = .ambient
    ambient.light?.intensity = 420
    let key = SCNNode()
    key.light = SCNLight()
    key.light?.type = .directional
    key.light?.intensity = 780
    key.eulerAngles = SCNVector3(-0.5, -0.35, 0) // from the upper left, moving with the eye
    cameraNode.addChildNode(key)
    for node in [bodies, edges, markedEdges, cameraNode, ambient] { scene.rootNode.addChildNode(node) }
    sceneView.pointOfView = cameraNode
    edgeMaterial.lightingModel = .constant
    markedEdgeMaterial.lightingModel = .constant

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      self.handle(call, result: result)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView { sceneView }

  /// The numbers of a Dart typed list (the message need not be aligned for them).
  private func numbers<T: Numeric>(_ value: Any?, _: T.Type) -> [T] {
    guard let data = (value as? FlutterStandardTypedData)?.data else { return [] }
    var out = [T](repeating: 0, count: data.count / MemoryLayout<T>.stride)
    _ = out.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    return out
  }

  private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "clear":
      for part in parts.values {
        part.body.removeFromParentNode()
        part.edges?.removeFromParentNode()
      }
      parts.removeAll()
      meshes.removeAll()
      mark(nil)
    case "add":
      for case let part as [String: Any] in call.arguments as? [Any] ?? [] { add(part) }
    case "states":
      let states = numbers(call.arguments, Int32.self)
      for i in stride(from: 0, to: states.count - 1, by: 2) {
        show(Int(states[i]), state: Int(states[i + 1]))
      }
      colorEdges()
    case "style":
      if let style = call.arguments as? [String: Any] { apply(style) }
    case "camera":
      moveCamera(numbers(call.arguments, Double.self))
    case "stats":
      statsLock.lock()
      let taken: [String: Any] = ["frames": frames, "longestMs": longestFrame * 1000]
      frames = 0
      longestFrame = 0
      lastFrame = 0
      statsLock.unlock()
      result(taken)
      return
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    result(nil)
  }

  // MARK: Parts

  private func add(_ part: [String: Any]) {
    let ranges = numbers(part["ranges"], Int64.self)
    let m = numbers(part["transform"], Double.self).map { Float($0) }
    guard m.count == 12, let id = part["id"] as? Int, let meshID = part["mesh"] as? Int,
      let mesh = meshes[meshID] ?? makeMesh(part, ranges: ranges) else { return }
    meshes[meshID] = mesh

    // Same buffers, own materials: repeated parts can differ in colour.
    let geometry = SCNGeometry(sources: mesh.sources, elements: mesh.elements)
    geometry.boundingBox = mesh.bounds
    let colors = stride(from: 2, to: ranges.count, by: 3).map { UInt32(truncatingIfNeeded: ranges[$0]) }
    geometry.materials = colors.map { material($0, faded: false) }

    let transform = simd_float4x4(rows: [
      simd_float4(m[0], m[1], m[2], m[3]),
      simd_float4(m[4], m[5], m[6], m[7]),
      simd_float4(m[8], m[9], m[10], m[11]),
      simd_float4(0, 0, 0, 1),
    ])
    let body = SCNNode(geometry: geometry)
    body.simdTransform = transform
    bodies.addChildNode(body)
    var lines: SCNNode?
    if let edgeGeometry = mesh.edges {
      let node = SCNNode(geometry: edgeGeometry)
      node.simdTransform = transform
      edges.addChildNode(node)
      lines = node
    }
    parts[id] = Part(body: body, edges: lines, colors: colors, lines: mesh.edges)
  }

  private func buffer(_ address: Any?, bytes: Int) -> MTLBuffer? {
    guard bytes > 0, let value = address as? Int, let source = UnsafeRawPointer(bitPattern: value) else { return nil }
    return device?.makeBuffer(bytes: source, length: bytes, options: .storageModeShared)
  }

  private func source(_ buffer: MTLBuffer, _ semantic: SCNGeometrySource.Semantic, count: Int) -> SCNGeometrySource {
    SCNGeometrySource(
      buffer: buffer, vertexFormat: .float3, semantic: semantic, vertexCount: count, dataOffset: 0, dataStride: 12)
  }

  private func bounds(_ buffer: MTLBuffer, count: Int) -> (min: SCNVector3, max: SCNVector3) {
    let p = buffer.contents().bindMemory(to: Float.self, capacity: count * 3)
    var low = simd_float3(repeating: .greatestFiniteMagnitude), high = -low
    for i in 0..<count {
      let v = simd_float3(p[i * 3], p[i * 3 + 1], p[i * 3 + 2])
      low = simd_min(low, v)
      high = simd_max(high, v)
    }
    return (SCNVector3(low), SCNVector3(high))
  }

  private func makeMesh(_ part: [String: Any], ranges: [Int64]) -> Mesh? {
    guard let vertices = part["vertices"] as? Int,
      let positions = buffer(part["positions"], bytes: vertices * 12),
      let normals = buffer(part["normals"], bytes: vertices * 12),
      let indices = part["indices"] as? Int
    else { return nil }
    var elements: [SCNGeometryElement] = []
    for i in stride(from: 0, to: ranges.count - 2, by: 3) {
      let first = Int(ranges[i]), count = Int(ranges[i + 1])
      guard let data = buffer(indices + first * 4, bytes: count * 4) else { return nil }
      elements.append(
        SCNGeometryElement(buffer: data, primitiveType: .triangles, primitiveCount: count / 3, bytesPerIndex: 4))
    }
    let box = bounds(positions, count: vertices)

    var lines: SCNGeometry?
    if let count = part["edgeVertices"] as? Int, let data = buffer(part["edges"], bytes: count * 12) {
      let order = Array(0..<UInt32(count))
      if let indexData = device?.makeBuffer(bytes: order, length: count * 4, options: .storageModeShared) {
        let geometry = SCNGeometry(
          sources: [source(data, .vertex, count: count)],
          elements: [
            SCNGeometryElement(buffer: indexData, primitiveType: .line, primitiveCount: count / 2, bytesPerIndex: 4)
          ])
        geometry.boundingBox = bounds(data, count: count)
        geometry.materials = [edgeMaterial]
        lines = geometry
      }
    }
    return Mesh(
      sources: [source(positions, .vertex, count: vertices), source(normals, .normal, count: vertices)],
      elements: elements, edges: lines, bounds: box)
  }

  private func color(_ argb: UInt32) -> UIColor {
    UIColor(
      red: CGFloat(argb >> 16 & 255) / 255, green: CGFloat(argb >> 8 & 255) / 255, blue: CGFloat(argb & 255) / 255,
      alpha: 1)
  }

  private func mix(_ a: UInt32, _ b: UInt32, _ share: Double) -> UInt32 {
    var out = a & 0xFF00_0000
    for shift: UInt32 in [0, 8, 16] {
      let x = Double(a >> shift & 255), y = Double(b >> shift & 255)
      out |= UInt32(x + (y - x) * share) << shift
    }
    return out
  }

  private func material(_ argb: UInt32, faded: Bool) -> SCNMaterial {
    let key = UInt64(argb) << 1 | (faded ? 1 : 0)
    if let known = materials[key] { return known }
    let made = SCNMaterial()
    made.lightingModel = .lambert
    made.isDoubleSided = true // open surfaces have no inside
    made.diffuse.contents = color(faded ? mix(argb, fade, Self.fadeShare) : argb)
    let alpha = CGFloat(argb >> 24) / 255
    if alpha < 1 { made.transparency = max(alpha, 0.15) }
    materials[key] = made
    return made
  }

  /// Faded parts stay opaque: nothing has to be sorted or blended for them.
  private static let fadeShare = 0.72

  /// 0 = normal, 1 = selected, 2 = hidden, 3 = faded because another one is selected
  private func show(_ id: Int, state: Int) {
    guard let part = parts[id] else { return }
    part.body.isHidden = state == 2
    part.edges?.isHidden = state == 2
    part.body.geometry?.materials = part.colors.map { material($0, faded: state == 3) }
    if state == 1 {
      mark(id)
    } else if marked == id {
      mark(nil)
    }
  }

  /// A copy of the part's edges in the accent colour, sharing its buffers.
  private func mark(_ id: Int?) {
    marked = id
    markedEdges.geometry = nil
    guard let id = id, let part = parts[id], let copy = part.lines?.copy() as? SCNGeometry else { return }
    copy.materials = [markedEdgeMaterial]
    markedEdges.geometry = copy
    markedTransform = part.body.simdTransform
    placeMarkedEdges()
  }

  private var markedTransform = matrix_identity_float4x4

  private func placeMarkedEdges() {
    var transform = markedTransform
    // A little nearer than the other edges, which run along the same lines.
    transform.columns.3 += simd_float4(edges.simdPosition * 1.5, 0)
    markedEdges.simdTransform = transform
  }

  private func colorEdges() {
    edgeMaterial.diffuse.contents = color(marked != nil ? mix(line, fade, Self.fadeShare) : line)
  }

  // MARK: Look

  private func apply(_ style: [String: Any]) {
    func argb(_ key: String) -> UInt32 { UInt32(truncatingIfNeeded: style[key] as? Int ?? 0) }
    edges.isHidden = !(style["edges"] as? Bool ?? true)
    line = argb("line")
    fade = argb("fade")
    colorEdges()
    markedEdgeMaterial.diffuse.contents = color(argb("accent"))
    for (key, material) in materials where key & 1 == 1 {
      material.diffuse.contents = color(mix(UInt32(truncatingIfNeeded: key >> 1), fade, Self.fadeShare))
    }
    let size = CGSize(width: 4, height: 256)
    let colors = [color(argb("top")).cgColor, color(argb("bottom")).cgColor] as CFArray
    scene.background.contents = UIGraphicsImageRenderer(size: size).image { context in
      if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
        context.cgContext.drawLinearGradient(
          gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
      }
    }
  }

  /// right, up, back, middle of the screen (3 numbers each), half of the visible height, depth
  private func moveCamera(_ v: [Double]) {
    guard v.count == 14 else { return }
    let f = v.map { Float($0) }
    let back = simd_float3(f[6], f[7], f[8]), middle = simd_float3(f[9], f[10], f[11])
    let distance = f[13] * 2
    let eye = middle + back * distance
    SCNTransaction.begin()
    SCNTransaction.animationDuration = 0
    cameraNode.simdTransform = simd_float4x4(
      simd_float4(f[0], f[1], f[2], 0), simd_float4(f[3], f[4], f[5], 0), simd_float4(back, 0), simd_float4(eye, 1))
    cameraNode.camera?.orthographicScale = v[12]
    cameraNode.camera?.zNear = v[13] * 0.5
    cameraNode.camera?.zFar = v[13] * 3.5
    // Towards the eye: with a parallel projection the lines stay where they are,
    // but win against the faces they belong to.
    edges.simdPosition = back * f[13] * 0.002
    placeMarkedEdges()
    SCNTransaction.commit()
  }

  // MARK: Frame rate, for the test page

  func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
    let now = CACurrentMediaTime()
    statsLock.lock()
    frames += 1
    if lastFrame > 0 { longestFrame = max(longestFrame, now - lastFrame) }
    lastFrame = now
    statsLock.unlock()
  }
}
