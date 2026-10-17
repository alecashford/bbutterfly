import Foundation

/// Runtime configuration, read from `~/.config/bbutterfly/config.json`.
/// The daemon watches that file and reloads it live — no restart needed.
///
/// A `Config` value is *always* safe to apply: every initialiser runs
/// `thresholdMs` through `clampThreshold(_:)`, so no config — however
/// mistyped — can ever hold a value that makes the keyboard unusable.
struct Config: Codable {

    /// Hard ceiling on `thresholdMs`. Even at this value the keyboard stays
    /// fully usable (every key's first press and all autorepeat always pass);
    /// the cap simply makes a fat-fingered `thresholdMs: 5000` impossible.
    static let maxThresholdMs: Double = 150

    /// A repeat of the same key sooner than this is treated as chatter and
    /// suppressed. No human re-presses one key this fast, so false positives
    /// are not a practical concern around 40–50 ms. Clamped to 0…`maxThresholdMs`.
    var thresholdMs: Double

    /// When a chattered keyDown is dropped, also drop its paired keyUp so no
    /// orphan release or stuck-key state is left behind.
    var suppressPairedKeyUp: Bool

    /// Log every suppression to stderr (→ the LaunchAgent log file).
    var logSuppressions: Bool

    /// Log every press that passes just over the threshold — the data for
    /// tuning `thresholdMs`.
    var logNearMisses: Bool

    /// macOS virtual keycodes to leave completely untouched. Empty = debounce
    /// every key. Discover a keycode with `bbutterfly --watch`.
    var excludeKeycodes: [Int]

    init(
        thresholdMs: Double = 45,
        suppressPairedKeyUp: Bool = true,
        logSuppressions: Bool = true,
        logNearMisses: Bool = true,
        excludeKeycodes: [Int] = []
    ) {
        self.thresholdMs = Config.clampThreshold(thresholdMs)
        self.suppressPairedKeyUp = suppressPairedKeyUp
        self.logSuppressions = logSuppressions
        self.logNearMisses = logNearMisses
        self.excludeKeycodes = excludeKeycodes
    }

    enum CodingKeys: String, CodingKey {
        case thresholdMs, suppressPairedKeyUp, logSuppressions, logNearMisses, excludeKeycodes
    }

    /// Tolerant decoder: any missing field falls back to its default, so a
    /// partial or hand-trimmed `config.json` still loads cleanly. The decoded
    /// `thresholdMs` is clamped to the safe range (and the clamp is logged).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Config()

        let requestedThreshold = try container.decodeIfPresent(Double.self, forKey: .thresholdMs)
            ?? defaults.thresholdMs
        thresholdMs = Config.clampThreshold(requestedThreshold, warnIfChanged: true)

        suppressPairedKeyUp = try container.decodeIfPresent(Bool.self, forKey: .suppressPairedKeyUp)
            ?? defaults.suppressPairedKeyUp
        logSuppressions = try container.decodeIfPresent(Bool.self, forKey: .logSuppressions)
            ?? defaults.logSuppressions
        logNearMisses = try container.decodeIfPresent(Bool.self, forKey: .logNearMisses)
            ?? defaults.logNearMisses
        excludeKeycodes = try container.decodeIfPresent([Int].self, forKey: .excludeKeycodes)
            ?? defaults.excludeKeycodes
    }

    /// Force `thresholdMs` into 0…`maxThresholdMs`. A non-finite value (NaN /
    /// infinity) collapses to the default. This is the single chokepoint that
    /// guarantees no config can disable the keyboard.
    static func clampThreshold(_ value: Double, warnIfChanged: Bool = false) -> Double {
        let safe: Double
        if !value.isFinite {
            safe = 45
        } else {
            safe = min(max(0, value), maxThresholdMs)
        }
        if warnIfChanged, safe != value {
            eprint("thresholdMs \(value) is outside the safe range 0…\(maxThresholdMs) "
                 + "— using \(safe) instead")
        }
        return safe
    }

    /// Location of the config file: `~/.config/bbutterfly/config.json`.
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("bbutterfly", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    /// Load and decode the config, throwing on a missing or malformed file.
    static func loadStrict() throws -> Config {
        let data = try Data(contentsOf: configURL)
        return try JSONDecoder().decode(Config.self, from: data)
    }

    /// Load the config, falling back to defaults (with a logged note) on any
    /// error. Used at startup, where the daemon must always come up.
    static func load() -> Config {
        do {
            return try loadStrict()
        } catch {
            eprint("could not load \(configURL.path) — using defaults (\(error))")
            return Config()
        }
    }
}

/// Write one unbuffered line to stderr. In production stderr is redirected to
/// the LaunchAgent's log file (`~/Library/Logs/bbutterfly.log`).
func eprint(_ message: String) {
    FileHandle.standardError.write(Data("bbutterfly: \(message)\n".utf8))
}
