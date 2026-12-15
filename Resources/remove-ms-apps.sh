#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# remove-ms-apps.sh - part of MicroslopSweeper
# Removes the Microsoft apps listed in targets.txt (or a default list if that
# file doesn't exist) and manages Microsoft AutoUpdate. Runs as root, either
# from the LaunchDaemon com.local.remove-ms-apps or from the MicroslopSweeper app.
#
#   remove-ms-apps.sh                 remove targeted apps
#   remove-ms-apps.sh --check         report status, change nothing
#   remove-ms-apps.sh --restore-mau   turn Microsoft AutoUpdate back on
#
# Written for the bash 3.2 that ships with macOS.

LOG="/var/log/remove-ms-apps.log"
LASTRUN="/var/log/remove-ms-apps.lastrun"
LABEL="com.local.remove-ms-apps"
CONF_DIR="/Library/Application Support/MicroslopSweeper"
TARGETS_FILE="$CONF_DIR/targets.txt"
SETTINGS_FILE="$CONF_DIR/settings.conf"
MAU_MARKER="$CONF_DIR/.mau-silenced"
MAU_DIR="/Library/Application Support/Microsoft/MAU2.0"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
LOCK="/var/run/remove-ms-apps.lock"

MODE="run"
case "$1" in
  --check) MODE="check" ;;
  --restore-mau) MODE="restore" ;;
esac

[ "$MODE" != "check" ] && exec >>"$LOG" 2>&1
log() { echo "$(date '+%F %T') $*"; }
lc() { echo "$1" | tr '[:upper:]' '[:lower:]'; }

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

setting() {  # $1 = key, $2 = default
  local v
  v="$(grep -E "^$1=" "$SETTINGS_FILE" 2>/dev/null | tail -n 1 | cut -d= -f2 | tr -cd '0-9')"
  echo "${v:-$2}"
}
NOTIFY="$(setting NOTIFY 1)"
SILENCE_MAU="$(setting SILENCE_MAU 1)"
REMOVE_MAU="$(setting REMOVE_MAU 0)"

DEFAULT_TARGETS='com.microsoft.edgemac|Microsoft Edge
com.microsoft.Word|Microsoft Word
com.microsoft.Excel|Microsoft Excel
com.microsoft.Powerpoint|Microsoft PowerPoint
com.microsoft.Outlook|Microsoft Outlook
com.microsoft.onenote.mac|Microsoft OneNote
com.microsoft.m365copilot*|Microsoft 365 Copilot'

# One bundle ID per line; a trailing * matches any bundle ID with that prefix.
if [ -f "$TARGETS_FILE" ]; then
  TARGETS="$(grep -vE '^[[:space:]]*(#|$)' "$TARGETS_FILE" | cut -d'|' -f1 | sed 's/[[:space:]]//g')"
  USE_NAMES=0
else
  TARGETS="$(echo "$DEFAULT_TARGETS" | cut -d'|' -f1)"
  USE_NAMES=1
fi
TARGETS="$(lc "$TARGETS")"

# Only accept entries that are plainly Microsoft bundle IDs: letters, digits,
# dots and dashes, starting with com.microsoft., with at most one * at the
# end. Anything else (a lone *, wildcards in the middle, other vendors) is
# ignored, so a bad line can never match every app on the Mac.
valid_target() {
  local t="$1" base
  base="${t%\*}"
  case "$t" in com.microsoft.*) ;; *) return 1 ;; esac
  case "$base" in *[!a-z0-9.-]*) return 1 ;; esac
  case "$base" in *..*|*.) return 1 ;; esac
  [ "${#base}" -ge 17 ] || return 1    # com.microsoft. plus at least 3 characters
  return 0
}
checked=""
while IFS= read -r t; do
  [ -z "$t" ] && continue
  if valid_target "$t"; then
    checked="$checked$t
"
  else
    log "ignored invalid block-list entry: $t"
  fi
done <<EOF
$TARGETS
EOF
TARGETS="$checked"
echo "$TARGETS" | grep -q copilot && COPILOT_TARGETED=1 || COPILOT_TARGETED=0
echo "$TARGETS" | grep -qE 'word|excel|powerpoint|outlook|onenote' && OFFICE_TARGETED=1 || OFFICE_TARGETED=0

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

SEARCH_DIRS=("/Applications")
for home in /Users/*; do
  [ -d "$home/Applications" ] && SEARCH_DIRS+=("$home/Applications")
done

USER_IDS="$(dscl . list /Users UniqueID 2>/dev/null | awk '$2 >= 501 {print $2}')"

# Whoever is logged in at the screen (empty at the login window)
CU="$(stat -f %Su /dev/console 2>/dev/null)"
[ "$CU" = "root" ] && CU=""
CU_UID=""; [ -n "$CU" ] && CU_UID="$(id -u "$CU" 2>/dev/null)"
as_user() { [ -n "$CU_UID" ] && launchctl asuser "$CU_UID" sudo -u "$CU" "$@"; }

bundle_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null; }

# safe_rm <path>
# Deletes an app or Spotlight importer without ever following a link. It moves
# into the item's folder, checks that folder is the real one (not a link to
# somewhere else), then deletes the item by name relative to that folder. If
# the folder is swapped for a link afterwards, the deletion still happens in
# the folder that was checked. Prints a reason and returns non-zero if it
# skips or fails.
safe_rm() {
  local target="$1" parent name
  parent="$(dirname "$target")"
  name="$(basename "$target")"
  case "$name" in ""|.|..|*/*) echo "unexpected name"; return 1 ;; esac
  [ -L "$target" ] && { echo "skipped, it is a link"; return 1; }
  (
    cd -P -- "$parent" 2>/dev/null || { echo "folder not found"; exit 1; }
    [ "$(pwd -P)" = "$parent" ] || { echo "skipped, folder is a link to $(pwd -P)"; exit 1; }
    [ -L "./$name" ] && { echo "skipped, it is a link"; exit 1; }
    [ -d "./$name" ] || { echo "not a folder"; exit 1; }
    rm -rf -- "./$name" 2>&1
    [ ! -e "./$name" ] && [ ! -L "./$name" ]
  )
}

# Installer receipts that own files inside an app, as reported by macOS.
# Only Microsoft receipts are returned.
receipts_for() {
  pkgutil --file-info "$1" 2>/dev/null | awk -F': ' '/^pkgid: /{print $2}' | grep '^com\.microsoft\.' | sort -u
}

# Returns 0 if the app at $1 should be removed.
should_remove() {
  local app="$1" name bid pat
  name="$(basename "$app" .app)"
  bid="$(lc "$(bundle_id "$app")")"

  if [ -n "$bid" ]; then
    while IFS= read -r pat; do
      [ -z "$pat" ] && continue
      # Unquoted $pat so a trailing * works as a wildcard
      case "$bid" in $pat) return 0 ;; esac
    done <<EOF
$TARGETS
EOF
  fi

  # Default list only: also match by name
  if [ "$USE_NAMES" -eq 1 ]; then
    case "$name" in
      "Microsoft Edge"|"Microsoft Word"|"Microsoft Excel"|"Microsoft OneNote"|\
      "Microsoft Outlook"|"Microsoft PowerPoint"|"Microsoft 365 Copilot"*) return 0 ;;
    esac
  fi

  # If Copilot is targeted, also catch any Microsoft app with Copilot in its
  # name (e.g. the Copilot downloader the Office installer adds)
  if [ "$COPILOT_TARGETED" -eq 1 ]; then
    case "$bid" in
      com.microsoft.*) case "$name" in *Copilot*|*copilot*) return 0 ;; esac ;;
    esac
  fi
  return 1
}

# Unregister an app's extensions (Spotlight importers etc.) so they disappear
# from System Settings > General > Login Items & Extensions
unregister_extensions() {
  local app="$1" ext
  while IFS= read -r -d '' ext; do
    pluginkit -r "$ext" 2>/dev/null
    as_user pluginkit -r "$ext" 2>/dev/null
    log "unregistered extension: $(basename "$ext")"
  done < <(find "$app" \( -name '*.appex' -o -name '*.mdimporter' \) -prune -print0 2>/dev/null)
  [ -x "$LSREGISTER" ] && "$LSREGISTER" -u "$app" 2>/dev/null
}

# Standalone Microsoft Office Spotlight importers (older Office installs)
find_ms_importers() {
  [ "$OFFICE_TARGETED" -eq 1 ] || return 0
  local d imp bid name
  for d in /Library/Spotlight /Users/*/Library/Spotlight; do
    [ -d "$d" ] || continue
    while IFS= read -r -d '' imp; do
      bid="$(bundle_id "$imp")"
      name="$(basename "$imp")"
      case "$bid" in com.microsoft.*) ;; *) continue ;; esac
      case "$name" in *Outlook*|*Office*|*Word*|*Excel*|*PowerPoint*|*OneNote*) printf '%s\0' "$imp" ;; esac
    done < <(find "$d" -maxdepth 1 -name '*.mdimporter' -print0 2>/dev/null)
  done
}

list_apps() {  # prints every .app (NUL-separated) one level deep in the search folders
  local dir
  for dir in "${SEARCH_DIRS[@]}"; do
    find "$dir" -maxdepth 2 -name '*.app' -type d -prune -print0 2>/dev/null
  done
}

# --- Microsoft AutoUpdate ---------------------------------------------------

stop_mau() {
  local proc
  for proc in "Microsoft AutoUpdate.app/Contents/MacOS" "Microsoft Update Assistant.app/Contents/MacOS"; do
    pkill -f "$proc" 2>/dev/null && log "stopped: ${proc%%.app*}"
  done
}

disable_mau_services() {
  local uid
  launchctl disable system/com.microsoft.autoupdate.helper 2>/dev/null
  launchctl bootout system/com.microsoft.autoupdate.helper 2>/dev/null
  for uid in $USER_IDS; do
    launchctl disable "gui/$uid/com.microsoft.update.agent" 2>/dev/null
    launchctl bootout "gui/$uid/com.microsoft.update.agent" 2>/dev/null
  done
}

set_mau_prefs() {  # $1 = defaults domain or plist path
  defaults write "$1" HowToCheck -string Manual
  defaults write "$1" StartDaemonOnAppLaunch -bool false
  defaults write "$1" AcknowledgedDataCollectionPolicy -string RequiredDataOnly
  defaults write "$1" MAUFeedbackEnabled -bool false
  defaults write "$1" DisableInsiderCheckbox -bool true
}

restore_mau() {
  local uid user
  launchctl enable system/com.microsoft.autoupdate.helper 2>/dev/null
  for uid in $USER_IDS; do
    launchctl enable "gui/$uid/com.microsoft.update.agent" 2>/dev/null
    user="$(id -un "$uid" 2>/dev/null)" || continue
    sudo -u "$user" defaults delete com.microsoft.autoupdate2 HowToCheck 2>/dev/null
    sudo -u "$user" defaults delete com.microsoft.autoupdate2 StartDaemonOnAppLaunch 2>/dev/null
  done
  defaults delete /Library/Preferences/com.microsoft.autoupdate2 HowToCheck 2>/dev/null
  defaults delete /Library/Preferences/com.microsoft.autoupdate2 StartDaemonOnAppLaunch 2>/dev/null
  rm -f "$MAU_MARKER"
  log "Microsoft AutoUpdate turned back on"
}

# ---------------------------------------------------------------------------
# --check
# ---------------------------------------------------------------------------

if [ "$MODE" = "check" ]; then
  echo "== Background job =="
  if launchctl print "system/$LABEL" >/dev/null 2>&1; then echo "Running: yes"
  else echo "Running: NO"; fi
  echo "Last check: $(cat "$LASTRUN" 2>/dev/null || echo never)"
  echo
  echo "== Targeted apps currently installed =="
  found=0
  while IFS= read -r -d '' app; do
    should_remove "$app" && { echo "  $app"; found=1; }
  done < <(list_apps)
  [ "$found" -eq 0 ] && echo "  none"
  echo
  echo "== Microsoft Spotlight importers =="
  found=0
  while IFS= read -r -d '' imp; do echo "  $imp"; found=1; done < <(find_ms_importers)
  regs="$(as_user pluginkit -m -A -v -p com.apple.spotlight.import 2>/dev/null | grep -i microsoft)"
  [ -n "$regs" ] && { echo "$regs" | sed 's/^/  registered: /'; found=1; }
  [ "$found" -eq 0 ] && echo "  none"
  echo
  echo "== Microsoft AutoUpdate =="
  pgrep -f "Microsoft AutoUpdate.app/Contents/MacOS" >/dev/null && echo "  running" || echo "  not running"
  echo
  echo "== Last 10 removals =="
  grep -E "removed|FAILED" "$LOG" 2>/dev/null | tail -n 10
  exit 0
fi

# ---------------------------------------------------------------------------
# Lock, so the background job and the app never run this at the same time
# ---------------------------------------------------------------------------

got_lock=0
for _ in $(seq 1 60); do
  if mkdir "$LOCK" 2>/dev/null; then got_lock=1; break; fi
  # Clear a lock left behind by a run that crashed more than 5 minutes ago
  [ -n "$(find "$LOCK" -maxdepth 0 -mmin +5 2>/dev/null)" ] && rmdir "$LOCK" 2>/dev/null
  sleep 1
done
[ "$got_lock" -eq 1 ] || { log "another run is still going; skipping"; exit 0; }
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

if [ "$MODE" = "restore" ]; then
  restore_mau
  exit 0
fi

date '+%F %T' > "$LASTRUN"
chmod 644 "$LASTRUN" 2>/dev/null

# ---------------------------------------------------------------------------
# 1. Remove apps
# ---------------------------------------------------------------------------

removed=0
removed_names=""
receipts=""
while IFS= read -r -d '' app; do
  should_remove "$app" || continue
  if [ -L "$app" ]; then
    log "skipped: $app is a link"
    continue
  fi
  name="$(basename "$app" .app)"
  app_receipts="$(receipts_for "$app")"
  pkill -f "$app/Contents/MacOS/" 2>/dev/null && sleep 1
  unregister_extensions "$app"
  if err="$(safe_rm "$app")"; then
    log "removed: $app"
    removed=1
    removed_names="${removed_names:+$removed_names, }$name"
    receipts="$receipts
$app_receipts"
  else
    log "FAILED to remove: $app ($err)"
  fi
done < <(list_apps)

while IFS= read -r -d '' imp; do
  if err="$(safe_rm "$imp")"; then
    log "removed Spotlight importer: $imp"
    removed=1
    removed_names="${removed_names:+$removed_names, }$(basename "$imp" .mdimporter) importer"
  else
    log "FAILED to remove Spotlight importer: $imp ($err)"
  fi
done < <(find_ms_importers)

if [ "$removed" -eq 1 ]; then
  # Forget only the exact receipts macOS said owned the removed apps
  echo "$receipts" | sort -u | while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    pkgutil --forget "$pkg" >/dev/null 2>&1 && log "forgot receipt: $pkg"
  done

  # Notify whoever is logged in
  if [ "$NOTIFY" -eq 1 ] && [ -n "$CU_UID" ]; then
    msg="Removed: ${removed_names//\"/}"
    as_user osascript -e "display notification \"$msg\" with title \"MicroslopSweeper\"" 2>/dev/null
  fi
fi

# ---------------------------------------------------------------------------
# 2. Microsoft AutoUpdate
# ---------------------------------------------------------------------------

mkdir -p "$CONF_DIR"
if [ "$REMOVE_MAU" -eq 1 ]; then
  stop_mau
  disable_mau_services
  if [ -e "$MAU_DIR" ]; then
    if err="$(safe_rm "$MAU_DIR")"; then log "removed: $MAU_DIR"; else log "FAILED to remove: $MAU_DIR ($err)"; fi
    rm -f /Library/LaunchAgents/com.microsoft.update.agent.plist \
          /Library/LaunchDaemons/com.microsoft.autoupdate.helper.plist \
          /Library/PrivilegedHelperTools/com.microsoft.autoupdate.helper
  fi
  touch "$MAU_MARKER"
elif [ "$SILENCE_MAU" -eq 1 ]; then
  stop_mau
  disable_mau_services
  set_mau_prefs /Library/Preferences/com.microsoft.autoupdate2
  for uid in $USER_IDS; do
    user="$(id -un "$uid" 2>/dev/null)" || continue
    [ -d "/Users/$user/Library/Preferences" ] || continue
    sudo -u "$user" bash -c "$(declare -f set_mau_prefs); set_mau_prefs com.microsoft.autoupdate2" 2>/dev/null
  done
  touch "$MAU_MARKER"
elif [ -f "$MAU_MARKER" ]; then
  # Was silenced before; user now wants it left alone
  restore_mau
fi

exit 0
