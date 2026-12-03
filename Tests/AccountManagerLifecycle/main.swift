let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
func fixture() throws -> TransactionFixture<TestTypes> {
    let path = directory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    return try TransactionFixture(basePath: path.path)
}

do {
    let f = try fixture()
    gate(f, false)
    let complete = DispatchSemaphore(value: 0)
    let subscription = f.transaction(ignoreDisabled: false) { _ in 1 }.start(completed: { complete.signal() })
    f.queue.sync {}
    expect(f.started.with { $0 } == 0, "disabled transactions do not acquire the file lock")
    gate(f, true)
    wait(complete, "pending transaction completes after resume")
    expect(f.started.with { $0 } == 1, "un-cancelled pending transaction runs once")
    subscription.dispose()
}

do {
    let f = try fixture()
    let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), drained = DispatchSemaphore(value: 0)
    let first = f.transaction(ignoreDisabled: false) { _ in entered.signal(); release.wait(); return 1 }.start()
    wait(entered, "first transaction is in flight")
    expect(!checkFileUnlocked(f.lockPath), "in-flight transaction holds real flock")
    f.setCanBeginTransactions(false, afterTransactionIfRunning: {
        expect(checkFileUnlocked(f.lockPath), "suspension barrier runs after in-flight unlock")
        drained.signal()
    })
    let second = f.transaction(ignoreDisabled: false) { _ in 2 }.start()
    release.signal()
    wait(drained, "current transaction drains")
    f.queue.sync {}
    expect(f.started.with { $0 } == 1, "work queued after disable cannot reopen the lock")
    second.dispose(); first.dispose()
}

do {
    let f = try fixture()
    gate(f, false)
    let values = Atomic<[Int]>(value: [])
    let done = DispatchSemaphore(value: 0)
    var subscriptions: [Disposable] = []
    for index in 0 ..< 5 {
        subscriptions.append(f.transaction(ignoreDisabled: false) { _ in
            _ = values.modify { $0 + [index] }
            if index == 4 { done.signal() }
        }.start())
    }
    subscriptions[2].dispose()
    f.queue.sync {}
    gate(f, true)
    wait(done, "resumed queue drains")
    expect(values.with { $0 } == [0, 1, 3, 4], "FIFO preserves non-cancelled writes and skips cancelled work")
    for subscription in subscriptions { subscription.dispose() }
}

do {
    let f = try fixture()
    gate(f, false)
    let pausedAgain = DispatchSemaphore(value: 0), finalDone = DispatchSemaphore(value: 0)
    let first = f.transaction(ignoreDisabled: false) { _ in
        f.setCanBeginTransactions(false, afterTransactionIfRunning: { pausedAgain.signal() })
    }.start()
    let second = f.transaction(ignoreDisabled: false) { _ in finalDone.signal() }.start()
    f.queue.sync {}
    gate(f, true)
    wait(pausedAgain, "disable can interrupt resumed queue between transactions")
    f.queue.sync {}
    expect(f.started.with { $0 } == 1, "resume does not synchronously execute every pending transaction")
    gate(f, true)
    wait(finalDone, "remaining write survives second pause")
    first.dispose(); second.dispose()
}

do {
    let f = try fixture()
    gate(f, false)
    weak var captured: CaptureToken?
    var disposable: Disposable?
    do {
        let token = CaptureToken()
        captured = token
        disposable = f.transaction(ignoreDisabled: false) { [token] _ in _ = token }.start()
    }
    f.queue.sync {}
    disposable?.dispose()
    f.queue.sync {}
    expect(captured == nil, "cancelled paused closures release captured objects")
    expect(f.started.with { $0 } == 0, "cancelled work never enters storage")
}

do {
    let f = try fixture()
    let holdingQueue = DispatchSemaphore(value: 0), releaseQueue = DispatchSemaphore(value: 0)
    f.queue.justDispatch { holdingQueue.signal(); releaseQueue.wait() }
    wait(holdingQueue, "queue is blocked before subscription")
    let cancelled = f.transaction(ignoreDisabled: false) { _ in 1 }.start()
    cancelled.dispose()
    releaseQueue.signal()
    gate(f, false)
    expect(f.started.with { $0 } == 0, "dispose before enqueue prevents transaction")
}

do {
    let f = try fixture()
    gate(f, false)
    let cancelled = f.transaction(ignoreDisabled: true) { _ in 1 }.start()
    f.queue.sync {}
    expect(f.started.with { $0 } == 0, "ignoreDisabled is not permission to acquire a lock during suspension")
    cancelled.dispose()
}

if !failures.isEmpty { print("\(failures.count) lifecycle failures"); exit(1) }
print("PASS: AccountManager scheduling, cancellation, FIFO and real file-lock suspension barriers")
