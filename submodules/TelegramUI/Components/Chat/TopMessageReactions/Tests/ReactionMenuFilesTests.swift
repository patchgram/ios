import Foundation
import SwiftSignalKit
import XCTest

final class ReactionMenuFilesTests: XCTestCase {
    private let requested = Atomic<Set<Int64>>(value: Set())
    private let asked = Atomic<[Set<Int64>]>(value: [])

    /// The answer and how long it took.
    private func open(_ fileIds: [Int64], stored: [Int64: String], remote: Signal<[Int64: String], NoError>) -> (files: [Int64: String]?, time: Double) {
        let done = DispatchSemaphore(value: 0)
        let result = Atomic<[Int64: String]?>(value: nil)
        let start = CFAbsoluteTimeGetCurrent()
        let disposable = (reactionMenuFiles(fileIds: fileIds, requested: self.requested, firstWait: 0.3, local: { _ in .single(stored) }, remote: { [asked] missing in
            let _ = asked.modify { $0 + [Set(missing)] }
            return remote
        })
        |> take(1)).start(next: { files in
            let _ = result.swap(files)
            done.signal()
        })
        XCTAssertEqual(done.wait(timeout: .now() + 5.0), .success)
        let time = CFAbsoluteTimeGetCurrent() - start
        disposable.dispose()
        return (result.with { $0 }, time)
    }

    func testStoredEmojiAskNothing() {
        let (files, time) = self.open([1, 2], stored: [1: "a", 2: "b"], remote: .never())
        XCTAssertEqual(files, [1: "a", 2: "b"])
        XCTAssertLessThan(time, 0.2)
        XCTAssertEqual(self.asked.with { $0 }, [])
    }

    func testAQuickServerAnswerIsInTheFirstMenu() {
        let (files, time) = self.open([1, 2], stored: [1: "a"], remote: .single([2: "b"]) |> delay(0.05, queue: .concurrentDefaultQueue()))
        XCTAssertEqual(files, [1: "a", 2: "b"])
        XCTAssertLessThan(time, 0.25)
        XCTAssertEqual(self.asked.with { $0 }, [[2]], "only the missing one is asked for")
    }

    func testWithoutAnAnswerTheFirstMenuOpensAfterTheWaitAndTheNextAtOnce() {
        let first = self.open([1, 2], stored: [1: "a"], remote: .never())
        XCTAssertEqual(first.files, [1: "a"])
        XCTAssertGreaterThan(first.time, 0.25)
        XCTAssertLessThan(first.time, 1.0)

        let second = self.open([1, 2], stored: [1: "a"], remote: .never())
        XCTAssertEqual(second.files, [1: "a"])
        XCTAssertLessThan(second.time, 0.2)
        XCTAssertEqual(self.asked.with { $0 }, [[2], [2]], "it is asked for again, without waiting")
    }

    func testAnEmojiTheServerDoesNotKnowDelaysNothingLater() {
        let first = self.open([2], stored: [:], remote: .single([:]))
        XCTAssertEqual(first.files, [:])
        let second = self.open([2], stored: [:], remote: .never())
        XCTAssertLessThan(second.time, 0.2)
        let another = self.open([2, 3], stored: [:], remote: .single([3: "c"]))
        XCTAssertEqual(another.files, [3: "c"], "a new emoji gets its moment")
    }

    func testALateAnswerStillArrivesAfterTheMenuIsGone() {
        let stored = expectation(description: "the answer is taken")
        let remote = Signal<[Int64: String], NoError>.single([2: "b"])
        |> delay(0.6, queue: .concurrentDefaultQueue())
        |> afterNext { _ in
            stored.fulfill()
        }
        XCTAssertEqual(self.open([2], stored: [:], remote: remote).files, [:])
        wait(for: [stored], timeout: 3.0)
    }
}
