# bbutterfly

![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![License](https://img.shields.io/badge/license-MIT-blue)

<!-- After pushing to GitHub, add a live CI badge by replacing OWNER:
![CI](https://github.com/OWNER/bbutterfly/actions/workflows/ci.yml/badge.svg) -->

A tiny, dependency-free **keyboard-chatter debouncer** for butterfly-keyboard MacBooks (2015–2019). It silently drops the spurious second keystroke that turns one press of a worn key into `bb`.

Built and tested on a **MacBook Pro 13" 2018** running macOS 15, on any Intel butterfly-keyboard Mac (macOS 13+). Install it once and forget it exists.

---

## The problem

The butterfly mechanism is an extremely shallow, wide hinge with a thin silicone dome under each keycap. A speck of dust on the dome contact, or plain wear of the dome, makes the contact **bounce**: one physical press closes the circuit several times within a few milliseconds, so the OS sees two (or more) `keyDown` events. The result is `bb` from a single press of `b`. (The same fault the other way around produces *dropped* keys.)

It is a recognized defect; Apple ran a Keyboard Service Program for these boards. That coverage runs four years from first retail sale, so for a 2018 machine it has expired; the only Apple fix left is a paid top-case replacement. Hence: debounce it in software.

> **Physical cleaning first.** Compressed air at ~75° often clears the debris. Removing the keycap to clean the dome works too, but butterfly caps and hinges snap easily. Either way the chatter tends to come back, which is why this tool exists.

## How it works

`bbutterfly` installs a session-level **`CGEventTap`** and suppresses a same-key `keyDown` that arrives sooner than a configurable threshold (default **45 ms**) after the previous one. No human re-presses a single key that fast, so genuine typing is untouched.

- Intervals are measured with each event's **hardware timestamp**, not the time the daemon happens to see it, so a system stall that delivers a backlog of keystrokes in one burst neither eats genuine presses nor lets chatter through.
- **Autorepeat is never suppressed**; a held key's OS-generated repeat is flagged and always passes through.
- When a chattered `keyDown` is dropped, its paired `keyUp` is dropped too (within a 200 ms window), so nothing is left half-pressed.
- If macOS ever disables the tap, the daemon **re-enables it immediately**.
- It runs as a **LaunchAgent** (`RunAtLoad` + `KeepAlive`): it starts at every login and is relaunched within seconds if it ever crashes.
- **Config edits apply live**; the daemon watches `config.json` and reloads it the instant you save. No restart, no command to remember.

### It fixes Moonlight too

This machine streams a headless Ubuntu desktop with **Moonlight**. Moonlight captures the keyboard through SDL → NSEvent, the *normal macOS event stream*, not raw USB HID. The `CGEventTap` sits **upstream** of that stream, so a chattered event is deleted before Moonlight ever sees it, and therefore before it is forwarded to Ubuntu's Sunshine `uinput` device.

**One fix on the Mac covers both native use and Moonlight. Nothing is needed on the Ubuntu side.**

## Safety: a misconfiguration cannot break your keyboard

This was a hard design goal. Every realistic failure mode is bounded:

| Concern | Why it can't lock you out |
|---|---|
| `thresholdMs` set absurdly high | Clamped to **0…150 ms** (`Config.maxThresholdMs`). Even at the cap the keyboard is fully usable. |
| A key gets "stuck on" | Modifier keys (⌘⇧⌃⌥) are **never** touched. A dropped `keyUp` is only ever dropped within 200 ms of its `keyDown`. |
| The first press of a key suppressed | Impossible by construction; suppression needs a *prior accepted* press of the same key. |
| Held key stops repeating | Autorepeat events are explicitly exempt. |
| Malformed `config.json` | Rejected and ignored; the daemon keeps running the last-good config. It never crashes on bad input. |
| The daemon crashes or hangs | macOS removes the tap automatically → the keyboard instantly returns to normal → `KeepAlive` relaunches it. A bug cannot leave the keyboard dead. |

**Panic button (no typing required):** System Settings → Privacy & Security → **Input Monitoring** → toggle `bbutterfly` off. The daemon is neutered instantly, mouse-only.

## Install

```sh
./install.sh
```

This builds a release binary, installs it to `/usr/local/bin/bbutterfly`, writes and loads the LaunchAgent, and triggers the macOS permission prompt.

**One-time permission step.** The daemon cannot suppress keystrokes until the binary is listed *and enabled* in **both**:

- System Settings → Privacy & Security → **Accessibility**
- System Settings → Privacy & Security → **Input Monitoring**

Then restart it:

```sh
launchctl kickstart -k gui/$(id -u)/com.bbutterfly
```

## Configuration

Edit `~/.config/bbutterfly/config.json` and save; changes apply **instantly**.

| Key                   | Default | Meaning |
|-----------------------|---------|---------|
| `thresholdMs`         | `45`    | Same-key `keyDown` sooner than this = chatter. Clamped to 0…150. |
| `suppressPairedKeyUp` | `true`  | Also drop the matching `keyUp` of a suppressed press. |
| `logSuppressions`     | `true`  | Log each suppression to the log file. |
| `logNearMisses`       | `true`  | Log each same-key press that passes within 40 ms *above* the threshold: the data for tuning it. |
| `excludeKeycodes`     | `[]`    | Keycodes to never touch (empty = all keys). |

Keep `thresholdMs` ≤ ~60 ms in practice; higher values risk eating genuine fast double-letters (`ll`, `ss`). Find a key's code with `bbutterfly --watch`.

### Tuning the threshold

Every caught chatter and every near miss is logged with its interval, so the log shows which side of the threshold your chatter actually lands on. After a few days of typing, bucket it:

```sh
awk '/suppressed chatter|near miss/ && match($0, /[0-9.]+ ms/) { b = int(substr($0, RSTART, RLENGTH - 3) / 5) * 5; if (/near miss/) p[b]++; else s[b]++; seen[b] = 1 } END { for (b in seen) printf "%3d-%3d ms  suppressed %4d  passed %4d\n", b, b + 5, s[b], p[b] }' ~/Library/Logs/bbutterfly.log | sort -n
```

Chatter forms a cluster; genuine fast double-letters sit well above it (typically 100 ms+). If the cluster runs past the threshold into the `passed` column, which shows up as a steady count just above the threshold that tails off, raise `thresholdMs` to cover it. If the `passed` buckets right above the threshold are empty, the threshold already clears your chatter.

## Usage

```sh
bbutterfly            # run the debouncer (what the LaunchAgent does)
bbutterfly --watch    # print each key's keycode as you type; suppress nothing
bbutterfly --help     # usage
```

## Build & test

```sh
swift build -c release   # build
swift test               # run the unit suite
```

The debounce logic lives in `ChatterFilter`, a pure value type with no CoreGraphics or clock dependency; every decision is a function of the timestamps it is handed. That makes it fully unit-testable (and CI-testable) without any keyboard, permissions, or real time. `Debouncer` is the thin adapter that wires the OS event tap to `ChatterFilter`.

## Project layout

```
Sources/bbutterfly/
  main.swift          entry point, arg parsing, run loop, wiring
  ChatterFilter.swift  pure debounce logic, unit-tested, no OS dependency
  Debouncer.swift      CGEventTap setup + event plumbing + logging
  ConfigWatcher.swift  live-reload file watcher (DispatchSource)
  Config.swift         config model, tolerant decoding, threshold clamp
Tests/bbutterflyTests/
  ChatterFilterTests.swift  debounce-behavior tests
  ConfigTests.swift         decoding + safety-clamp tests
  KeystrokeTimeTests.swift  hardware-timestamp dating of key events
com.bbutterfly.plist        LaunchAgent template
install.sh / uninstall.sh   lifecycle scripts
.github/workflows/ci.yml    build + test on every push
```

## Uninstall

```sh
./uninstall.sh
```

Removes the LaunchAgent and binary. Config and logs are kept; remove `bbutterfly` from the two Privacy & Security lists by hand.

## License

MIT; see [LICENSE](LICENSE).
