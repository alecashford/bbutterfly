#!/usr/bin/env bash
# Remove the bbutterfly daemon and binary. Keeps config and logs.
set -euo pipefail

BINARY_PATH="/usr/local/bin/bbutterfly"
LABEL="com.bbutterfly"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"
UID_NUM="$(id -u)"

launchctl bootout "gui/$UID_NUM/$LABEL" 2>/dev/null || true
rm -f "$PLIST_PATH"
sudo rm -f "$BINARY_PATH"

cat <<EOF
==> Removed the LaunchAgent and binary.

Kept (delete by hand if you want them gone):
  ~/.config/bbutterfly/         config
  ~/Library/Logs/bbutterfly.log log

Also remove "bbutterfly" from:
  System Settings -> Privacy & Security -> Accessibility
  System Settings -> Privacy & Security -> Input Monitoring
EOF
