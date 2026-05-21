#!/usr/bin/env bash
# Build bbutterfly, install it as a per-login LaunchAgent, and load it.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BINARY_PATH="/usr/local/bin/bbutterfly"
CONFIG_DIR="$HOME/.config/bbutterfly"
CONFIG_PATH="$CONFIG_DIR/config.json"
LOG_PATH="$HOME/Library/Logs/bbutterfly.log"
LABEL="com.bbutterfly"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"
UID_NUM="$(id -u)"

echo "==> Building release binary"
cd "$REPO_DIR"
swift build -c release
BUILT="$REPO_DIR/.build/release/bbutterfly"
[ -f "$BUILT" ] || { echo "build artifact missing: $BUILT" >&2; exit 1; }

echo "==> Installing binary to $BINARY_PATH (needs sudo)"
sudo mkdir -p "$(dirname "$BINARY_PATH")"
sudo cp "$BUILT" "$BINARY_PATH"
# Ad-hoc signature so the binary has a stable identity for the OS.
sudo codesign --force --sign - "$BINARY_PATH"

echo "==> Installing config"
mkdir -p "$CONFIG_DIR"
if [ -f "$CONFIG_PATH" ]; then
    echo "    keeping existing $CONFIG_PATH"
else
    cp "$REPO_DIR/config.example.json" "$CONFIG_PATH"
    echo "    wrote $CONFIG_PATH"
fi
mkdir -p "$(dirname "$LOG_PATH")"

echo "==> Installing LaunchAgent"
mkdir -p "$(dirname "$PLIST_PATH")"
sed -e "s|{{BINARY_PATH}}|$BINARY_PATH|g" \
    -e "s|{{LOG_PATH}}|$LOG_PATH|g" \
    "$REPO_DIR/com.bbutterfly.plist" > "$PLIST_PATH"

# Reload if already present.
launchctl bootout "gui/$UID_NUM/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$PLIST_PATH"

echo "==> Triggering the permission prompt (running the binary for 3s)"
# Running it once from this Terminal session provokes the macOS TCC dialog.
"$BINARY_PATH" >/dev/null 2>&1 &
PROBE=$!
sleep 3
kill "$PROBE" 2>/dev/null || true
wait "$PROBE" 2>/dev/null || true

cat <<EOF

==> Installed.

ONE-TIME PERMISSION STEP — the daemon cannot suppress keystrokes until both
of these list "bbutterfly" and have it ENABLED:

  System Settings -> Privacy & Security -> Accessibility
  System Settings -> Privacy & Security -> Input Monitoring

If bbutterfly is not listed, click "+" and choose:
  $BINARY_PATH
(In Finder's chooser press Cmd-Shift-G and paste that path.)

After enabling both, restart the daemon:
  launchctl kickstart -k gui/$UID_NUM/$LABEL

Status:  launchctl print gui/$UID_NUM/$LABEL
Logs:    $LOG_PATH
Config:  $CONFIG_PATH   (edit and save — changes apply instantly, no restart)
EOF
