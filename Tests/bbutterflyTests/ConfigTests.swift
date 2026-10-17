import XCTest
@testable import bbutterfly

/// Tests for config decoding and — most importantly — the threshold clamp
/// that makes it impossible to mistype a config into an unusable keyboard.
final class ConfigTests: XCTestCase {

    private func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    // MARK: threshold clamp (the safety guarantee)

    func testInRangeThresholdIsKept() {
        XCTAssertEqual(Config(thresholdMs: 45).thresholdMs, 45)
    }

    func testAbsurdlyHighThresholdIsClampedToMax() {
        XCTAssertEqual(Config(thresholdMs: 5000).thresholdMs, Config.maxThresholdMs)
    }

    func testNegativeThresholdIsClampedToZero() {
        XCTAssertEqual(Config(thresholdMs: -10).thresholdMs, 0)
    }

    func testNonFiniteThresholdFallsBackToDefault() {
        XCTAssertEqual(Config(thresholdMs: .nan).thresholdMs, 45)
        XCTAssertEqual(Config(thresholdMs: .infinity).thresholdMs, 45)
    }

    func testDecodedThresholdIsClamped() throws {
        XCTAssertEqual(try decode(#"{"thresholdMs": 99999}"#).thresholdMs, Config.maxThresholdMs)
    }

    // MARK: tolerant decoding

    func testEmptyObjectDecodesToDefaults() throws {
        let config = try decode("{}")
        XCTAssertEqual(config.thresholdMs, 45)
        XCTAssertTrue(config.suppressPairedKeyUp)
        XCTAssertTrue(config.logSuppressions)
        XCTAssertTrue(config.logNearMisses)
        XCTAssertEqual(config.excludeKeycodes, [])
    }

    func testPartialObjectKeepsDefaultsForMissingFields() throws {
        let config = try decode(#"{"thresholdMs": 30}"#)
        XCTAssertEqual(config.thresholdMs, 30)
        XCTAssertTrue(config.suppressPairedKeyUp)   // defaulted
    }

    func testNearMissLoggingCanBeDisabled() throws {
        XCTAssertFalse(try decode(#"{"logNearMisses": false}"#).logNearMisses)
    }

    func testExcludeKeycodesDecodes() throws {
        XCTAssertEqual(try decode(#"{"excludeKeycodes": [49, 53]}"#).excludeKeycodes, [49, 53])
    }
}
