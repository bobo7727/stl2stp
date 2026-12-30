import Flutter
import Foundation

/// STEP files that other apps hand over: "Open with", the share sheet, Files and
/// AirDrop. iOS puts a copy into Documents/Inbox and calls the app delegate, both
/// when it starts the app for this and when the app is already running.
///
/// Every file gets a folder of its own, so files of the same name never meet, and
/// waits here until Dart asks for it (`take` on `stl2stp/files`, after `arrived`).
final class OpenedFiles {
  /// Empty means that a file came but could not be taken over.
  private var waiting: [String] = []
  private var channel: FlutterMethodChannel?
  private let folder: URL
  /// Keeps the order; a file from outside the app may first have to be downloaded.
  private let work = DispatchQueue(label: "stl2stp.opened-files", qos: .userInitiated)

  init(folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("opened", isDirectory: true)) {
    self.folder = folder
    // Copies that were on the screen when the app ended last time.
    work.async { try? FileManager.default.removeItem(at: folder) }
  }

  func install(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "stl2stp/files", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "take":
        result(self?.take() ?? [])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  var isInstalled: Bool { channel != nil }

  func dispose() {
    channel?.setMethodCallHandler(nil)
    channel = nil
  }

  func take() -> [String] {
    defer { waiting = [] }
    return waiting
  }

  static func accepts(_ url: URL) -> Bool {
    url.isFileURL && ["step", "stp"].contains(url.pathExtension.lowercased())
  }

  /// Called on the main thread; [done] too, once Dart can take the file.
  func add(_ url: URL, done: (() -> Void)? = nil) {
    work.async {
      let path = self.keep(url)?.path ?? ""
      DispatchQueue.main.async {
        self.waiting.append(path)
        self.channel?.invokeMethod("arrived", arguments: nil)
        done?()
      }
    }
  }

  private func keep(_ url: URL) -> URL? {
    let files = FileManager.default
    let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let copy = own.appendingPathComponent(url.lastPathComponent)
    do {
      try files.createDirectory(at: own, withIntermediateDirectories: true)
      if Self.isInbox(url) {
        try files.moveItem(at: url, to: copy)
        return copy
      }
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      var refused: NSError?
      var failed: Error?
      // Waits until a file that is only in iCloud has been downloaded.
      NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &refused) { readable in
        do { try files.copyItem(at: readable, to: copy) } catch { failed = error }
      }
      if let refused = refused { throw refused }
      if let failed = failed { throw failed }
      return copy
    } catch {
      NSLog("STL2STP: opened file not taken over: %@", error.localizedDescription)
      try? files.removeItem(at: own)
      return nil
    }
  }

  /// The app's own Documents/Inbox: a copy made for this app that nobody else removes.
  static func isInbox(_ url: URL) -> Bool {
    guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
      return false
    }
    let inbox = documents.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
    return url.deletingLastPathComponent().resolvingSymlinksInPath().path == inbox
  }
}
