import StoreKit
import StoreKitTest
import XCTest

@testable import Runner

/// The real StoreKit 2 flow against Products.storekit (no App Store account).
final class StoreReplayTests: XCTestCase {
  private var session: SKTestSession!

  override func setUpWithError() throws {
    let config = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Products.storekit")
    session = try SKTestSession(contentsOf: config)
    session.resetToDefaultState()
    session.clearTransactions()
    session.disableDialogs = true
  }

  override func tearDown() {
    session.clearTransactions()
    session = nil
  }

  /// Paid, but StoreKit does not list the entitlement yet: the transaction stays
  /// unfinished, and the next launch replays it, unlocks Pro and finishes it.
  func testPurchaseThatIsNotActiveYetIsReplayedAtTheNextLaunch() async throws {
    let first = StoreCoordinator(readPro: { false })
    let reply = await first.buyPro()
    XCTAssertEqual(reply["outcome"] as? String, "notActive", "\(reply)")
    XCTAssertEqual(reply["pro"] as? Bool, false)
    let left = await unfinishedPro()
    XCTAssertEqual(left, 1, "must stay unfinished to be delivered again")

    let nextLaunch = StoreCoordinator()
    let state = await nextLaunch.start()
    XCTAssertEqual(state["pro"] as? Bool, true)
    var after = await unfinishedPro()
    let deadline = Date().addingTimeInterval(10)
    while after > 0, Date() < deadline {
      try await Task.sleep(nanoseconds: 200_000_000)
      after = await unfinishedPro()
    }
    XCTAssertEqual(after, 0, "replayed and finished")
  }

  func testNormalPurchaseIsActiveAndFinished() async throws {
    let reply = await StoreCoordinator().buyPro()
    XCTAssertEqual(reply["outcome"] as? String, "success", "\(reply)")
    XCTAssertEqual(reply["pro"] as? Bool, true)
    let left = await unfinishedPro()
    XCTAssertEqual(left, 0)
  }

  /// A reading that never comes back must not block the next one.
  func testHangingEntitlementReadDoesNotBlockTheNextOne() async throws {
    let calls = Counter()
    let coordinator = StoreCoordinator(readPro: {
      if await calls.next() == 1 { try? await Task.sleep(nanoseconds: 3_000_000_000); return false }
      return true
    })
    let slow = Task { await coordinator.refresh() }
    while await calls.value == 0 { await Task.yield() }
    let quick = await coordinator.refresh()
    XCTAssertEqual(quick["pro"] as? Bool, true)
    let late = await slow.value
    XCTAssertEqual(late["pro"] as? Bool, true, "the older reading must not win")
  }

  private func unfinishedPro() async -> Int {
    var count = 0
    for await result in Transaction.unfinished where result.unsafePayloadValue.productID == StoreCoordinator.proID {
      count += 1
    }
    return count
  }
}

private actor Counter {
  private(set) var value = 0
  func next() -> Int {
    value += 1
    return value
  }
}
