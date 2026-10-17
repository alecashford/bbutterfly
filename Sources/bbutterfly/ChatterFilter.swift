import Foundation

/// Pure chatter-detection logic, with no dependency on CoreGraphics and no
/// clock of its own — every decision is a function of the timestamps it is
/// given. `Debouncer` feeds it real key events read from the OS event tap;
/// the test suite feeds it synthetic events with controlled timestamps.
struct ChatterFilter {

    /// The verdict for a single key event.
    enum Decision: Equatable {
        /// Deliver the event to the system normally.
        case pass
        /// Deliver this keyDown normally, but note that it repeats a key pressed
        /// `intervalNs` ago — just over the threshold. Logged as tuning data: a
        /// cluster of these is chatter slipping through.
        case passNearMiss(intervalNs: UInt64)
        /// Drop this keyDown: it repeats a key pressed `intervalNs` ago, faster
        /// than any human can — i.e. hardware chatter. `count` is the running
        /// suppression tally for this keycode.
        case suppressChatter(intervalNs: UInt64, count: Int)
        /// Drop this keyUp: it pairs with an already-suppressed keyDown.
        case suppressPairedKeyUp
    }

    // MARK: Settings (mutable so `apply(config:)` can update them live)

    private var thresholdNs: UInt64
    private var suppressPairedKeyUp: Bool
    private var excluded: Set<Int64>

    /// A paired keyUp is dropped only within this window of its suppressed
    /// keyDown — a guard so a key is never stranded in the down state if the
    /// expected keyUp never arrives.
    private let pairWindowNs: UInt64

    /// A passing repeat this close above the threshold is reported as a near miss.
    private let nearMissWindowNs: UInt64

    // MARK: Timing state

    /// Time of the last accepted (non-autorepeat) keyDown, per keycode.
    private var lastDownNs: [Int64: UInt64] = [:]
    /// Keycodes whose next keyUp should be dropped, stamped when suppressed.
    private var pendingKeyUp: [Int64: UInt64] = [:]
    /// Running suppression tally per keycode.
    private var suppressionCounts: [Int64: Int] = [:]

    init(config: Config, pairWindowNs: UInt64 = 200_000_000, nearMissWindowNs: UInt64 = 40_000_000) {
        self.thresholdNs = Self.thresholdNs(from: config)
        self.suppressPairedKeyUp = config.suppressPairedKeyUp
        self.excluded = Set(config.excludeKeycodes.map(Int64.init))
        self.pairWindowNs = pairWindowNs
        self.nearMissWindowNs = nearMissWindowNs
    }

    /// Adopt a new config live, keeping accumulated timing state intact.
    mutating func apply(config: Config) {
        thresholdNs = Self.thresholdNs(from: config)
        suppressPairedKeyUp = config.suppressPairedKeyUp
        excluded = Set(config.excludeKeycodes.map(Int64.init))
    }

    private static func thresholdNs(from config: Config) -> UInt64 {
        UInt64(max(0, config.thresholdMs) * 1_000_000)
    }

    /// Decide a keyDown. OS autorepeat (a held key) is never chatter and always
    /// passes; an excluded keycode always passes. A repeat just over the
    /// threshold passes too, flagged as a near miss.
    mutating func keyDown(keycode: Int64, isAutorepeat: Bool, nowNs: UInt64) -> Decision {
        guard !isAutorepeat, !excluded.contains(keycode) else { return .pass }

        var decision = Decision.pass
        if let last = lastDownNs[keycode] {
            let interval = nowNs &- last
            if interval < thresholdNs {
                let count = (suppressionCounts[keycode] ?? 0) + 1
                suppressionCounts[keycode] = count
                if suppressPairedKeyUp { pendingKeyUp[keycode] = nowNs }
                return .suppressChatter(intervalNs: interval, count: count)
            }
            if interval - thresholdNs < nearMissWindowNs {
                decision = .passNearMiss(intervalNs: interval)
            }
        }
        lastDownNs[keycode] = nowNs
        pendingKeyUp[keycode] = nil   // a genuine press supersedes stale pending state
        return decision
    }

    /// Decide a keyUp. Suppressed only when it pairs with a recently suppressed
    /// keyDown; a stale pairing is cleared and passed so a key is never stranded.
    mutating func keyUp(keycode: Int64, nowNs: UInt64) -> Decision {
        guard suppressPairedKeyUp,
              let stamped = pendingKeyUp.removeValue(forKey: keycode),
              nowNs &- stamped < pairWindowNs
        else { return .pass }
        return .suppressPairedKeyUp
    }
}
