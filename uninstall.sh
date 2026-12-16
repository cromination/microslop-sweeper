#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# uninstall.sh - removes MicroslopSweeper from this Mac.
#
#   sudo ./uninstall.sh              lists what will be removed, then asks
#   sudo ./uninstall.sh --yes        removes without asking
#   sudo ./uninstall.sh --keep-log   keeps /var/log/remove-ms-apps.log
#
# Removes the background job, the scripts and your settings, the log and the
# app itself, and turns Microsoft AutoUpdate back on. Also cleans up the older
# "App Sweeper" version and the original install.sh scripts.
#
# It does NOT reinstall Microsoft apps that were removed. Reinstall those from
# Microsoft if you want them back.
#
# The app runs this itself (with --yes --from-app --app <path>) when you choose
# MicroslopSweeper > Uninstall MicroslopSweeper, and so does the "Uninstall
# MicroslopSweeper" app on the disk image (with --yes).

set -u
umask 022

LABEL="com.local.remove-ms-apps"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
CONF_DIR="/Library/Application Support/MicroslopSweeper"
LOG="/var/log/remove-ms-apps.log"
LASTRUN="/var/log/remove-ms-apps.lastrun"
LOCK="/var/run/remove-ms-apps.lock"
BUNDLE_ID="com.local.microslopsweeper"

# Older versions
LEGACY_SCRIPT="/usr/local/sbin/remove-ms-apps.sh"
LEGACY_CONF="/Library/Application Support/AppSweeper"
LEGACY_BUNDLE_ID="com.local.appsweeper"

# Re-run with sudo (keeping the options) if not already root
if [ "$(id -u)" -ne 0 ]; then
  exec sudo /bin/bash "$0" "$@"
fi

ASSUME_YES=0
KEEP_LOG=0
FROM_APP=0
EXTRA_APP=""
while [ $# -gt 0 ]; do
  case "$1" in
    --yes|-y) ASSUME_YES=1 ;;
    --keep-log) KEEP_LOG=1 ;;
    --from-app) FROM_APP=1 ;;
    --app) EXTRA_APP="${2:-}"; shift ;;
    -h|--help) sed -n '3,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

say() { echo "$*"; }

# rm_tree <path>: deletes a folder without following links. A link at <path>
# is removed as a link; its target is left alone.
rm_tree() {
  local target="$1" parent name
  [ -e "$target" ] || [ -L "$target" ] || return 0
  if [ -L "$target" ]; then rm -f "$target"; return; fi
  parent="$(dirname "$target")"; name="$(basename "$target")"
  (
    cd -P -- "$parent" 2>/dev/null || exit 1
    [ "$(pwd -P)" = "$parent" ] || { echo "  skipped $target: its folder is a link" >&2; exit 1; }
    rm -rf -- "./$name"
  )
}

# app_bundle_id <path>: bundle ID of an app, if it's a real (not linked) app
app_bundle_id() {
  [ -d "$1" ] && [ ! -L "$1" ] || return 1
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null
}

# Apps to remove: only real bundles that are MicroslopSweeper or App Sweeper
APPS=()
add_app() {
  local p="$1" bid a
  [ -n "$p" ] || return
  p="${p%/}"
  bid="$(app_bundle_id "$p")" || return
  case "$bid" in "$BUNDLE_ID"|"$LEGACY_BUNDLE_ID") ;; *) return ;; esac
  for a in "${APPS[@]+"${APPS[@]}"}"; do [ "$a" = "$p" ] && return; done
  APPS+=("$p")
}
add_app "/Applications/MicroslopSweeper.app"
add_app "/Applications/App Sweeper.app"
for home in /Users/*; do
  add_app "$home/Applications/MicroslopSweeper.app"
  add_app "$home/Applications/App Sweeper.app"
done
add_app "$EXTRA_APP"

# ---------------------------------------------------------------------------
# Confirm
# ---------------------------------------------------------------------------

if [ "$ASSUME_YES" -eq 0 ]; then
  say "This will remove MicroslopSweeper from this Mac:"
  say "  - the background job ($PLIST)"
  say "  - scripts and settings ($CONF_DIR)"
  [ "$KEEP_LOG" -eq 1 ] || say "  - the log ($LOG)"
  for a in "${APPS[@]+"${APPS[@]}"}"; do say "  - $a"; done
  [ -e "$LEGACY_SCRIPT" ] || [ -e "$LEGACY_CONF" ] && say "  - files from older versions"
  say "and turn Microsoft AutoUpdate back on."
  say "Microsoft apps it removed will NOT be reinstalled."
  printf "Continue? [y/N] "
  read -r answer
  case "$answer" in [Yy]|[Yy][Ee][Ss]) ;; *) say "Cancelled."; exit 0 ;; esac
fi

# ---------------------------------------------------------------------------
# 1. Stop the background job
# ---------------------------------------------------------------------------

if launchctl print "system/$LABEL" >/dev/null 2>&1; then
  launchctl bootout "system/$LABEL" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    launchctl print "system/$LABEL" >/dev/null 2>&1 || break
    sleep 1
  done
fi
launchctl enable "system/$LABEL" 2>/dev/null   # clear any disabled override
rm -f "$PLIST"
say "Removed background job"

# ---------------------------------------------------------------------------
# 2. Turn Microsoft AutoUpdate back on
# ---------------------------------------------------------------------------

launchctl enable system/com.microsoft.autoupdate.helper 2>/dev/null
for uid in $(dscl . list /Users UniqueID 2>/dev/null | awk '$2 >= 501 {print $2}'); do
  launchctl enable "gui/$uid/com.microsoft.update.agent" 2>/dev/null
  user="$(id -un "$uid" 2>/dev/null)" || continue
  sudo -u "$user" defaults delete com.microsoft.autoupdate2 HowToCheck 2>/dev/null
  sudo -u "$user" defaults delete com.microsoft.autoupdate2 StartDaemonOnAppLaunch 2>/dev/null
done
defaults delete /Library/Preferences/com.microsoft.autoupdate2 HowToCheck 2>/dev/null
defaults delete /Library/Preferences/com.microsoft.autoupdate2 StartDaemonOnAppLaunch 2>/dev/null
say "Turned Microsoft AutoUpdate back on (fully after a restart)"

# ---------------------------------------------------------------------------
# 3. Scripts, settings and logs
# ---------------------------------------------------------------------------

rm_tree "$CONF_DIR"
rm_tree "$LEGACY_CONF"
rm -f "$LEGACY_SCRIPT"
rm -f "$LASTRUN"
[ -d "$LOCK" ] && [ ! -L "$LOCK" ] && rmdir "$LOCK" 2>/dev/null
if [ "$KEEP_LOG" -eq 0 ]; then
  rm -f "$LOG"
  say "Removed scripts, settings and log"
else
  say "Removed scripts and settings (kept $LOG)"
fi

# ---------------------------------------------------------------------------
# 4. Permissions and preferences
# ---------------------------------------------------------------------------

# Accessibility permission (used to dismiss Microsoft notifications)
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
for uid in $(dscl . list /Users UniqueID 2>/dev/null | awk '$2 >= 501 {print $2}'); do
  user="$(id -un "$uid" 2>/dev/null)" || continue
  # Quit a copy running in the menu bar (not when the app is uninstalling
  # itself; it quits on its own), and forget the app's own settings
  if [ "$FROM_APP" -eq 0 ]; then
    pkill -u "$uid" -f "MicroslopSweeper.app/Contents/MacOS/" 2>/dev/null && sleep 1
  fi
  sudo -u "$user" defaults delete "$BUNDLE_ID" 2>/dev/null
  # Alert history kept for "The Worst Offenders"
  home="$(dscl . -read "/Users/$user" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
  [ -n "$home" ] && rm_tree "$home/Library/Application Support/MicroslopSweeper"
done
say "Removed Accessibility permission, app preferences and alert history"

# ---------------------------------------------------------------------------
# 5. The app
# ---------------------------------------------------------------------------

for app in "${APPS[@]+"${APPS[@]}"}"; do
  # When run from Terminal, quit the app first if it's open
  if [ "$FROM_APP" -eq 0 ]; then
    pkill -f "$app/Contents/MacOS/" 2>/dev/null && sleep 1
  fi
  if rm_tree "$app" && [ ! -e "$app" ]; then
    say "Removed $app"
  else
    say "Couldn't remove $app. Delete it from Finder."
  fi
done

say "MicroslopSweeper is uninstalled."
exit 0
