import Testing

import class Foundation.Thread

@testable import Clocks

#if IssueReporting
  import IssueReporting
#endif

@MainActor
@Suite struct TestClockTests: ~Copyable {
  let _testClock: Any
  let sourceLocation: SourceLocation
  @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
  var testClock: TestClock<Duration> { _testClock as! TestClock<Duration> }
  @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
  var clock: any NonsendingClock<Duration> { testClock }

  @available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *)
  init(sourceLocation: SourceLocation = #_sourceLocation) {
    self.sourceLocation = sourceLocation
    _testClock = TestClock()
  }
  deinit {
    do {
      if #available(macOS 13.0, iOS 16.0, watchOS 9.0, tvOS 16.0, *) {
        try (_testClock as! TestClock<Duration>).checkSleeps()
      }
    } catch {
      Issue.record(error, sourceLocation: sourceLocation)
    }
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func basics() async throws {
    var count = 0

    var taskFinished = false
    let task = Task.immediate { [clock] in
      try await clock.sleep(for: .seconds(1))
      count += 1
      taskFinished = true
    }

    try await testClock.run()
    #expect(count == 1)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `sleep for 0 seconds and advance()`() async throws {
    var count = 0

    var taskFinished = false
    let task = Task.immediate { [clock] in
      try await clock.sleep(for: .seconds(0))
      count += 1
      taskFinished = true
    }

    await testClock.advance()
    #expect(count == 1)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `many sleeps`() async throws {
    var count = 0

    var taskFinished = false
    let task = Task.immediate { [clock] in
      for _ in 1...100_000 {
        try await clock.sleep(for: .seconds(1))
        count += 1
      }
      taskFinished = true
    }

    await testClock.advance(by: .seconds(100_000))
    #expect(count == 100_000)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `sleep until`() async throws {
    var count = 0

    var taskFinished = false
    let task = Task.immediate { [testClock] in
      for _ in 1...100_000 {
        try await testClock.sleep(until: testClock.now.advanced(by: .seconds(1)))
        count += 1
      }
      taskFinished = true
    }

    await testClock.advance(by: .seconds(100_000))
    #expect(count == 100_000)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `sleep until past deadline does not suspend`() async throws {
    await testClock.advance(by: .seconds(10))
    let now = testClock.now

    var taskFinished = false
    let task = Task.immediate { [testClock] in
      try await testClock.sleep(until: .init(offset: .seconds(5)))
      taskFinished = true
    }

    #expect(taskFinished == true)
    try testClock.checkSleeps()
    #expect(testClock.now == now)
    try await task.value
  }

  @Test(arguments: 1...1 /*000*/)
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func run(_: Int) async throws {
    var count = 0

    var taskFinished = false
    let task = Task.immediate { [clock] in
      for _ in 1...1_000 {
        try await clock.sleep(for: .seconds(1))
        count += 1
      }
      taskFinished = true
    }

    try await testClock.run()
    #expect(count == 1_000)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test(arguments: 1...1 /*000*/)
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func timer(_: Int) async throws {
    let timer = clock.timer(interval: .seconds(1)).prefix(100)
    var count = 0

    var taskFinished = false
    let task = Task.immediate {
      for await _ in timer { count += 1 }
      taskFinished = true
    }

    await testClock.advance(by: .seconds(100))
    #expect(count == 100)
    #expect(taskFinished)
    await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `cancellation removes sleep`() async throws {

    var count = 0
    let task = Task.immediate { [clock] in
      try await clock.sleep(for: .seconds(1))
      count += 1
    }
    task.cancel()

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    #expect(count == 0)
    await testClock.advance(by: .seconds(1))
    #expect(count == 0)
  }

  @Test(.timeLimit(.minutes(1)))
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `cancellation before sleep does not add sleep`() async throws {
    var count = 0

    let task = Task.immediate { [clock] in
      withUnsafeCurrentTask { task in
        task?.cancel()
      }
      try await clock.sleep(for: .seconds(1))
      count += 1
    }

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    #expect(count == 0)
    await testClock.advance(by: .seconds(1))
    #expect(count == 0)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: 1...1 /*000*/
  )
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `racing sleep and cancellation stress test`(_: Int) async throws {
    let completed = LockIsolated(0)
    let attemptCount = 1_000
    var sleepTasks: [Task<Void, Never>] = []

    for _ in 1...attemptCount {
      let started = LockIsolated(false)
      let sleepTask = LockIsolated<Task<Void, Never>?>(nil)
      let cancellationTask = Task.immediate { @concurrent in
        while !started.withLock(\.self) || sleepTask.withLock({ $0 == nil }) {
          await Task.yield()
        }
        sleepTask.withLock { $0?.cancel() }
      }
      let task = Task.immediate { [clock] in
        started.withLock { $0 = true }
        do {
          try await clock.sleep(for: .seconds(1))
        } catch {
        }
        completed.withLock { $0 += 1 }
      }
      sleepTasks.append(task)
      sleepTask.withLock { $0 = task }
      await cancellationTask.value
    }
    for task in sleepTasks {
      await task.value
    }

    #expect(completed.withLock(\.self) == attemptCount)
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `advance cannot move time backwards`() async throws {

    await testClock.advance(by: .seconds(10))
    let now = TestClock<Duration>.Instant(offset: .seconds(10))
    #expect(testClock.now == now)

    await testClock.advance(to: .init(offset: .seconds(5)))
    #expect(testClock.now == now)

    await testClock.advance(by: .seconds(-5))
    #expect(testClock.now == now)
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `sleep captures isolation from custom actors`() async throws {
    let worker = CustomIsolation()

    var taskFinished = false
    let task = Task.immediate { [clock] in
      try await worker.run { worker in
        for _ in 1...10_000 {
          try await clock.sleep(for: .seconds(1))
          worker.count += 1
        }
      }
      taskFinished = true
    }
    try await Task.sleep(for: .seconds(0.1))

    await testClock.advance(by: .seconds(10_000))
    let count = await worker.count
    #expect(count == 10_000)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `sleep(until:tolerance) captures isolation`() async throws {
    let worker = CustomIsolation()

    var taskFinished = false
    let task = Task.immediate { [clock] in
      try await worker.run { worker in
        func open(clock: some NonsendingClock<Duration>) async throws {
          try await clock.sleep(until: clock.now.advanced(by: .seconds(1)), tolerance: nil)
        }
        for _ in 1...1_000 {
          try await open(clock: clock)
          worker.count += 1
        }
      }
      taskFinished = true
    }
    try await Task.sleep(for: .seconds(0.1))

    await testClock.advance(by: .seconds(1_000))
    let count = await worker.count
    #expect(count == 1_000)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `AnyClock preserves isolation`() async throws {
    let clock = clock
    let erasedClock = AnyClock(clock)
    let worker = CustomIsolation()

    var taskFinished = false
    let task = Task.immediate {
      try await worker.run { worker in
        for _ in 1...1_000 {
          try await erasedClock.sleep(for: .seconds(1))
          worker.count += 1
        }
      }
      taskFinished = true
    }
    try await Task.sleep(for: .seconds(0.1))

    await testClock.advance(by: .seconds(1_000))
    let count = await worker.count
    #expect(count == 1_000)
    #expect(taskFinished == true)
    try await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `timers preserve custom isolation`() async throws {
    let worker = CustomIsolation()

    var taskFinished = false
    let task = Task.immediate { [clock] in
      await worker.run { worker in
        for await _ in clock.timer(interval: .seconds(1)).prefix(1_000) {
          worker.count += 1
        }
      }
      taskFinished = true
    }
    try await Task.sleep(for: .seconds(0.1))

    await testClock.advance(by: .seconds(1_000))
    let count = await worker.count
    #expect(count == 1_000)
    #expect(taskFinished == true)
    await task.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `timer iterator preserves custom isolation`() async throws {
    let worker = CustomIsolation()

    var taskFinished = false
    let task = Task.immediate { [clock] in
      await worker.run { worker in
        var iterator = clock.timer(interval: .seconds(1)).makeAsyncIterator()
        for _ in 1...1_000 {
          guard await iterator.next() != nil else { return }
          worker.count += 1
        }
      }
      taskFinished = true
    }
    try await Task.sleep(for: .seconds(0.1))

    await testClock.advance(by: .seconds(1_000))
    let count = await worker.count
    #expect(count == 1_000)
    #expect(taskFinished == true)
    await task.value
  }

  #if IssueReporting
    @Test
    @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
    func `reports issue when sleeping from nonisolated context`() async throws {
      var task: Task<Void, any Error>?
      expectReportsIssue {
        task = Task.immediate { @concurrent [clock] in
          try await clock.sleep(for: .seconds(1))
        }
      } matching: {
        $0.description.contains("'TestClock' cannot sleep in nonisolated contexts")
      }
      await testClock.advance(by: .seconds(1))
      try await task?.value
    }

    @Test
    @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
    func `sleeps until advanced from nonisolated context`() async throws {
      let finished = LockIsolated(false)
      var task: Task<Void, any Error>?
      expectReportsIssue {
        task = Task.immediate { @concurrent [clock] in
          try await clock.sleep(for: .seconds(2))
          finished.withLock { $0 = true }
        }
      } matching: {
        $0.description.contains("'TestClock' cannot sleep in nonisolated contexts")
      }
      await testClock.advance(by: .seconds(1))
      #expect(throws: (any Error).self) { try testClock.checkSleeps() }
      #expect(finished.withLock { $0 } == false)

      await testClock.advance(by: .seconds(1))
      try await task?.value
      #expect(finished.withLock { $0 } == true)
      try testClock.checkSleeps()
    }

    @Test
    @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
    func `cancels sleep from nonisolated context`() async throws {
      var task: Task<Void, any Error>?
      expectReportsIssue {
        task = Task.immediate { @concurrent [clock] in
          try await clock.sleep(for: .seconds(1))
        }
      } matching: {
        $0.description.contains("'TestClock' cannot sleep in nonisolated contexts")
      }
      task?.cancel()
      await #expect(throws: CancellationError.self) { try await task?.value }
      try testClock.checkSleeps()
    }
  #endif

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `reentrant units of work`() async throws {
    let task = Task.immediate { [clock] in
      var count = 0
      try await clock.sleep(for: .seconds(1))
      count += 1
      try await clock.sleep(for: .seconds(1))
      count += 1
      try await clock.sleep(for: .seconds(1))
      count += 1
      try await clock.sleep(for: .seconds(1))
      count += 1
      try await clock.sleep(for: .seconds(1))
      count += 1
      return count
    }
    await testClock.advance(by: .seconds(5))
    let count = try await task.value
    #expect(count == 5)
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `run throws when it times out`() async throws {
    let task = Task.immediate { [clock] in
      try await clock.sleep(for: .seconds(1))
      _ = { Thread.sleep(forTimeInterval: 1) }()
    }

    let error = await #expect(throws: TestClock<Duration>.TimeoutError.self) {
      try await testClock.run(timeout: .milliseconds(1))
    }
    #expect(error?.duration == .milliseconds(1))
    #expect(error?.description.contains("Expected all sleeps to finish") == true)

    task.cancel()
    try? await task.value
  }

  @Test(.timeLimit(.minutes(1)))
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `run throws when an unbounded timer times out`() async throws {
    let task = Task.immediate { [clock] in
      while true {
        try await clock.sleep(for: .seconds(1))
      }
    }

    await #expect(throws: TestClock<Duration>.TimeoutError.self) {
      try await testClock.run(timeout: .milliseconds(100))
    }

    task.cancel()
    try? await task.value
  }

  @Test(.timeLimit(.minutes(1)))
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `run throws cancellation error when cancelled`() async throws {
    let timer = Task.immediate { [clock] in
      while true {
        try await clock.sleep(for: .seconds(1))
      }
    }
    let run = Task.immediate { [testClock] in
      try await testClock.run()
    }

    run.cancel()
    await #expect(throws: CancellationError.self) {
      try await run.value
    }

    timer.cancel()
    try? await timer.value
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `check sleeps`() async throws {
    _ = Task.immediate { [clock] in try await clock.sleep(for: .seconds(0)) }
    #expect(throws: TestClock<Duration>.SuspensionError.self) {
      try testClock.checkSleeps()
    }
    try await testClock.run()
  }

  @Test
  @available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *)
  func `ordering of sleep deadlines is kept`() async throws {
    var events: [Int] = []
    for index in 1...10 {
      _ = Task.immediate { [clock] in
        try await clock.sleep(for: .seconds(11 - index))
        events.append(index)
      }
    }
    try await testClock.run()
    #expect(events == Array(1...10).reversed())
  }
}

private actor CustomIsolation {
  var count = 0
}
