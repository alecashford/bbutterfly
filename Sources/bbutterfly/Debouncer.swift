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
    private let watchOnly: Bool
    private var eventTap: CFMachPort?

    init(config: Config, watchOnly: Bool) {
        self.filter = ChatterFilter(config: config)
        self.logSuppressions = config.logSuppressions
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
        log("config reloaded — threshold \(config.thresholdMs) ms, "
          + "\(config.excludeKeycodes.count) key(s) excluded")
    }

    // MARK: - Event handling

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The OS disables a tap if its callback is slow, or if the user types
        // while it is being created. Re-enable it so the daemon self-heals.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            log("event tap was disabled by the system — re-enabled")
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

        let now = DispatchTime.now().uptimeNanoseconds
        switch type {
        case .keyDown:
            let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            switch filter.keyDown(keycode: keycode, isAutorepeat: repeating, nowNs: now) {
            case .pass:
                return pass
            case .suppressChatter(let intervalNs, let count):
                if logSuppressions {
                    log(String(format:
                        "suppressed chatter on keycode %d (Δ%.1f ms) — #%d for this key",
                        Int(keycode), Double(intervalNs) / 1_000_000, count))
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
