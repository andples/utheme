import XCTest
@testable import UThemeCore

/// The picker's random key and `utheme random`: never the current theme.
final class RandomThemeTests: XCTestCase {
    struct Counter: RandomNumberGenerator {
        var n: UInt64 = 0
        mutating func next() -> UInt64 { n &+= 0x9e3779b97f4a7c15; return n }
    }

    func testNeverPicksTheCurrentTheme() {
        var g = Counter()
        var seen = Set<String>()
        for _ in 0..<200 {
            let id = Engine.randomPick(["a", "b", "c", "b"], excluding: "b", using: &g)
            XCTAssertNotNil(id)
            XCTAssertNotEqual(id, "b")
            if let id { seen.insert(id) }
        }
        XCTAssertEqual(seen, ["a", "c"], "every other theme comes up")
    }

    func testNothingElseToPick() {
        XCTAssertNil(Engine.randomPick([], excluding: nil))
        XCTAssertNil(Engine.randomPick(["a"], excluding: "a"))
        XCTAssertNil(Engine.randomPick(["a", "a"], excluding: "a"))
        XCTAssertEqual(Engine.randomPick(["a"], excluding: nil), "a")
        XCTAssertEqual(Engine.randomPick(["a", "b"], excluding: "a"), "b")
    }
}
