import StoreKitTest
import UIKit
import XCTest

/// Hosts `integration_test/store_screenshots_test.dart`, which is the app's Dart
/// entry point in `tool/ios/store_screenshots.sh` and walks through the real
/// pages. This side only supplies the store (prices from Products.storekit) and
/// waits for the Dart side to finish. It also tells the Dart side when the system
/// share sheet is really up, which Flutter cannot see. Skipped in every other RunnerTests run.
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
    let deadline = Date().addingTimeInterval(1500)
    let shareShown = shots.appendingPathComponent("share-shown")
    let openURL = shots.appendingPathComponent("open-url")
    while !files.fileExists(atPath: result.path), Date() < deadline {
      if let path = try? String(contentsOf: openURL, encoding: .utf8) {
        try files.removeItem(at: openURL)
        let taken = await Self.open(URL(fileURLWithPath: path))
        XCTAssertTrue(taken, path)
      }
      if !files.fileExists(atPath: shareShown.path), await Self.isShareSheetUp() {
        try Data().write(to: shareShown)
      }
      try await Task.sleep(nanoseconds: 500_000_000)
    }
    let text = (try? String(contentsOf: result, encoding: .utf8)) ?? "no result within 25 minutes"
    session.clearTransactions()
    XCTAssertEqual(text, "ok")
  }

  /// What iOS does when another app hands over a file.
  @MainActor private static func open(_ url: URL) -> Bool {
    let app = UIApplication.shared
    return app.delegate?.application?(app, open: url, options: [:]) ?? false
  }

  @MainActor private static func isShareSheetUp() -> Bool {
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
      for window in scene.windows {
        var controller = window.rootViewController?.presentedViewController
        while let shown = controller {
          if shown is UIActivityViewController { return true }
          controller = shown.presentedViewController
        }
      }
    }
    return false
  }
}
