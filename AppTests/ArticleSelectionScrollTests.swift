import XCTest
@testable import PaperRssDesktop

final class ArticleSelectionScrollTests: XCTestCase {
    func testEdgePressMakesProgressAtBothRefreshRatesAndSettlesWithoutOvershoot() {
        for target: CGFloat in [-360, 360] {
            for hz in [60, 120] {
                var motion = ArticleScrollMotion(position: 0)
                for frame in 1...hz {
                    let previous = motion.position
                    let finished = motion.advance(to: target, elapsed: 1 / Double(hz), repeating: false)
                    XCTAssertGreaterThanOrEqual(motion.position / target, previous / target)
                    XCTAssertLessThanOrEqual(motion.position / target, 1)
                    if frame == hz / 10 {
                        XCTAssertTrue((0.5...0.8).contains(motion.position / target))
                    }
                    if finished { break }
                }
                XCTAssertEqual(motion.position, target)
                XCTAssertEqual(motion.velocity, 0)
            }
        }
    }

    func testReaderStallDoesNotSkipMostOfTheScroll() {
        var motion = ArticleScrollMotion(position: 0)
        _ = motion.advance(to: 360, elapsed: 1.0 / 60, repeating: false)
        let before = motion.position
        XCTAssertFalse(motion.advance(to: 360, elapsed: 0.15, repeating: false))
        XCTAssertGreaterThan(motion.position, before)
        XCTAssertLessThan(motion.position - before, 360 / 4)
    }

    func testRepeatedLateFramesCannotKeepSelectionBehindIndefinitely() {
        var motion = ArticleScrollMotion(position: 0)
        // Only five callbacks in half a second, during sustained load.
        for _ in 0..<5 {
            _ = motion.advance(to: 360, elapsed: 0.1, repeating: false)
        }
        XCTAssertEqual(motion.position, 360)
        XCTAssertEqual(motion.velocity, 0)
    }

    func testRepeatRetainsMomentumAndReversingDoesNotDriftInOldDirection() {
        var motion = ArticleScrollMotion(position: 0)
        _ = motion.advance(to: 360, elapsed: 1.0 / 60, repeating: true)
        _ = motion.advance(to: 360, elapsed: 1.0 / 60, repeating: true)
        var restarted = ArticleScrollMotion(position: motion.position)
        _ = restarted.advance(to: 450, elapsed: 1.0 / 60, repeating: true)
        _ = motion.advance(to: 450, elapsed: 1.0 / 60, repeating: true)
        XCTAssertGreaterThan(motion.position, restarted.position)
        let before = motion.position
        _ = motion.advance(to: 0, elapsed: 1.0 / 60, repeating: true)
        XCTAssertLessThan(motion.position, before)
        XCTAssertGreaterThanOrEqual(motion.position, 0)
    }
}
