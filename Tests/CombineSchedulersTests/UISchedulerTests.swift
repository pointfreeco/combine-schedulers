#if canImport(Combine)
  import Combine
#elseif canImport(OpenCombineShim)
  import OpenCombineShim
#endif
#if canImport(Combine) || canImport(OpenCombineShim)
  import CombineSchedulers
  import XCTest

  final class UISchedulerTests: XCTestCase {
    func testVoidsThreadHop() {
      var worked = false
      UIScheduler.shared.schedule { worked = true }
      XCTAssert(worked)
    }

    func testRunsOnMain() {
      let queue = DispatchQueue.init(label: "queue")
      let exp = self.expectation(description: "wait")

      let worked = LockIsolated(false)
      queue.async {
        XCTAssert(!Thread.isMainThread)
        UIScheduler.shared.schedule {
          XCTAssert(Thread.isMainThread)
          worked.withLock { $0 = true }
          exp.fulfill()
        }
        XCTAssertFalse(worked.withLock { $0 })
      }

      self.wait(for: [exp], timeout: 1)

      XCTAssertTrue(worked.withLock { $0 })
    }
  }
#endif
