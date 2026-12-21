/// A clock whose time can be controlled in a deterministic manner.
///
/// This clock is useful for testing how the flow of time affects asynchronous and concurrent code.
/// This includes any code that makes use of `sleep` or any time-based async operators, such as
/// timers, `debounce`, `throttle`, `timeout`, and more.
///
/// For example, suppose you have a model that encapsulates the behavior of a timer that can be
/// started and stopped:
///
/// ```swift
/// @MainActor
/// @Observable
/// final class FeatureModel {
///   var count = 0
///   let clock: any NonsendingClock<Duration>
///   var timerTask: Task<Void, Error>?
///
///   init(clock: any Clock<Duration>) {
///     self.clock = clock
///   }
///   func startTimerButtonTapped() {
///     timerTask = Task {
///       while true {
///         try await self.clock.sleep(for: .seconds(1))
///         count += 1
///       }
///     }
///   }
///   func stopTimerButtonTapped() {
///     timerTask?.cancel()
///     timerTask = nil
///   }
/// }
/// ```
///
/// > Note: In order to allow clocks to be deterministically testable you must use the
/// > ``NonsendingClock`` protocol instead of the `Clock` protocol.
///
/// Here we have explicitly forced a clock to be provided in order to construct the `FeatureModel`.
/// This makes it possible to use a real life clock, such as `ContinuousClock`, when running on a
/// device or simulator, and use a more controllable clock in tests, such as the ``TestClock``
/// or an ``ImmediateClock``.
///
/// To write a test for this feature we can construct a `FeatureModel` with a ``TestClock``, then
/// advance the clock forward and assert on how the model changes:
///
/// ```swift
/// @Test
/// func timer() async throws {
///   let clock = TestClock()
///   let model = FeatureModel(clock: clock)
///
///   #expect(model.count == 0)
///   model.startTimerButtonTapped()
///
///   await clock.advance(by: .seconds(1))
///   #expect(model.count == 1)
///
///   await clock.advance(by: .seconds(4))
///   #expect(model.count == 5)
///
///   model.stopTimerButtonTapped()
///   try await clock.run()
/// }
/// ```
///
#if compiler(>=6.4)
  @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
#else
  @available(
    *,
    unavailable,
    message: """
      'TestClock' requires Swift 6.4. Add an explicit dependency on Clocks 1.0 to use the older \
      'TestClock'
      """
  )
#endif
public final class TestClock<Duration: DurationProtocol & Hashable>: NonsendingClock, Sendable {
  public struct Instant: InstantProtocol {
    fileprivate let offset: Duration

    public init(offset: Duration = .zero) {
      self.offset = offset
    }

    public func advanced(by duration: Duration) -> Self {
      .init(offset: self.offset + duration)
    }

    public func duration(to other: Self) -> Duration {
      other.offset - self.offset
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
      lhs.offset < rhs.offset
    }
  }

  public var minimumResolution: Duration { .zero }
  public var now: Instant { self.state.withLock { $0.now } }

  private let state: LockIsolated<State>

  public init(now: Instant = Instant()) {
    self.state = LockIsolated(State(now: now))
  }

  public func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
    try Task.checkCancellation()
    let id = GUID.next()
    let isolation: (any Actor)? = #isolation
    if isolation == nil {
      reportIssue(
        """
        'TestClock' cannot sleep in nonisolated contexts because it cannot be deterministically \
        tested. Call 'sleep' from actor-isolated code.

        If this sleep is in a Composable Architecture effect, enable the library's \
        'ReliableConcurrency' package trait to run effects on the main actor, or use version 1.0 \
        of 'swift-clocks'.
        """
      )
    }

    let acknowledgement: Acknowledgement? = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let registration = self.state.withLock { state in
          guard !Task.isCancelled else { return Registration.cancelled }
          guard deadline >= state.now else { return Registration.deadlinePassed }
          state.insert(
            State.Sleep(
              id: id,
              deadline: deadline,
              isolation: isolation,
              continuation: continuation
            )
          )
          return Registration.sleep
        }
        switch registration {
        case .cancelled:
          continuation.resume(throwing: CancellationError())
        case .deadlinePassed:
          continuation.resume(returning: nil)
        case .sleep:
          break
        }
      }
    } onCancel: {
      let sleep: State.Sleep? = self.state.withLock { state in
        guard let index = state.sleeps.firstIndex(where: { $0.id == id })
        else {
          return nil
        }
        return state.sleeps.remove(at: index)
      }
      sleep?.continuation.resume(throwing: CancellationError())
    }
    defer { acknowledgement?.continuation.resume() }
    try Task.checkCancellation()
  }

  /// Advances the test clock's internal time by the duration.
  ///
  /// See the documentation for ``TestClock`` to see how to use this method.
  public func advance(by duration: Duration = .zero) async {
    await self.advance(to: self.now.advanced(by: duration))
  }

  /// Advances the test clock's internal time to the deadline.
  ///
  /// See the documentation for ``TestClock`` to see how to use this method.
  public func advance(to deadline: Instant) async {
    while true {
      let sleep: State.Sleep? = self.state.withLock { state in
        guard deadline >= state.now else { return nil }
        guard
          let next = state.sleeps.first,
          deadline >= next.deadline
        else {
          state.now = deadline
          return nil
        }
        state.now = next.deadline
        state.sleeps.removeFirst()
        return next
      }
      guard let sleep else { return }
      if let isolation = sleep.isolation {
        await isolation.run { _ in
          await sleep.wake()
        }
      } else {
        await sleep.wake()
      }
    }
  }

  /// Runs the clock until it has no scheduled sleeps left.
  ///
  /// This method is useful for letting a clock run to its end without having to explicitly account
  /// for each sleep. By default, it suspends until all sleeps finish. It is possible to run a clock
  /// that never finishes, such as one with an unbounded timer. Pass a timeout to throw an error if
  /// the timeout duration is reached:
  ///
  /// ```swift
  /// let clock = TestClock()
  /// Task {
  ///   while true {
  ///     try await clock.sleep(for: .seconds(1))
  ///   }
  /// }
  /// try await clock.run(timeout: .seconds(1))  // Throws a timeout error
  /// ```
  ///
  /// - Parameter duration: The optional amount of real world time to allow for all work on the
  ///   clock to finish.
  /// - Throws: An error if sleeps are still suspending when the timeout is reached, or a
  ///   `CancellationError` if the surrounding task is cancelled.
  public func run(timeout duration: Swift.Duration? = nil) async throws {
    func run() async throws {
      while let deadline = self.state.withLock({
        $0.sleeps.first?.deadline
      }) {
        try Task.checkCancellation()
        await self.advance(to: deadline)
      }
    }
    guard let duration
    else {
      try await run()
      return
    }

    try await withThrowingTaskGroup(of: Void.self) { group in
      defer { group.cancelAll() }
      group.addTask {
        try await Task.sleep(for: duration)
        throw TimeoutError(duration: duration)
      }
      group.addTask {
        try await run()
      }
      try await group.next()
    }
  }

  /// Throws an error if there are active sleeps on the clock.
  ///
  /// This can be useful for proving that your feature will not perform any more time-based
  /// asynchrony. For example, the following will throw because the clock has an active suspension
  /// scheduled:
  ///
  /// ```swift
  /// let clock = TestClock()
  /// Task {
  ///   try await clock.sleep(for: .seconds(1))
  /// }
  /// try clock.checkSleeps()
  /// ```
  ///
  /// However, the following will not throw because advancing the clock has finished the suspension:
  ///
  /// ```swift
  /// let clock = TestClock()
  /// Task {
  ///   try await clock.sleep(for: .seconds(1))
  /// }
  /// await clock.advance(by: .seconds(1))
  /// try clock.checkSleeps()
  /// ```
  public func checkSleeps() throws {
    guard state.withLock(\.sleeps.isEmpty)
    else { throw SuspensionError() }
  }

  package struct SuspensionError: Error {}

  package struct TimeoutError: Error, CustomStringConvertible {
    package let duration: Swift.Duration
    package var description: String {
      """
      Expected all sleeps to finish, but some are still suspending after \(duration).

      There are sleeps suspending. This could mean you are not advancing the test clock far \
      enough for your feature to execute its logic, or there could be a bug in your feature's \
      logic.

      You can also increase the timeout of 'run' to be greater than \(duration).
      """
    }
  }

  private struct State {
    var now: Instant
    var sleeps: [Sleep] = []

    mutating func insert(_ sleep: Sleep) {
      guard let last = sleeps.last, sleep.deadline < last.deadline
      else {
        sleeps.append(sleep)
        return
      }
      var lowerBound = sleeps.startIndex
      var upperBound = sleeps.endIndex
      while lowerBound < upperBound {
        let middle = lowerBound + (upperBound - lowerBound) / 2
        if sleeps[middle].deadline <= sleep.deadline {
          lowerBound = middle + 1
        } else {
          upperBound = middle
        }
      }
      sleeps.insert(sleep, at: lowerBound)
    }

    struct Sleep {
      let id: Int
      let deadline: Instant
      let isolation: (any Actor)?
      let continuation: CheckedContinuation<Acknowledgement?, any Error>

      func wake() async {
        await withCheckedContinuation { continuation in
          self.continuation.resume(returning: Acknowledgement(continuation: continuation))
        }
      }
    }
  }

  private struct Acknowledgement {
    let continuation: CheckedContinuation<Void, Never>
  }

  private enum Registration {
    case cancelled
    case deadlinePassed
    case sleep
  }
}

#if compiler(>=6.4)
  @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
#else
  @available(*, unavailable, message: "'TestClock' requires Swift 6.4")
#endif
extension TestClock where Duration == Swift.Duration {
  public convenience init(
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    line: UInt = #line,
    column: UInt = #column
  ) {
    self.init(now: Instant())
  }
}

#if compiler(>=6.4)
  @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
#else
  @available(*, unavailable, message: "'TestClock' requires Swift 6.4")
#endif
extension Clock where Self == TestClock<Swift.Duration> {
  /// A clock whose time can be controlled in a deterministic manner.
  ///
  /// Constructs and returns an ``TestClock``.
  public static var test: Self {
    TestClock()
  }
}

extension Actor {
  package func run<Failure>(operation: @Sendable (isolated Self) async throws(Failure) -> Void)
    async throws(Failure)
  {
    try await operation(self)
  }
}

private enum GUID {
  private static let id = LockIsolated(0)
  static func next() -> Int {
    id.withLock {
      $0 += 1
      return $0
    }
  }
}
