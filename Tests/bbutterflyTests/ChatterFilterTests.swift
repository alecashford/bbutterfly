import XCTest
@testable import bbutterfly

/// Unit tests for the pure debounce logic. No CoreGraphics, no real clock and
/// no permissions: every timestamp is supplied explicitly, so the suite is
/// fully deterministic and runs anywhere (including CI).
final class ChatterFilterTests: XCTestCase {

    /// Nanoseconds per millisecond — keeps the timestamps below readable.
    private let ms: UInt64 = 1_000_000

    private func makeFilter(
        thresholdMs: Double = 45,
        suppressPairedKeyUp: Bool = true,
        exclude: [Int] = []
    ) -> ChatterFilter {
        ChatterFilter(config: Config(
            thresholdMs: thresholdMs,
            suppressPairedKeyUp: suppressPairedKeyUp,
            logSuppressions: false,
            excludeKeycodes: exclude
        ))
    }

    // MARK: keyDown

    func testFirstPressAlwaysPasses() {
        var filter = makeFilter()
        XCTAssertEqual(filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0), .pass)
    }

    func testRepeatWithinThresholdIsSuppressedAsChatter() {
        var filter = makeFilter(thresholdMs: 45)
        XCTAssertEqual(filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0), .pass)
        XCTAssertEqual(
            filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 20 * ms),
            .suppressChatter(intervalNs: 20 * ms, count: 1)
        )
    }

    func testRepeatOutsideThresholdPasses() {
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        XCTAssertEqual(filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 60 * ms), .pass)
    }

    func testAutorepeatIsNeverSuppressed() {
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        // An OS autorepeat 5 ms later is well inside the threshold but must pass.
        XCTAssertEqual(filter.keyDown(keycode: 0, isAutorepeat: true, nowNs: 5 * ms), .pass)
    }

    func testExcludedKeycodeIsNeverSuppressed() {
        var filter = makeFilter(thresholdMs: 45, exclude: [53])
        _ = filter.keyDown(keycode: 53, isAutorepeat: false, nowNs: 0)
        XCTAssertEqual(filter.keyDown(keycode: 53, isAutorepeat: false, nowNs: 1 * ms), .pass)
    }

    func testDifferentKeysDoNotInterfere() {
        var filter = makeFilter(thresholdMs: 45)
        XCTAssertEqual(filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0), .pass)
        // A different key 1 ms later is a genuine press, not chatter.
        XCTAssertEqual(filter.keyDown(keycode: 1, isAutorepeat: false, nowNs: 1 * ms), .pass)
    }

    func testSuppressionCountAccumulatesPerKey() {
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        XCTAssertEqual(
            filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 5 * ms),
            .suppressChatter(intervalNs: 5 * ms, count: 1)
        )
        // The baseline stays at the last *accepted* press (0), so 8 ms still chatters.
        XCTAssertEqual(
            filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 8 * ms),
            .suppressChatter(intervalNs: 8 * ms, count: 2)
        )
    }

    func testGenuinePressResetsTheBaseline() {
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)          // accepted
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 100 * ms)   // accepted
        // 20 ms after the second accepted press → chatter against the new baseline.
        XCTAssertEqual(
            filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 120 * ms),
            .suppressChatter(intervalNs: 20 * ms, count: 1)
        )
    }

    // MARK: keyUp

    func testKeyUpPairedWithSuppressedKeyDownIsSuppressed() {
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 10 * ms)   // suppressed
        XCTAssertEqual(filter.keyUp(keycode: 0, nowNs: 12 * ms), .suppressPairedKeyUp)
    }

    func testKeyUpWithoutSuppressedKeyDownPasses() {
        var filter = makeFilter()
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        XCTAssertEqual(filter.keyUp(keycode: 0, nowNs: 5 * ms), .pass)
    }

    func testPairedKeyUpIsSuppressedOnlyOnce() {
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 10 * ms)
        XCTAssertEqual(filter.keyUp(keycode: 0, nowNs: 12 * ms), .suppressPairedKeyUp)
        XCTAssertEqual(filter.keyUp(keycode: 0, nowNs: 14 * ms), .pass)
    }

    func testStaleKeyUpPassesSoAKeyIsNeverStranded() {
        // If the paired keyUp never arrives and the window lapses, a later
        // keyUp must pass — leaving a key stuck down would be far worse.
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 10 * ms)   // suppressed
        XCTAssertEqual(filter.keyUp(keycode: 0, nowNs: 500 * ms), .pass)      // > 200 ms window
    }

    func testPairedKeyUpDroppingCanBeDisabled() {
        var filter = makeFilter(thresholdMs: 45, suppressPairedKeyUp: false)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 10 * ms)
        XCTAssertEqual(filter.keyUp(keycode: 0, nowNs: 12 * ms), .pass)
    }

    // MARK: live config changes

    func testApplyConfigChangesThresholdLive() {
        var filter = makeFilter(thresholdMs: 45)
        _ = filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 0)
        // Tighten the threshold; a 30 ms repeat is now outside it and passes.
        filter.apply(config: Config(thresholdMs: 20))
        XCTAssertEqual(filter.keyDown(keycode: 0, isAutorepeat: false, nowNs: 30 * ms), .pass)
    }
}
