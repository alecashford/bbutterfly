import CoreGraphics
import Darwin
import XCTest
@testable import bbutterfly

/// Tests for how `Debouncer` dates a key event before handing it to the
/// filter. The filter must see when a key was *pressed*, not when the event
/// tap callback happened to run.
final class KeystrokeTimeTests: XCTestCase {

    private let ms: UInt64 = 1_000_000

    func testHardwareTimestampSharesTheUptimeClock() {
        // A CGEventTimestamp is mach absolute time; converted, it must land on
        // the same clock as the arrival time the debouncer compares it with.
        let stamped = CGEventTimestamp(mach_absolute_time())
        let arrival = DispatchTime.now().uptimeNanoseconds
        let pressed = Debouncer.keystrokeTimeNs(eventTimestamp: stamped, arrivalNs: arrival)
        XCTAssertLessThanOrEqual(pressed, arrival)
        XCTAssertLessThan(arrival - pressed, 5 * ms)
    }

    func testMissingTimestampFallsBackToArrival() {
        XCTAssertEqual(Debouncer.keystrokeTimeNs(eventTimestamp: 0, arrivalNs: 123 * ms), 123 * ms)
    }

    func testFutureTimestampFallsBackToArrival() {
        let future = CGEventTimestamp(mach_absolute_time()) * 2
        let arrival = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(Debouncer.keystrokeTimeNs(eventTimestamp: future, arrivalNs: arrival), arrival)
    }

    func testBacklogFlushedInOneBurstIsNotMistakenForChatter() {
        // Two genuine presses of → 400 ms apart, held up by a stalled system
        // and then delivered 0.1 ms apart. Dated by arrival they look like
        // chatter; dated by press time both must pass.
        var filter = ChatterFilter(config: Config(thresholdMs: 45))
        let base = CGEventTimestamp(mach_absolute_time())
        let arrival = DispatchTime.now().uptimeNanoseconds + 1_000 * ms
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks400ms = 400 * ms * UInt64(timebase.denom) / UInt64(timebase.numer)

        let first = Debouncer.keystrokeTimeNs(eventTimestamp: base, arrivalNs: arrival)
        let second = Debouncer.keystrokeTimeNs(eventTimestamp: base + ticks400ms, arrivalNs: arrival + ms / 10)

        XCTAssertEqual(filter.keyDown(keycode: 124, isAutorepeat: false, nowNs: first), .pass)
        XCTAssertEqual(filter.keyDown(keycode: 124, isAutorepeat: false, nowNs: second), .pass)
    }
}
