#if canImport(Combine)
  import Combine
#elseif canImport(OpenCombineShim)
  import OpenCombineShim
#endif
#if canImport(Combine) || canImport(OpenCombineShim)
  import CombineSchedulers
  import XCTest

  final class CombineSchedulerTests: XCTestCase {
    func testAdvance() {
      var cancellables: Set<AnyCancellable> = []

      let scheduler = DispatchQueue.test

      var value: Int?
      Just(1)
        .delay(for: 1, scheduler: scheduler)
        .sink { value = $0 }
        .store(in: &cancellables)

      XCTAssertEqual(value, nil)

      scheduler.advance(by: .milliseconds(250))

      XCTAssertEqual(value, nil)

      scheduler.advance(by: .milliseconds(250))

      XCTAssertEqual(value, nil)

      scheduler.advance(by: .milliseconds(250))

      XCTAssertEqual(value, nil)

      scheduler.advance(by: .milliseconds(250))

      XCTAssertEqual(value, 1)
    }

    func testAdvanceTo() {
      var cancellables: Set<AnyCancellable> = []

      let scheduler = DispatchQueue.test
      let start = scheduler.now

      var value: Int?
      Just(1)
        .delay(for: 1, scheduler: scheduler)
        .sink { value = $0 }
        .store(in: &cancellables)

      XCTAssertEqual(value, nil)

      scheduler.advance(to: start.advanced(by: .milliseconds(250)))

      XCTAssertEqual(value, nil)

      scheduler.advance(to: start.advanced(by: .milliseconds(500)))

      XCTAssertEqual(value, nil)

      scheduler.advance(to: start.advanced(by: .milliseconds(750)))

      XCTAssertEqual(value, nil)

      scheduler.advance(to: start.advanced(by: .milliseconds(1000)))

      XCTAssertEqual(value, 1)
    }

    func testRunScheduler() {
      var cancellables: Set<AnyCancellable> = []

      let scheduler = DispatchQueue.test

      var value: Int?
      Just(1)
        .delay(for: 1_000_000_000, scheduler: scheduler)
        .sink { value = $0 }
        .store(in: &cancellables)

      XCTAssertEqual(value, nil)

      scheduler.advance(by: 1_000_000)

      XCTAssertEqual(value, nil)

      scheduler.run()

      XCTAssertEqual(value, 1)
    }

    func testDelay0Advance() {
      var cancellables: Set<AnyCancellable> = []

      let scheduler = DispatchQueue.test

      var value: Int?
      Just(1)
        .delay(for: 0, scheduler: scheduler)
        .sink { value = $0 }
        .store(in: &cancellables)

      XCTAssertEqual(value, nil)

      scheduler.advance()

      XCTAssertEqual(value, 1)
    }

    func testSubscribeOnAdvance() {
      var cancellables: Set<AnyCancellable> = []

      let scheduler = DispatchQueue.test

      var value: Int?
      Just(1)
        .subscribe(on: scheduler)
        .sink { value = $0 }
        .store(in: &cancellables)

      XCTAssertEqual(value, nil)

      scheduler.advance()

      XCTAssertEqual(value, 1)
    }

    func testReceiveOnAdvance() {
      var cancellables: Set<AnyCancellable> = []

      let scheduler = DispatchQueue.test

      var value: Int?
      Just(1)
        .receive(on: scheduler)
        .sink { value = $0 }
        .store(in: &cancellables)

      XCTAssertEqual(value, nil)

      scheduler.advance()

      XCTAssertEqual(value, 1)
    }

    func testDispatchQueueDefaults() {
      let scheduler = DispatchQueue.test
      scheduler.advance(by: .nanoseconds(0))

      XCTAssertEqual(
        scheduler.now,
        .init(DispatchTime(uptimeNanoseconds: 1)),
        """
        Default of dispatchQueue.now should not be 0 because that has special meaning in DispatchTime's \
        initializer and causes it to default to DispatchTime.now().
        """
      )
    }

    func testTwoIntervalOrdering() {
      var cancellables: Set<AnyCancellable> = []

      let testScheduler = DispatchQueue.test

      var values: [Int] = []

      testScheduler.schedule(after: testScheduler.now, interval: 2) { values.append(1) }
        .store(in: &cancellables)

      testScheduler.schedule(after: testScheduler.now, interval: 1) { values.append(42) }
        .store(in: &cancellables)

      XCTAssertEqual(values, [])
      testScheduler.advance()
      XCTAssertEqual(values, [1, 42])
      testScheduler.advance(by: 2)
      XCTAssertEqual(values, [1, 42, 42, 1, 42])
    }

    #if compiler(>=6.4)
      @MainActor
      func testAdvanceToFarFuture() async {
        var cancellables: Set<AnyCancellable> = []

        let testScheduler = DispatchQueue.test

        var tickCount = 0
        Publishers.Timer(every: .seconds(1), scheduler: testScheduler)
          .autoconnect()
          .sink { _ in tickCount += 1 }
          .store(in: &cancellables)

        XCTAssertEqual(tickCount, 0)
        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(tickCount, 1)
        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(tickCount, 2)
        await testScheduler.advance(by: .seconds(1_000))
        XCTAssertEqual(tickCount, 1_002)
      }

      @MainActor
      func testDelay0Advance_Async() async {
        var cancellables: Set<AnyCancellable> = []

        let scheduler = DispatchQueue.test

        var value: Int?
        Just(1)
          .delay(for: 0, scheduler: scheduler)
          .sink { value = $0 }
          .store(in: &cancellables)

        XCTAssertEqual(value, nil)

        await scheduler.advance()

        XCTAssertEqual(value, 1)
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncSleep() async throws {
        let testScheduler = DispatchQueue.test

        var isFinished = false
        let task = Task.immediate {
          try await testScheduler.sleep(for: .seconds(1))
          isFinished = true
        }

        await testScheduler.advance(by: .milliseconds(500))
        XCTAssertEqual(isFinished, false)

        await testScheduler.advance(by: .milliseconds(500))
        XCTAssertEqual(isFinished, true)
        try await task.value
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncSleepUntil() async throws {
        let testScheduler = DispatchQueue.test

        var isFinished = false
        let task = Task.immediate {
          try await testScheduler.sleep(until: testScheduler.now.advanced(by: .seconds(1)))
          isFinished = true
        }

        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(isFinished, true)
        try await task.value
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncSleepZero() async throws {
        let testScheduler = DispatchQueue.test

        var isFinished = false
        let task = Task.immediate {
          try await testScheduler.sleep(for: .zero)
          isFinished = true
        }

        XCTAssertEqual(isFinished, false)
        await testScheduler.advance()
        XCTAssertEqual(isFinished, true)
        try await task.value
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncSleepRepeatedly() async throws {
        let testScheduler = DispatchQueue.test

        var count = 0
        let task = Task.immediate {
          for _ in 1...1_000 {
            try await testScheduler.sleep(for: .seconds(1))
            count += 1
          }
        }

        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(count, 1)

        await testScheduler.advance(by: .seconds(999))
        XCTAssertEqual(count, 1_000)
        try await task.value
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncSleepInterleaved() async throws {
        let testScheduler = DispatchQueue.test

        var values: [Int] = []
        let tasks = [3, 1, 2].map { seconds in
          Task.immediate {
            try await testScheduler.sleep(for: .seconds(seconds))
            values.append(seconds)
            try await testScheduler.sleep(for: .seconds(seconds))
            values.append(seconds * 2)
          }
        }

        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(values, [1])

        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(values, [1, 2, 2])

        await testScheduler.run()
        XCTAssertEqual(values, [1, 2, 2, 3, 4, 6])
        for task in tasks {
          try await task.value
        }
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncSleepCancellation() async throws {
        let testScheduler = DispatchQueue.test
        let start = testScheduler.now

        var isCancelled = false
        let task = Task.immediate {
          do {
            try await testScheduler.sleep(for: .seconds(1))
          } catch {
            isCancelled = error is CancellationError
          }
        }

        task.cancel()
        await task.value
        XCTAssertEqual(isCancelled, true)

        await testScheduler.run()
        XCTAssertEqual(testScheduler.now, start)
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncSleepErased() async throws {
        let testScheduler = DispatchQueue.test
        let scheduler = testScheduler.eraseToAnyScheduler()

        var isFinished = false
        let task = Task.immediate {
          try await scheduler.sleep(for: .seconds(1))
          isFinished = true
        }

        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(isFinished, true)
        try await task.value
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncTimer() async throws {
        let testScheduler = DispatchQueue.test
        let start = testScheduler.now

        var instants: [DispatchQueue.SchedulerTimeType] = []
        let task = Task.immediate {
          for await instant in testScheduler.timer(interval: .seconds(1)) {
            instants.append(instant)
          }
        }

        await testScheduler.advance(by: .milliseconds(500))
        XCTAssertEqual(instants, [])

        await testScheduler.advance(by: .milliseconds(500))
        XCTAssertEqual(instants, [start.advanced(by: .seconds(1))])

        await testScheduler.advance(by: .seconds(9))
        XCTAssertEqual(instants, (1...10).map { start.advanced(by: .seconds($0)) })

        task.cancel()
        await task.value
        await testScheduler.advance(by: .seconds(10))
        XCTAssertEqual(instants.count, 10)
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncTimerSleepingBetweenTicks() async throws {
        let testScheduler = DispatchQueue.test

        var values: [String] = []
        let task = Task.immediate {
          for await _ in testScheduler.timer(interval: .seconds(2)) {
            values.append("tick")
            try? await testScheduler.sleep(for: .seconds(1))
            values.append("tock")
          }
        }

        await testScheduler.advance(by: .seconds(2))
        XCTAssertEqual(values, ["tick"])

        await testScheduler.advance(by: .seconds(1))
        XCTAssertEqual(values, ["tick", "tock"])

        await testScheduler.advance(by: .seconds(3))
        XCTAssertEqual(values, ["tick", "tock", "tick", "tock", "tick"])

        task.cancel()
        await task.value
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncRun() async throws {
        let testScheduler = DispatchQueue.test

        var count = 0
        var isFinished = false
        let task = Task.immediate {
          for await _ in testScheduler.timer(interval: .seconds(1)).prefix(10) {
            count += 1
          }
          isFinished = true
        }

        await testScheduler.run()
        XCTAssertEqual(count, 10)
        XCTAssertEqual(isFinished, true)
        await task.value
      }

      @MainActor
      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func testAsyncTimerCustomIsolation() async throws {
        let testScheduler = DispatchQueue.test

        let counter = Counter()
        let task = await counter.start(on: testScheduler)

        await testScheduler.advance(by: .seconds(1))
        var count = await counter.count
        XCTAssertEqual(count, 1)

        await testScheduler.advance(by: .seconds(999))
        count = await counter.count
        XCTAssertEqual(count, 1_000)

        task.cancel()
        await task.value
      }
    #endif

    func testNowIsAdvanced() {
      let testScheduler = DispatchQueue.test
      let start = testScheduler.now

      testScheduler.advance(by: .seconds(1))
      XCTAssertEqual(testScheduler.now, start.advanced(by: .seconds(1)))

      testScheduler.advance()
      XCTAssertEqual(testScheduler.now, start.advanced(by: .seconds(1)))

      testScheduler.advance(by: .seconds(1))
      XCTAssertEqual(testScheduler.now, start.advanced(by: .seconds(2)))
    }
  }

  #if compiler(>=6.4)
    private actor Counter {
      var count = 0

      @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
      func start(on scheduler: TestSchedulerOf<DispatchQueue>) -> Task<Void, Never> {
        Task.immediate {
          for await _ in scheduler.timer(interval: .seconds(1)) {
            self.assertIsolated()
            self.count += 1
          }
        }
      }
    }
  #endif
#endif
