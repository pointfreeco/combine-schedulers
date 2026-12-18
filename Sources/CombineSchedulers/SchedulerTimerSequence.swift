#if canImport(Combine)
  @preconcurrency import Combine
#elseif canImport(OpenCombineShim)
  @preconcurrency import OpenCombineShim
#endif
#if canImport(Combine) || canImport(OpenCombineShim)
  import Foundation

  /// An asynchronous sequence that emits a scheduler's current time on a repeating interval.
  ///
  /// You do not create this sequence directly. Instead, it is returned from
  /// `Scheduler.timer(interval:tolerance:options:)`.
  ///
  /// The sequence is suspended and resumed on the isolation of the task that iterates it, without
  /// hopping to the global executor. This allows a ``TestScheduler`` to resume a task on its own
  /// isolation and then wait for it to process each tick, which makes it possible to
  /// deterministically test timers without yielding.
  public struct SchedulerTimerSequence<Element>: AsyncSequence {
    let storage: Storage

    init(
      _ schedule: (_ tick: @escaping () -> Void) -> any Cancellable,
      now: @escaping () -> Element
    ) {
      let storage = Storage()
      self.storage = storage
      storage.start(AnyCancellable(schedule { [weak storage] in storage?.yield(now()) }))
    }

    public func makeAsyncIterator() -> Iterator {
      Iterator(storage: self.storage)
    }

    public struct Iterator: AsyncIteratorProtocol {
      let storage: Storage

      public mutating func next() async -> Element? {
        await self.next(isolation: #isolation)
      }

      public mutating func next(isolation: isolated (any Actor)?) async -> Element? {
        guard let tick = await self.storage.next(isolation: isolation)
        else { return nil }
        defer { tick.acknowledgement?.continuation.resume() }
        return tick.element
      }
    }

    struct Tick {
      let element: Element
      let acknowledgement: Acknowledgement?
    }

    final class Storage: Sendable {
      private let state = LockIsolated(State())

      func start(_ cancellable: AnyCancellable) {
        let isFinished = self.state.withLock { state in
          guard !state.isFinished else { return true }
          state.cancellable = cancellable
          return false
        }
        if isFinished {
          cancellable.cancel()
        }
      }

      func next(isolation: isolated (any Actor)?) async -> Tick? {
        await withTaskCancellationHandler {
          await withCheckedContinuation { continuation in
            let tick: Tick?? = self.state.withLock { state in
              guard state.buffer.isEmpty else {
                return Tick(element: state.buffer.removeFirst(), acknowledgement: nil)
              }
              guard !state.isFinished else { return .some(nil) }
              precondition(state.waiter == nil, "attempt to await next() on more than one task")
              state.waiter = Waiter(continuation: continuation, isolation: isolation)
              return nil
            }
            if let tick {
              continuation.resume(returning: tick)
            }
          }
        } onCancel: {
          self.finish()
        }
      }

      func yield(_ element: sending Element) {
        let element = UncheckedSendable(wrappedValue: element)
        let waiter: Waiter? = self.state.withLock { state in
          guard !state.isFinished else { return nil }
          guard let waiter = state.waiter else {
            state.buffer.append(element.wrappedValue)
            return nil
          }
          state.waiter = nil
          return waiter
        }
        guard let waiter else { return }
        let sleep = Sleep(isolation: waiter.isolation) { acknowledgement in
          waiter.continuation.resume(
            returning: Tick(element: element.wrappedValue, acknowledgement: acknowledgement)
          )
        }
        sleep.resume()
      }

      func finish() {
        let (waiter, cancellable) = self.state.withLock { state in
          defer {
            state.cancellable = nil
            state.isFinished = true
            state.waiter = nil
          }
          return (state.waiter, state.cancellable)
        }
        cancellable?.cancel()
        waiter?.continuation.resume(returning: nil)
      }

      private struct State {
        var buffer: [Element] = []
        var cancellable: AnyCancellable?
        var isFinished = false
        var waiter: Waiter?
      }

      private struct Waiter {
        let continuation: CheckedContinuation<Tick?, Never>
        let isolation: (any Actor)?
      }
    }
  }

  extension SchedulerTimerSequence: Sendable where Element: Sendable {}
#endif
