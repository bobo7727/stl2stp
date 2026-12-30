import UniformTypeIdentifiers
import XCTest

@testable import Runner

/// STEP files from other apps: what iOS is told, and what happens to the file.
class RunnerTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: folder)
  }

  private func add(_ files: OpenedFiles, _ url: URL) {
    let taken = expectation(description: url.lastPathComponent)
    files.add(url) { taken.fulfill() }
    wait(for: [taken], timeout: 10)
  }

  func testTheAppIsOfferedForStepFilesOnly() throws {
    let entries = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
    XCTAssertEqual(entries.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }, ["com.stl2stp.step"])
    XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool, false)
    for name in ["step", "stp", "STEP", "STP", "Step"] {
      let type = UTType(filenameExtension: name)
      XCTAssertEqual(type?.identifier, "com.stl2stp.step", name)
    }
    XCTAssertNotEqual(UTType(filenameExtension: "stl")?.identifier, "com.stl2stp.step")
  }

  func testFileNames() {
    for name in ["a.step", "a.stp", "a.STEP", "a.Stp", "零件 1.STP"] {
      XCTAssertTrue(OpenedFiles.accepts(folder.appendingPathComponent(name)), name)
    }
    for name in ["a.stl", "a", "step", "a.step.zip"] {
      XCTAssertFalse(OpenedFiles.accepts(folder.appendingPathComponent(name)), name)
    }
    XCTAssertFalse(OpenedFiles.accepts(URL(string: "https://example.com/a.step")!))
  }

  func testFilesOfTheSameNameStayApartAndTheirSourceStays() throws {
    let files = OpenedFiles(folder: folder.appendingPathComponent("opened"))
    for text in ["one", "two"] {
      let source = folder.appendingPathComponent(text).appendingPathComponent("Part.STEP")
      try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
      try text.write(to: source, atomically: true, encoding: .utf8)
      add(files, source)
      XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
    let taken = files.take()
    XCTAssertEqual(taken.map { ($0 as NSString).lastPathComponent }, ["Part.STEP", "Part.STEP"])
    XCTAssertEqual(try taken.map { try String(contentsOfFile: $0, encoding: .utf8) }, ["one", "two"])
    XCTAssertEqual(files.take(), [], "every file is handed over once")
  }

  func testACopyInTheInboxIsMovedNotKept() throws {
    let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
    let inbox = documents.appendingPathComponent("Inbox")
    try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    // iOS may not let the app create this folder itself; then there is nothing to test here.
    let source = inbox.appendingPathComponent("test-\(UUID().uuidString).stp")
    guard (try? "x".write(to: source, atomically: true, encoding: .utf8)) != nil else {
      throw XCTSkip("Documents/Inbox cannot be written by the app itself")
    }
    let files = OpenedFiles(folder: folder.appendingPathComponent("opened"))
    add(files, source)
    XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    let path = try XCTUnwrap(files.take().first)
    XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "x")
  }

  func testAFileThatIsGoneIsReported() {
    let files = OpenedFiles(folder: folder.appendingPathComponent("opened"))
    add(files, folder.appendingPathComponent("gone.step"))
    XCTAssertEqual(files.take(), [""])
  }
}
