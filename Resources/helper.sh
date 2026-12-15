#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# helper.sh - run as root by MicroslopSweeper, through the macOS administrator
# password prompt.
#
#   helper.sh apply <staging-dir> <protect: 1|0>
#       Installs the removal script and the settings from <staging-dir>,
#       runs a removal now, then turns background protection on or off.
#   helper.sh turn-off
#       Turns background protection off and Microsoft AutoUpdate back on.
#   helper.sh uninstall <app-path>
#       Removes MicroslopSweeper completely (runs uninstall.sh).
#
# Everything the background job runs as root lives in CONF_DIR, a folder
# owned by root that no other user or program can write to.

set -u
umask 022
RES="$(cd "$(dirname "$0")" && pwd -P)"
LABEL="com.local.remove-ms-apps"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
CONF_DIR="/Library/Application Support/MicroslopSweeper"
SCRIPT="$CONF_DIR/remove-ms-apps.sh"
LOG="/var/log/remove-ms-apps.log"

# Older versions kept the script here, where Homebrew and other tools can make
# the folder writable without a password.
LEGACY_SCRIPT="/usr/local/sbin/remove-ms-apps.sh"
LEGACY_CONF="/Library/Application Support/AppSweeper"

if [ "$(id -u)" -ne 0 ]; then
  echo "helper.sh must run as root" >&2
  exit 1
fi

# Make CONF_DIR a real folder, owned by root, that only root can write to.
secure_conf_dir() {
  if [ -L "$CONF_DIR" ] || { [ -e "$CONF_DIR" ] && [ ! -d "$CONF_DIR" ]; }; then
    rm -f "$CONF_DIR"
  fi
  mkdir -p "$CONF_DIR"
  chown root:wheel "$CONF_DIR"
  chmod 755 "$CONF_DIR"
}

# install_file <source> <destination> <mode>: replaces any existing file or
# link at the destination with a root-owned copy.
install_file() {
  rm -f "$2"
  install -m "$3" -o root -g wheel "$1" "$2"
  xattr -c "$2" 2>/dev/null
}

unload_daemon() {
  if launchctl print "system/$LABEL" >/dev/null 2>&1; then
    launchctl bootout "system/$LABEL" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      launchctl print "system/$LABEL" >/dev/null 2>&1 || break
      sleep 1
    done
  fi
}

load_daemon() {
  install_file "$RES/$LABEL.plist" "$PLIST" 644
  unload_daemon
  launchctl enable "system/$LABEL"
  launchctl bootstrap system "$PLIST" 2>/dev/null
  if launchctl print "system/$LABEL" >/dev/null 2>&1; then
    echo "STATUS: protection-on"
  else
    echo "STATUS: protection-failed"
  fi
}

remove_legacy() {
  rm -f "$LEGACY_SCRIPT"
  [ -d "$LEGACY_CONF" ] && [ ! -L "$LEGACY_CONF" ] && rm -rf "$LEGACY_CONF"
}

case "${1:-}" in
  apply)
    STAGE="${2:?staging dir missing}"
    PROTECT="${3:-1}"
    unload_daemon          # so the old job can't run mid-update
    secure_conf_dir
    install_file "$RES/remove-ms-apps.sh" "$SCRIPT" 755
    install_file "$STAGE/targets.txt" "$CONF_DIR/targets.txt" 644
    install_file "$STAGE/settings.conf" "$CONF_DIR/settings.conf" 644
    remove_legacy
    touch "$LOG"; chmod 644 "$LOG"

    # Run now and print what this run logged
    before="$(wc -l < "$LOG" | tr -d ' ')"
    /bin/bash "$SCRIPT"
    tail -n +"$((before + 1))" "$LOG"

    if [ "$PROTECT" = "1" ]; then
      load_daemon
    else
      rm -f "$PLIST"
      echo "STATUS: protection-off"
    fi
    ;;

  turn-off)
    unload_daemon
    rm -f "$PLIST"
    if [ -f "$SCRIPT" ] && [ ! -L "$SCRIPT" ]; then
      /bin/bash "$SCRIPT" --restore-mau
    fi
    rm -f "$SCRIPT"
    remove_legacy
    echo "STATUS: protection-off"
    ;;

  uninstall)
    # uninstall.sh checks the app path is really MicroslopSweeper before deleting it
    exec /bin/bash "$RES/uninstall.sh" --yes --from-app --app "${2:-}"
    ;;

  *)
    echo "usage: helper.sh apply <staging-dir> <1|0> | turn-off | uninstall <app-path>" >&2
    exit 2
    ;;
esac
exit 0
