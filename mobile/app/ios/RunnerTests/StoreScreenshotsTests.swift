import StoreKitTest
import XCTest

/// Hosts `integration_test/store_screenshots_test.dart`, which is the app's Dart
/// entry point in `tool/ios/store_screenshots.sh` and walks through the real
/// pages. This side only supplies the store (prices from Products.storekit) and
/// waits for the Dart side to finish. Skipped in every other RunnerTests run.
final class StoreScreenshotsTests: XCTestCase {
  private let shots = URL(fileURLWithPath: "/tmp/stl2stp-shots")

  func testDartDrivenScreenshots() async throws {
    let files = FileManager.default
    guard files.fileExists(atPath: shots.appendingPathComponent("enabled").path) else {
      throw XCTSkip("Only runs from tool/ios/store_screenshots.sh")
    }
    let config = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Products.storekit")
    let session = try SKTestSession(contentsOf: config)
    session.resetToDefaultState()
    session.clearTransactions()
    session.disableDialogs = true
    session.storefront = "USA"
    session.locale = Locale(identifier: "en_US")

    let result = shots.appendingPathComponent("result.txt")
    let deadline = Date().addingTimeInterval(600)
    while !files.fileExists(atPath: result.path), Date() < deadline {
      try await Task.sleep(nanoseconds: 500_000_000)
    }
    let text = (try? String(contentsOf: result, encoding: .utf8)) ?? "no result within 10 minutes"
    session.clearTransactions()
    XCTAssertEqual(text, "ok")
  }
}
