import CoreGraphics
import Foundation

/// Installs a session-level `CGEventTap` and runs every key event through a
/// `ChatterFilter`. The tap sits upstream of application delivery, so a
/// suppressed event reaches no app at all — including a screen-streaming
/// client such as Moonlight, which reads the keyboard through the normal
/// macOS event stream rather than raw HID.
final class Debouncer {
    private var filter: ChatterFilter
    private var logSuppressions: Bool
    private var logNearMisses: Bool
    private let watchOnly: Bool
    private var eventTap: CFMachPort?

    init(config: Config, watchOnly: Bool) {
        self.filter = ChatterFilter(config: config)
        self.logSuppressions = config.logSuppressions
        self.logNearMisses = config.logNearMisses
        self.watchOnly = watchOnly
    }

    /// Create and enable the event tap. Returns `false` if the OS denied it —
    /// almost always missing Accessibility / Input Monitoring permission.
    func start() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
                 | CGEventMask(1 << CGEventType.keyUp.rawValue)

        // A non-capturing C callback; it recovers `self` from `userInfo`.
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let debouncer = Unmanaged<Debouncer>.fromOpaque(refcon).takeUnretainedValue()
            return debouncer.handle(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,                 // .defaultTap = allowed to suppress
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Adopt a new config without restarting the daemon or rebuilding the tap.
    func reload(config: Config) {
        filter.apply(config: config)
        logSuppressions = config.logSuppressions
        logNearMisses = config.logNearMisses
        log("config reloaded — threshold \(config.thresholdMs) ms, "
          + "\(config.excludeKeycodes.count) key(s) excluded")
    }

    // MARK: - Event handling

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The OS disables a tap if its callback is slow, or if the user types
        // while it is being created. Re-enable it so the daemon self-heals.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            let reason = type == .tapDisabledByTimeout ? "timeout" : "user input"
            log("event tap was disabled by the system (\(reason)) — re-enabled")
            return Unmanaged.passUnretained(event)
        }

        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        let pass = Unmanaged.passUnretained(event)

        if watchOnly {
            if type == .keyDown {
                let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                log("keyDown  keycode=\(keycode)\(repeating ? "  (autorepeat)" : "")")
            }
            return pass
        }

        let arrivalNs = DispatchTime.now().uptimeNanoseconds
        let now = Self.keystrokeTimeNs(eventTimestamp: event.timestamp, arrivalNs: arrivalNs)
        switch type {
        case .keyDown:
            let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            switch filter.keyDown(keycode: keycode, isAutorepeat: repeating, nowNs: now) {
            case .pass:
                return pass
            case .passNearMiss(let intervalNs):
                if logNearMisses {
                    log(String(format: "near miss on keycode %d (Δ%.1f ms) — passed",
                               Int(keycode), Double(intervalNs) / 1_000_000))
                }
                return pass
            case .suppressChatter(let intervalNs, let count):
                if logSuppressions {
                    log(String(format:
                        "suppressed chatter on keycode %d (Δ%.1f ms, delivered %.0f ms late) — #%d for this key",
                        Int(keycode), Double(intervalNs) / 1_000_000,
                        Double(arrivalNs - now) / 1_000_000, count))
                }
                return nil
            case .suppressPairedKeyUp:
                return pass   // unreachable for a keyDown; pass defensively
            }

        case .keyUp:
            if case .suppressPairedKeyUp = filter.keyUp(keycode: keycode, nowNs: now) {
                return nil
            }
            return pass

        default:
            return pass
        }
    }

    /// When the key was actually pressed, in nanoseconds of uptime.
    ///
    /// Intervals must be measured between *presses*, not between callback
    /// invocations. Under load (memory pressure, a slow upstream tap) the
    /// system holds keystrokes and then delivers the backlog in one burst: on
    /// arrival time, genuine presses seconds apart look like sub-millisecond
    /// chatter and get eaten, while jitter stretches real chatter past the
    /// threshold and lets it through. The HID timestamp is immune to both.
    ///
    /// Falls back to arrival time for an event with no usable timestamp.
    static func keystrokeTimeNs(eventTimestamp: CGEventTimestamp, arrivalNs: UInt64) -> UInt64 {
        // CGEventTimestamp is in mach absolute-time units (1:1 with ns on Intel).
        let ns = eventTimestamp &* UInt64(timebase.numer) / UInt64(timebase.denom)
        guard eventTimestamp > 0, ns <= arrivalNs else { return arrivalNs }
        return ns
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    // MARK: - Logging

    private let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private func log(_ message: String) {
        let line = "[\(isoFormatter.string(from: Date()))] \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}
