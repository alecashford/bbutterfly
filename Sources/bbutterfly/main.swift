import CoreFoundation
import Foundation

// bbutterfly — debounce butterfly-keyboard chatter (double keypresses).
//
//   bbutterfly            run the debouncer
//   bbutterfly --watch    print keycodes as you type; suppress nothing
//   bbutterfly --help     show usage

let arguments = CommandLine.arguments

if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    bbutterfly — debounce butterfly-keyboard chatter (double keypresses).

    Usage:
      bbutterfly            Run the debouncer.
      bbutterfly --watch    Print each key's keycode as you type (no suppression).
      bbutterfly --help     Show this message.

    Config: \(Config.configURL.path)
            (watched live — edits apply the moment you save the file)
    """)
    exit(0)
}

let watchMode = arguments.contains("--watch")
let config = Config.load()
let debouncer = Debouncer(config: config, watchOnly: watchMode)

guard debouncer.start() else {
    eprint("""
    failed to create the keyboard event tap — this is a permissions problem.

    Grant BOTH of these to the bbutterfly binary, then run it again:
      System Settings → Privacy & Security → Accessibility
      System Settings → Privacy & Security → Input Monitoring
    """)
    exit(1)
}

/// Re-read the config and hand it to the running debouncer. A malformed file is
/// ignored (logged) so a half-saved edit can never take the daemon down.
func reloadConfig() {
    do {
        debouncer.reload(config: try Config.loadStrict())
    } catch {
        eprint("config change ignored — \(Config.configURL.lastPathComponent) is invalid (\(error))")
    }
}

// Live-reload config edits (skipped in --watch mode, which has no config).
let configWatcher = watchMode ? nil : ConfigWatcher(url: Config.configURL, onChange: reloadConfig)
configWatcher?.start()

if watchMode {
    eprint("--watch mode: press keys to see their keycodes. Ctrl-C to quit.")
} else {
    eprint("running — threshold \(config.thresholdMs) ms, "
         + "\(config.excludeKeycodes.count) key(s) excluded, watching config for live edits")
}

CFRunLoopRun()
