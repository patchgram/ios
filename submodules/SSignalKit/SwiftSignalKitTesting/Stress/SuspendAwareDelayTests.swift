import XCTest
import Foundation
#if SSK_LEGACY
import SwiftSignalKitLegacy
#else
import SwiftSignalKit2
#endif

private final class Token {
}

/// `suspendAwareDelay` on both sides of its 1.1 × granularity threshold: below it an exact timer, above it one
/// wall-clock timer that may fire up to `granularity` late. Never early, never after a dispose, and nothing is kept
/// alive by a timer that fired or was cancelled.
final class SuspendAwareDelayTests: XCTestCase {
    private func waitFor(_ seconds: Double) {
        let waited = self.expectation(description: "waited")
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            waited.fulfill()
        }
        self.wait(for: [waited], timeout: seconds + 5.0)
    }

    private func flush(_ queue: Queue) {
        for _ in 0 ..< 2 {
            queue.sync {
            }
        }
    }

    func testFiresWithinItsWindow() {
        let queue = Queue(name: "suspend.window")
        // (timeout, granularity)
        let cases: [(Double, Double)] = [(0.0, 4.0), (0.05, 4.0), (0.2, 0.2), (0.22, 0.2), (0.23, 0.2), (0.3, 0.1), (0.5, 0.05), (1.0, 0.5), (-1.0, 0.1)]
        let elapsed = Atomic<[Int: Double]>(value: [:])
        var disposables: [Disposable] = []
        let done = self.expectation(description: "fired")
        done.expectedFulfillmentCount = cases.count
        for (index, value) in cases.enumerated() {
            let start = CFAbsoluteTimeGetCurrent()
            disposables.append((Signal<Void, NoError>.single(Void()) |> suspendAwareDelay(value.0, granularity: value.1, queue: queue)).start(next: { _ in
                let time = CFAbsoluteTimeGetCurrent() - start
                let _ = elapsed.modify { current in
                    var current = current
                    current[index] = time
                    return current
                }
            }, completed: {
                done.fulfill()
            }))
        }
        self.wait(for: [done], timeout: 10.0)
        for (index, value) in cases.enumerated() {
            let time = elapsed.with { $0[index] } ?? -1.0
            XCTAssertGreaterThanOrEqual(time, max(0.0, value.0) - 0.005, "timeout \(value.0), granularity \(value.1)")
            // 0.25 s of slack for a loaded machine.
            XCTAssertLessThan(time, max(0.0, value.0) + value.1 + 0.25, "timeout \(value.0), granularity \(value.1)")
        }
        for disposable in disposables {
            disposable.dispose()
        }
    }

    func testNothingFiresAfterDispose() {
        let queue = Queue(name: "suspend.dispose")
        let fired = Atomic<Int>(value: 0)
        for granularity in [0.02, 1.0] {
            for index in 0 ..< 50 {
                let disposable = (Signal<Void, NoError>.single(Void()) |> suspendAwareDelay(0.15, granularity: granularity, queue: queue)).start(next: { _ in
                    let _ = fired.modify { $0 + 1 }
                })
                // At once, from another queue a little later, and on the timer's own queue.
                switch index % 3 {
                case 0:
                    disposable.dispose()
                case 1:
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                        disposable.dispose()
                    }
                default:
                    queue.async {
                        disposable.dispose()
                    }
                }
            }
        }
        self.waitFor(0.5)
        XCTAssertEqual(fired.with { $0 }, 0)
    }

    func testDisposeAfterFiringStopsTheSource() {
        let queue = Queue(name: "suspend.live")
        let pipe = ValuePipe<Int>()
        let values = Atomic<[Int]>(value: [])
        let started = self.expectation(description: "started")
        let source = Signal<Int, NoError> { subscriber in
            let disposable = pipe.signal().start(next: { subscriber.putNext($0) })
            started.fulfill()
            return disposable
        }
        let disposable = (source |> suspendAwareDelay(0.1, granularity: 0.02, queue: queue)).start(next: { value in
            let _ = values.modify { $0 + [value] }
        })
        self.wait(for: [started], timeout: 5.0)
        self.flush(queue)
        pipe.putNext(1)
        disposable.dispose()
        pipe.putNext(2)
        disposable.dispose()
        XCTAssertEqual(values.with { $0 }, [1])
    }

    func testNothingIsRetainedAfterFiringOrDispose() {
        let queue = Queue(name: "suspend.leak")
        for (timeout, granularity) in [(0.05, 1.0), (0.1, 0.02)] {
            for disposes in [false, true] {
                weak var weakToken: Token?
                let fired = self.expectation(description: "fired")
                fired.isInverted = disposes
                autoreleasepool {
                    let token = Token()
                    weakToken = token
                    let signal = Signal<Token, NoError> { [token] subscriber in
                        subscriber.putNext(token)
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    let disposable = (signal |> suspendAwareDelay(timeout, granularity: granularity, queue: queue)).start(next: { [token] _ in
                        withExtendedLifetime(token) {
                        }
                        fired.fulfill()
                    })
                    if disposes {
                        disposable.dispose()
                    }
                }
                self.wait(for: [fired], timeout: disposes ? 0.3 : 5.0)
                self.flush(queue)
                XCTAssertNil(weakToken, "timeout \(timeout), disposed \(disposes)")
            }
        }
    }

    /// Callers such as `let _ = signal.start()` drop the handle and still expect the timer.
    func testFiresWithoutAnyoneHoldingTheHandle() {
        let queue = Queue(name: "suspend.dropped")
        let fired = self.expectation(description: "fired")
        fired.expectedFulfillmentCount = 2
        for granularity in [0.02, 1.0] {
            let _ = (Signal<Void, NoError>.single(Void()) |> suspendAwareDelay(0.1, granularity: granularity, queue: queue)).start(next: { _ in
                fired.fulfill()
            })
        }
        self.wait(for: [fired], timeout: 5.0)
    }

    /// The polls' shape: `(request |> then(.complete() |> suspendAwareDelay(…))) |> restart`.
    func testRestartLoopPollsUntilDisposed() {
        for queue in [Queue(name: "suspend.restart"), Queue.concurrentDefaultQueue()] {
            let requests = Atomic<[Double]>(value: [])
            let poll = Signal<Int, NoError> { subscriber in
                let _ = requests.modify { $0 + [CFAbsoluteTimeGetCurrent()] }
                subscriber.putNext(1)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let disposable = ((poll |> then(.complete() |> suspendAwareDelay(0.1, granularity: 0.02, queue: queue))) |> restart).start()
            self.waitFor(0.75)
            disposable.dispose()
            self.waitFor(0.05)
            let times = requests.with { $0 }
            XCTAssertGreaterThanOrEqual(times.count, 4)
            XCTAssertLessThanOrEqual(times.count, 8)
            for index in 1 ..< times.count {
                XCTAssertGreaterThanOrEqual(times[index] - times[index - 1], 0.1 - 0.005)
            }
            self.waitFor(0.3)
            XCTAssertEqual(requests.with { $0.count }, times.count, "a disposed loop keeps polling")
        }
    }

    /// Disposing at the moment the timer fires: the source, if it was started at all, is always disposed.
    func testDisposeRacingTheTimer() {
        let started = Atomic<Int>(value: 0)
        let disposed = Atomic<Int>(value: 0)
        let source = Signal<Void, NoError> { _ in
            let _ = started.modify { $0 + 1 }
            return ActionDisposable {
                let _ = disposed.modify { $0 + 1 }
            }
        }
        for index in 0 ..< 600 {
            let disposable = (source |> suspendAwareDelay(0.03, granularity: 0.001, queue: Queue.concurrentDefaultQueue())).start()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.027 + Double(index % 60) * 0.0001) {
                disposable.dispose()
            }
            if index % 20 == 0 {
                usleep(1000)
            }
        }
        self.waitFor(0.5)
        XCTAssertGreaterThan(started.with { $0 }, 0)
        XCTAssertEqual(started.with { $0 }, disposed.with { $0 })
    }
}
