#if canImport(Combine)
  public import Combine
#elseif canImport(OpenCombineShim)
  public import OpenCombineShim
#endif
#if canImport(Combine) || canImport(OpenCombineShim)
  public import Foundation

  /// A scheduler whose current time and execution can be controlled in a deterministic manner.
  ///
  /// This scheduler is useful for testing how the flow of time effects publishers that use
  /// asynchronous operators, such as `debounce`, `throttle`, `delay`, `timeout`, `receive(on:)`,
  /// `subscribe(on:)` and more.
  ///
  /// For example, consider the following `race` operator that runs two futures in parallel, but
  /// only emits the first one that completes:
  ///
  /// ```swift
  /// func race<Output, Failure: Error>(
  ///   _ first: Future<Output, Failure>,
  ///   _ second: Future<Output, Failure>
  /// ) -> AnyPublisher<Output, Failure> {
  ///   first
  ///     .merge(with: second)
  ///     .prefix(1)
  ///     .eraseToAnyPublisher()
  /// }
  /// ```
  ///
  /// Although this publisher is quite simple we may still want to write some tests for it.
  ///
  /// To do this we can create a test scheduler and create two futures, one that emits after a
  /// second and one that emits after two seconds:
  ///
  /// ```swift
  /// let scheduler = DispatchQueue.test
  /// let first = Future<Int, Never> { callback in
  ///   scheduler.schedule(after: scheduler.now.advanced(by: 1)) { callback(.success(1)) }
  /// }
  /// let second = Future<Int, Never> { callback in
  ///   scheduler.schedule(after: scheduler.now.advanced(by: 2)) { callback(.success(2)) }
  /// }
  /// ```
  ///
  /// And then we can race these futures and collect their emissions into an array:
  ///
  /// ```swift
  /// var output: [Int] = []
  /// let cancellable = race(first, second).sink { output.append($0) }
  /// ```
  ///
  /// And then we can deterministically move time forward in the scheduler to see how the publisher
  /// emits. We can start by moving time forward by one second:
  ///
  /// ```swift
  /// scheduler.advance(by: 1)
  /// XCTAssertEqual(output, [1])
  /// ```
  ///
  /// This proves that we get the first emission from the publisher since one second of time has
  /// passed. If we further advance by one more second we can prove that we do not get anymore
  /// emissions:
  ///
  /// ```swift
  /// scheduler.advance(by: 1)
  /// XCTAssertEqual(output, [1])
  /// ```
  ///
  /// This is a very simple example of how to control the flow of time with the test scheduler,
  /// but this technique can be used to test any publisher that involves Combine's asynchronous
  /// operations.
  ///
  public final class TestScheduler<SchedulerTimeType: Strideable, SchedulerOptions>:
    Scheduler, Sendable
  where SchedulerTimeType.Stride: SchedulerTimeIntervalConvertible {

    public var minimumTolerance: SchedulerTimeType.Stride { .zero }
    public var now: SchedulerTimeType { self.state.withLock { $0.now } }

    private let state: LockIsolated<State>

    /// Creates a test scheduler with the given date.
    ///
    /// - Parameter now: The current date of the test scheduler.
    public init(now: sending SchedulerTimeType) {
      self.state = LockIsolated(State(now: now))
    }

    /// Advances the scheduler by the given stride.
    ///
    /// - Parameter duration: A stride. By default this argument is `.zero`, which does not advance
    ///   the scheduler's time but does cause the scheduler to execute any units of work that are
    ///   waiting to be performed for right now.
    #if compiler(<6.4)
      @available(
        *,
        noasync,
        message: "Advancing a test scheduler from an asynchronous context requires Swift 6.4."
      )
    #endif
    public func advance(by duration: SchedulerTimeType.Stride = .zero) {
      self.advance(to: self.now.advanced(by: duration))
    }

    #if compiler(>=6.4)
      /// Advances the scheduler by the given stride, suspending until any tasks resumed along the
      /// way have run to their next suspension point.
      ///
      /// Tasks suspended by the library's concurrency tools, `Scheduler.sleep(for:)` and
      /// `Scheduler.timer(interval:)`, are resumed on their own isolation, and the scheduler waits
      /// for each of them before performing any more work. This means time can be advanced
      /// deterministically, without yielding, as long as those tasks are actor-isolated and have
      /// started suspending before the scheduler is advanced, _e.g._ by using `Task.immediate`:
      ///
      /// ```swift
      /// @MainActor
      /// @Test func timer() async {
      ///   let scheduler = DispatchQueue.test
      ///   var count = 0
      ///
      ///   let task = Task.immediate {
      ///     for await _ in scheduler.timer(interval: .seconds(1)) {
      ///       count += 1
      ///     }
      ///   }
      ///
      ///   await scheduler.advance(by: .seconds(3))
      ///   #expect(count == 3)
      ///
      ///   task.cancel()
      /// }
      /// ```
      ///
      /// - Parameter duration: A stride. By default this argument is `.zero`, which does not
      ///   advance the scheduler's time but does cause the scheduler to execute any units of work
      ///   that are waiting to be performed for right now.
      public func advance(by duration: SchedulerTimeType.Stride = .zero) async {
        await self.advance(to: self.now.advanced(by: duration))
      }
    #endif

    /// Advances the scheduler to the given instant.
    ///
    /// - Parameter instant: An instant in time to advance to.
    #if compiler(<6.4)
      @available(
        *,
        noasync,
        message: "Advancing a test scheduler from an asynchronous context requires Swift 6.4."
      )
    #endif
    public func advance(to instant: SchedulerTimeType) {
      while let work = self.next(until: instant) {
        work.action()
      }
    }

    #if compiler(>=6.4)
      /// Advances the scheduler to the given instant, suspending until any tasks resumed along the
      /// way have run to their next suspension point.
      ///
      /// - Parameter instant: An instant in time to advance to.
      public func advance(to instant: SchedulerTimeType) async {
        while let work = self.next(until: instant) {
          for sleep in Sleep.resumed(by: work.action) {
            if let isolation = sleep.isolation {
              await isolation.run { _ in
                await sleep.wake()
              }
            } else {
              await sleep.wake()
            }
          }
        }
      }
    #endif

    /// Runs the scheduler until it has no scheduled items left.
    ///
    /// This method is useful for proving exhaustively that your publisher eventually completes
    /// and does not run forever. For example, the following code will run an infinite loop forever
    /// because the timer never finishes:
    ///
    /// ```swift
    /// let scheduler = DispatchQueue.test
    /// Publishers.Timer(every: .seconds(1), scheduler: scheduler)
    ///   .autoconnect()
    ///   .sink { _ in print($0) }
    ///   .store(in: &cancellables)
    ///
    /// scheduler.run() // Will never complete
    /// ```
    ///
    /// If you wanted to make sure that this publisher eventually completes you would need to
    /// chain on another operator that completes it when a certain condition is met. This can be
    /// done in many ways, such as using `prefix`:
    ///
    /// ```swift
    /// let scheduler = DispatchQueue.test
    /// Publishers.Timer(every: .seconds(1), scheduler: scheduler)
    ///   .autoconnect()
    ///   .prefix(3)
    ///   .sink { _ in print($0) }
    ///   .store(in: &cancellables)
    ///
    /// scheduler.run() // Prints 3 times and completes.
    /// ```
    #if compiler(<6.4)
      @available(
        *,
        noasync,
        message: "Running a test scheduler from an asynchronous context requires Swift 6.4."
      )
    #endif
    public func run() {
      while let date = self.state.withLock({ $0.scheduled.first?.date }) {
        self.advance(to: date)
      }
    }

    #if compiler(>=6.4)
      /// Runs the scheduler until it has no scheduled items left, suspending until any tasks
      /// resumed along the way have run to their next suspension point.
      public func run() async {
        while let date = self.state.withLock({ $0.scheduled.first?.date }) {
          await self.advance(to: date)
        }
      }
    #endif

    public func schedule(
      after date: SchedulerTimeType,
      interval: SchedulerTimeType.Stride,
      tolerance _: SchedulerTimeType.Stride,
      options _: SchedulerOptions?,
      _ action: @escaping () -> Void
    ) -> any Cancellable {
      let sequence = self.state.withLock { $0.nextSequence() }

      func scheduleAction(for date: SchedulerTimeType) -> () -> Void {
        return { [weak self] in
          let nextDate = date.advanced(by: interval)
          self?.insert(scheduleAction(for: nextDate), at: nextDate, sequence: sequence)
          action()
        }
      }

      self.insert(scheduleAction(for: date), at: date, sequence: sequence)

      return AnyCancellable { [weak self] in
        _ = self?.state.withLock { $0.cancel(sequence: sequence) }
      }
    }

    public func schedule(
      after date: SchedulerTimeType,
      tolerance _: SchedulerTimeType.Stride,
      options _: SchedulerOptions?,
      _ action: @escaping () -> Void
    ) {
      self.insert(action, at: date)
    }

    public func schedule(options _: SchedulerOptions?, _ action: @escaping () -> Void) {
      self.insert(action)
    }

    private func insert(
      _ action: @escaping () -> Void,
      at date: SchedulerTimeType? = nil,
      sequence: UInt? = nil
    ) {
      let date = UncheckedSendable(wrappedValue: date)
      let action = UncheckedSendable(wrappedValue: action)
      self.state.withLock {
        $0.scheduled.append(
          State.Work(
            sequence: sequence ?? $0.nextSequence(),
            date: date.wrappedValue ?? $0.now,
            action: action.wrappedValue
          )
        )
      }
    }

    private func next(until instant: SchedulerTimeType) -> State.Work? {
      let instant = UncheckedSendable(wrappedValue: instant)
      return self.state.withLock { $0.next(until: instant.wrappedValue) }
    }

    private struct State {
      var lastSequence: UInt = 0
      var now: SchedulerTimeType
      var scheduled: [Work] = []

      struct Work {
        let sequence: UInt
        let date: SchedulerTimeType
        let action: () -> Void
      }

      mutating func nextSequence() -> UInt {
        self.lastSequence += 1
        return self.lastSequence
      }

      mutating func next(until instant: SchedulerTimeType) -> Work? {
        guard self.now <= instant else { return nil }
        self.scheduled.sort { ($0.date, $0.sequence) < ($1.date, $1.sequence) }
        guard
          let next = self.scheduled.first,
          instant >= next.date
        else {
          self.now = instant
          return nil
        }
        self.now = next.date
        return self.scheduled.removeFirst()
      }

      mutating func cancel(sequence: UInt) -> [Work] {
        let cancelled = self.scheduled.filter { $0.sequence == sequence }
        self.scheduled.removeAll { $0.sequence == sequence }
        return cancelled
      }
    }
  }

  struct Sleep: Sendable {
    let isolation: (any Actor)?
    let resumeTask: @Sendable (Acknowledgement?) -> Void

    @TaskLocal private static var resumed: LockIsolated<[Sleep]?>?

    func resume() {
      let isResumedByTestScheduler =
        Self.resumed?.withLock { sleeps in
          guard sleeps != nil else { return false }
          sleeps?.append(self)
          return true
        } ?? false
      if !isResumedByTestScheduler {
        self.resumeTask(nil)
      }
    }

    static func resumed(by action: () -> Void) -> [Sleep] {
      let resumed = LockIsolated<[Sleep]?>([])
      Self.$resumed.withValue(resumed, operation: action)
      return resumed.withLock { sleeps in
        defer { sleeps = nil }
        return sleeps ?? []
      }
    }

    func wake() async {
      await withCheckedContinuation { continuation in
        self.resumeTask(Acknowledgement(continuation: continuation))
      }
    }
  }

  struct Acknowledgement: Sendable {
    let continuation: CheckedContinuation<Void, Never>
  }

  extension Actor {
    fileprivate func run(operation: @Sendable (isolated Self) async -> Void) async {
      await operation(self)
    }
  }

  extension DispatchQueue {
    /// A test scheduler of dispatch queues.
    public static var test: TestSchedulerOf<DispatchQueue> {
      // NB: `DispatchTime(uptimeNanoseconds: 0) == .now())`. Use `1` for consistency.
      TestScheduler(now: DispatchQueue.SchedulerTimeType(DispatchTime(uptimeNanoseconds: 1)))
    }
  }

  extension UIScheduler {
    /// A test scheduler compatible with type erased UI schedulers.
    public static var test: TestSchedulerOf<Self> {
      // NB: `DispatchTime(uptimeNanoseconds: 0) == .now())`. Use `1` for consistency.
      TestScheduler(now: UIScheduler.SchedulerTimeType(DispatchTime(uptimeNanoseconds: 1)))
    }
  }

  extension OperationQueue {
    /// A test scheduler of operation queues.
    public static var test: TestSchedulerOf<OperationQueue> {
      TestScheduler(now: OperationQueue.SchedulerTimeType(Date(timeIntervalSince1970: 0)))
    }
  }

  extension RunLoop {
    /// A test scheduler of run loops.
    public static var test: TestSchedulerOf<RunLoop> {
      TestScheduler(now: RunLoop.SchedulerTimeType(Date(timeIntervalSince1970: 0)))
    }
  }

  /// A convenience type to specify a `TestScheduler` by the scheduler it wraps rather than by the
  /// time type and options type.
  public typealias TestSchedulerOf<Scheduler> = TestScheduler<
    Scheduler.SchedulerTimeType, Scheduler.SchedulerOptions
  > where Scheduler: _CombineScheduler
#endif
