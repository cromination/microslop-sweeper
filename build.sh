#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds MicroslopSweeper.
#
#   ./build.sh             build build/MicroslopSweeper.app
#   ./build.sh --dmg       also build build/MicroslopSweeper.dmg, the disk image
#                          to share: app, Applications shortcut and uninstaller
#   ./build.sh --install   build, then install into /Applications on this Mac
#
# Optional, for sharing with other Macs without security warnings (needs an
# Apple Developer account):
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh --dmg
#   NOTARY_PROFILE=<profile> also notarizes the DMG (create the profile once with:
#   xcrun notarytool store-credentials <profile>)
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MicroslopSweeper"
EXE="MicroslopSweeper"
MIN_OS="13.0"
APP="build/$APP_NAME.app"
UNINSTALLER="build/Uninstall $APP_NAME.app"
DMG="build/$APP_NAME.dmg"
VOL="$APP_NAME"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"     # "-" = ad hoc (this Mac only)
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

DO_DMG=0; DO_INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --dmg) DO_DMG=1 ;;
    --install) DO_INSTALL=1 ;;
    -h|--help) sed -n '3,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $arg (try --help)"; exit 2 ;;
  esac
done

if ! command -v swiftc >/dev/null 2>&1; then
  echo "The Swift compiler isn't installed. Install Apple's free Command Line Tools with:"
  echo "  xcode-select --install"
  echo "then run this script again."
  exit 1
fi

# Runs codesign quietly: its routine "replacing existing signature" notes
# (Apple's tools sign new builds automatically) are hidden, but any real
# error is shown in full and stops the build.
quiet_codesign() {
  local out
  if ! out="$(codesign "$@" 2>&1)"; then
    echo "$out"
    return 1
  fi
  printf '%s\n' "$out" | grep -v 'replacing existing signature' | sed '/^$/d' || true
}

sign() {  # sign <bundle>
  if [ "$SIGN_IDENTITY" = "-" ]; then
    quiet_codesign --force --deep --sign - "$1"
  else
    quiet_codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$1"
  fi
}

# ---------------------------------------------------------------------------
# App
# ---------------------------------------------------------------------------

echo "==> Compiling"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

SOURCES=(Sources/*.swift)
built=()
for arch in arm64 x86_64; do
  if swiftc -O -swift-version 5 -parse-as-library \
       -target "$arch-apple-macos$MIN_OS" \
       "${SOURCES[@]}" -o "build/obj/$EXE-$arch" 2>"build/obj/$arch.log"; then
    built+=("build/obj/$EXE-$arch")
  else
    echo "    ($arch build skipped; see build/obj/$arch.log)"
  fi
done

if [ ${#built[@]} -eq 0 ]; then
  echo "Build failed:"
  cat build/obj/*.log
  exit 1
elif [ ${#built[@]} -eq 2 ]; then
  lipo -create "${built[@]}" -output "$APP/Contents/MacOS/$EXE"
  echo "    universal (Apple silicon + Intel)"
else
  cp "${built[0]}" "$APP/Contents/MacOS/$EXE"
fi

echo "==> Assembling app"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/helper.sh Resources/remove-ms-apps.sh Resources/com.local.remove-ms-apps.plist \
   Resources/Logo.png Resources/MenuBarIcon.png Resources/MenuBarIcon@2x.png \
   uninstall.sh "$APP/Contents/Resources/"
chmod 755 "$APP/Contents/Resources/"*.sh
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing app ($([ "$SIGN_IDENTITY" = "-" ] && echo "ad hoc, this Mac only" || echo "$SIGN_IDENTITY"))"
sign "$APP"
echo "==> Built $APP"

# ---------------------------------------------------------------------------
# Disk image
# ---------------------------------------------------------------------------

build_uninstaller() {
  echo "==> Building uninstaller"
  rm -rf "$UNINSTALLER"
  osacompile -o "$UNINSTALLER" Resources/Uninstaller.applescript
  local res="$UNINSTALLER/Contents/Resources" info="$UNINSTALLER/Contents/Info.plist"
  install -m 755 uninstall.sh "$res/uninstall.sh"
  iconutil -c icns Resources/UninstallIcon.iconset -o "$res/applet.icns"
  # Newer applets take their icon from Assets.car; use applet.icns instead
  rm -f "$res/Assets.car"
  /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$info" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.local.microslopsweeper.uninstaller" "$info" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.local.microslopsweeper.uninstaller" "$info"
  /usr/libexec/PlistBuddy -c "Set :CFBundleName Uninstall $APP_NAME" "$info" 2>/dev/null || true
  sign "$UNINSTALLER"
}

build_dmg() {
  build_uninstaller
  echo "==> Building disk image"
  local stage="build/dmg" rw="build/rw.dmg" bg dev mnt
  rm -rf "$stage" "$rw" "$DMG"
  mkdir -p "$stage/.background"
  ditto "$APP" "$stage/$APP_NAME.app"
  ditto "$UNINSTALLER" "$stage/Uninstall $APP_NAME.app"
  ln -s /Applications "$stage/Applications"

  # Background: a Retina-ready TIFF when tiffutil is available
  if command -v tiffutil >/dev/null 2>&1; then
    tiffutil -cathidpicheck Resources/dmg-background.png Resources/dmg-background@2x.png \
      -out "$stage/.background/background.tiff" >/dev/null 2>&1
    bg="background.tiff"
  else
    cp Resources/dmg-background.png "$stage/.background/background.png"
    bg="background.png"
  fi
  cp "$APP/Contents/Resources/AppIcon.icns" "$stage/.VolumeIcon.icns"

  # Detach any disk image already mounted under this name
  if [ -d "/Volumes/$VOL" ]; then hdiutil detach "/Volumes/$VOL" -force -quiet || true; fi

  hdiutil create -srcfolder "$stage" -volname "$VOL" -fs HFS+ -format UDRW -ov "$rw" -quiet
  # macOS 26 and later print a notice that "hdiutil attach" is deprecated in
  # favour of "diskutil image attach". It still works, so the notice goes to a
  # log that's only shown if attaching fails.
  dev="$(hdiutil attach -readwrite -noverify -noautoopen "$rw" 2>build/attach.log | awk '/Apple_HFS/ {print $1; exit}')"
  if [ -z "$dev" ]; then
    echo "Couldn't open the disk image to arrange it:"
    cat build/attach.log
    exit 1
  fi
  mnt="/Volumes/$VOL"
  sleep 1

  # Show the custom volume icon
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$mnt"
  else
    xattr -wx com.apple.FinderInfo \
      "0000000000000000040000000000000000000000000000000000000000000000" "$mnt" 2>/dev/null || true
  fi

  # Lay out the window. Positions match tools/make_dmg_background.py.
  # The first time, macOS asks to let Terminal control Finder: click OK.
  if ! osascript <<OSA
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 588}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 96
    set text size of opts to 13
    set background picture of opts to file ".background:$bg"
    set position of item "$APP_NAME.app" of container window to {165, 165}
    set position of item "Applications" of container window to {495, 165}
    set position of item "Uninstall $APP_NAME.app" of container window to {330, 345}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
OSA
  then
    echo "    Warning: couldn't arrange the window (Finder permission?). The disk image works, but"
    echo "    its window won't have the background. Allow Terminal to control Finder in"
    echo "    System Settings > Privacy & Security > Automation, then run this again."
  fi

  chmod -Rf go-w "$mnt" || true
  sync
  hdiutil detach "$dev" -quiet || hdiutil detach "$dev" -force -quiet
  hdiutil convert "$rw" -format UDZO -imagekey zlib-level=9 -o "$DMG" -quiet
  rm -f "$rw"

  if [ "$SIGN_IDENTITY" != "-" ]; then
    quiet_codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    if [ -n "$NOTARY_PROFILE" ]; then
      echo "==> Notarizing (this can take a few minutes)"
      xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
      xcrun stapler staple "$DMG"
    fi
  fi
  echo "==> Built $DMG"
}

[ "$DO_DMG" -eq 1 ] && build_dmg

# ---------------------------------------------------------------------------
# Install on this Mac
# ---------------------------------------------------------------------------

if [ "$DO_INSTALL" -eq 1 ]; then
  # The app runs its scripts as administrator, so it's installed owned by the
  # system (root) where other programs can't change it. This needs your password.
  echo "==> Installing to /Applications (your password is needed to lock the app)"
  sudo rm -rf "/Applications/$APP_NAME.app" "/Applications/App Sweeper.app"   # also removes the old name
  sudo ditto "$APP" "/Applications/$APP_NAME.app"
  sudo chown -R root:wheel "/Applications/$APP_NAME.app"
  sudo chmod -R go-w "/Applications/$APP_NAME.app"
  echo "==> Installed to /Applications/$APP_NAME.app"
  open "/Applications/$APP_NAME.app"
elif [ "$DO_DMG" -eq 1 ]; then
  echo "Open $DMG to see the installer window. To update an installed copy, open"
  echo "MicroslopSweeper from that window and click Update."
else
  echo "Run ./build.sh --dmg to make the disk image, or ./build.sh --install to install here."
fi
