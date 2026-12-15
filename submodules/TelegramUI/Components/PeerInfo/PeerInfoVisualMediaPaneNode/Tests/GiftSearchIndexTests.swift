import XCTest

private struct Gift: Equatable {
    let title: String
    let number: Int32?

    var searchData: (text: String, number: Int32?) {
        return ((self.number.flatMap { "\(self.title) #\($0)" } ?? self.title).lowercased(), self.number)
    }
}

/// The index as it used to be: rebuilt for the whole list on every change.
private struct EagerIndex {
    var entries: [GiftSearchIndex<Gift>.Entry] = []

    mutating func setItems(_ items: [Gift]) {
        self.entries = items.enumerated().map { index, item in
            let data = item.searchData
            return GiftSearchIndex<Gift>.Entry(index: index, text: data.text, number: data.number)
        }
    }
}

final class GiftSearchIndexTests: XCTestCase {
    private final class Counter {
        var count = 0
    }

    private func makeIndex(_ counter: Counter = Counter()) -> GiftSearchIndex<Gift> {
        return GiftSearchIndex<Gift>(describe: { gift in
            counter.count += 1
            return gift.searchData
        })
    }

    private let gifts = [Gift(title: "Plush Pepe", number: 7), Gift(title: "Durov's Cap", number: 77), Gift(title: "Plush Pepe", number: 70), Gift(title: "Delicious Cake", number: nil), Gift(title: "Swiss Watch", number: 7)]

    func testNothingIsMadeUntilAQueryAsks() {
        let counter = Counter()
        var index = self.makeIndex(counter)
        for _ in 0 ..< 50 {
            index.setItems(self.gifts)
        }
        XCTAssertEqual(counter.count, 0)
        XCTAssertEqual(index.entries().count, self.gifts.count)
        XCTAssertEqual(counter.count, self.gifts.count, "only the last list is made into entries")
        let _ = index.entries()
        XCTAssertEqual(counter.count, self.gifts.count, "and only once")
    }

    func testEmpty() {
        var index = self.makeIndex()
        XCTAssertEqual(index.entries(), [])
        index.setItems([])
        XCTAssertEqual(index.entries(), [])
        XCTAssertEqual(GiftSearchIndex<Gift>.matches([], query: "pepe"), [])
    }

    func testListChangesBetweenQueries() {
        var index = self.makeIndex()
        index.setItems(self.gifts)
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(index.entries(), query: "pepe"), [0, 2])
        // The gifts change while the query stays: the next search sees the new list.
        index.setItems(Array(self.gifts.reversed()))
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(index.entries(), query: "pepe"), [2, 4])
        index.setItems([])
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(index.entries(), query: "pepe"), [])
    }

    func testEntriesAreOfTheListAsItWasSet() {
        var index = self.makeIndex()
        var list = self.gifts
        index.setItems(list)
        list.removeAll()
        XCTAssertEqual(index.entries().count, self.gifts.count)
    }

    func testMatching() {
        var index = self.makeIndex()
        index.setItems(self.gifts)
        let entries = index.entries()
        // The exact number first, then the gifts that merely contain it, each in order.
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(entries, query: "7"), [0, 4, 1, 2])
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(entries, query: "#7"), [0, 4, 1, 2])
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(entries, query: "77"), [1])
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(entries, query: "cake"), [3])
        XCTAssertEqual(GiftSearchIndex<Gift>.matches(entries, query: "none"), [])
    }

    /// Any order of list changes and searches finds what the index rebuilt on every change found.
    func testMatchesTheEagerIndex() {
        var state: UInt64 = 15122026
        func random(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        let titles = ["Plush Pepe", "Durov's Cap", "Swiss Watch", "Delicious Cake", "Ion Gem"]
        let queries = ["pepe", "7", "#7", "1", "#1", "cap", "e", "swiss watch #3", "absent", "#"]
        var lazyIndex = self.makeIndex()
        var eager = EagerIndex()
        var searches = 0
        for _ in 0 ..< 5000 {
            if random(3) != 0 {
                let items = (0 ..< random(20)).map { _ in Gift(title: titles[random(titles.count)], number: random(4) == 0 ? nil : Int32(random(30))) }
                lazyIndex.setItems(items)
                eager.setItems(items)
            } else {
                let query = queries[random(queries.count)]
                XCTAssertEqual(lazyIndex.entries(), eager.entries)
                XCTAssertEqual(GiftSearchIndex<Gift>.matches(lazyIndex.entries(), query: query), GiftSearchIndex<Gift>.matches(eager.entries, query: query))
                searches += 1
            }
        }
        XCTAssertGreaterThan(searches, 1000)
    }
}
