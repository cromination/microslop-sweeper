# MicroslopSweeper

<img src="Resources/AppIcon-1024.png" alt="MicroslopSweeper icon" width="128" align="right">

A native macOS app that finds Microsoft apps, lets you choose which ones to
remove, and keeps them removed if Microsoft reinstalls them. It can also
silence or remove Microsoft AutoUpdate.

Written in SwiftUI with a small set of shell scripts. Requires macOS 13
(Ventura) or later.

> **Before you use it on a work Mac:** if your Mac is managed by your
> organization (check with `profiles status -type enrollment`), its management
> software may reinstall these apps, and removing them may be against
> policy. Ask your IT team first.

## Features

- **Scan** your Applications folders, including `~/Applications` and one
  folder level down, for apps from Microsoft. Each one is shown with its icon,
  version and size, and is marked if it's open.
- **Choose** what to remove with checkboxes. By default Edge, Word, Excel,
  OneNote, Outlook, PowerPoint and Microsoft 365 Copilot are ticked. Other
  Microsoft apps, like Teams, are not.
- **Remove** the selected apps. Each app is quit first, its extensions (such as
  Outlook's Spotlight importer) are unregistered, and the installer records
  macOS has for it are cleared.
- **Background protection** keeps the selected apps removed. It checks at
  startup, whenever `/Applications` changes, and every 5 minutes.
- **Microsoft AutoUpdate** can be left on, silenced (no background checks or
  pop-ups) or removed.
- **Notifications** each time something is removed, and an **Activity** log.
- **The Worst Offenders**: a Wrapped-style story of the Microsoft apps that
  tried hardest to come back, with interactive charts.
- **Menu bar icon** with protection status, a quick scan, and shortcuts to
  open or quit the app.
- **Dismiss Microsoft notifications** closes alerts such as *"Spotlight
  Importer Extension Added: Microsoft Outlook added 1 Spotlight importer
  extension"* as soon as they appear.

## Install

1. Open **MicroslopSweeper.dmg**. A window opens with the app, a shortcut to
   your Applications folder, and an uninstaller.
2. Drag **MicroslopSweeper** onto **Applications**.
3. Open MicroslopSweeper from Applications. The first time, it asks you to
   **Finish Installing** and for your password. This makes the app owned by
   the system, so no other program can change the scripts it runs as
   administrator. See [Security](#security).

If you open the app straight from the disk image, it offers to copy itself
into Applications and set itself up in one step.

### Updating

1. Open the new **MicroslopSweeper.dmg**.
2. Double-click **MicroslopSweeper** in the disk image window. Don't drag it
   onto Applications: the installed copy is owned by the system, and Finder
   can't replace it while it's running in the menu bar.
3. Click **Update** and enter your password.

MicroslopSweeper closes any copy that's running, including one that's only
in the menu bar (and force quits it if it doesn't close within 5 seconds),
replaces it in Applications, and reopens the new version. Your settings and
block list are kept.

If **Dismiss Microsoft notifications** is on, macOS asks for Accessibility
permission again after an update, because it treats each new build as a
different app.

> **"Apple could not verify MicroslopSweeper…"**: builds that aren't signed
> with an Apple Developer ID get this warning on other Macs. Click **Done**,
> open **System Settings > Privacy & Security**, and click **Open Anyway**
> next to the message about MicroslopSweeper. To avoid this, sign and notarize
> your build (see below).

## Build

Install Apple's free Command Line Tools, if you don't have them:

```bash
xcode-select --install
```

Then:

```bash
git clone <your-repo-url> MicroslopSweeper
cd MicroslopSweeper
./build.sh --dmg       # builds build/MicroslopSweeper.dmg to share
./build.sh --install   # or: build and install straight into /Applications here
```

`./build.sh` on its own just builds `build/MicroslopSweeper.app`. It compiles
a universal binary (Apple silicon and Intel) where possible.

The first time you run `--dmg`, macOS asks whether Terminal may control
Finder. This is used to lay out the disk image window. Click **OK**.

### Signing and notarizing (optional)

To share the disk image without the security warning, you need an Apple
Developer account:

```bash
xcrun notarytool store-credentials my-notary-profile    # once
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE=my-notary-profile ./build.sh --dmg
```

## Using it

1. Click **Scan for Microsoft Apps**.
2. Tick the apps to remove. The **Not Installed** section lists apps on your
   block list that aren't on the Mac right now. Untick one to allow it to be
   installed again.
3. Set the options: **Keep selected apps removed**, **Microsoft AutoUpdate**,
   and **Notify me**.
4. Click **Remove**. macOS asks for your administrator password.

**Turn Off Protection** stops the background job and turns Microsoft
AutoUpdate back on. **Activity** shows the log.

### The Worst Offenders

Like Spotify Wrapped, but for Microsoft apps that wouldn't take no for an
answer. Open it with the **Worst Offenders** button in the window's header,
**Sweep > The Worst Offenders** (Shift+Cmd+O), or the menu bar icon. Click
**Next** or press the arrow keys to move through six cards. To go back to the
main window, click the **✕** in the top-right corner or press Esc (or **Done**
on the last card):

1. **Intro:** how many times Microsoft tried overall, and how many times a
   day.
2. **The Podium:** your top 3, ranked by install attempts, then by noise,
   with each one's attempts per day.
3. **Most Persistent:** install attempts per app, as a donut chart, with
   attempts per day and each app's peak day (its most attempts on one date).
4. **Most Frequent:** install attempts per day for each app ("2 a day",
   "comes back every 12 hours"), as rings. The longer the ring, the more often
   it tried.
5. **Most Chatty:** alerts closed, extensions and Spotlight importers added,
   and background wake-ups stopped, as a donut chart.
6. **Summary:** the totals, attempts per day, and your worst offender. **Save Image…** saves it
   as a PNG to share.

The charts are interactive: hover a slice or ring to highlight it and see its
numbers, and click to keep it highlighted. Choose **All Time**, **This Year**
or **Last 30 Days** at the bottom.

It's built from two records on your Mac. Nothing is sent anywhere:

- **The removal log** (`/var/log/remove-ms-apps.log`): each successful
  removal counts as an install attempt. An app's attempts per day come from
  its average time between attempts, so it needs at least two. The overall
  figure is all attempts divided by the days since the first one in the
  period. Retries after a failed removal don't
  count, so a stuck app isn't overcounted.
- **Alerts closed** (`~/Library/Application Support/MicroslopSweeper/alerts.log`):
  one line per Microsoft notification closed, with the date and the app's
  name. This starts with version 1.6, so alerts closed earlier aren't counted.

With no history yet, click **Preview with Sample Data** to see how it looks.

### The menu bar icon

MicroslopSweeper puts its icon (a broom sweeping two tiles) in the menu bar.
Click it to:

- **See the protection status:** whether background protection is on and
  when it last checked, and whether Microsoft notifications are being
  dismissed.
- **Quick Scan:** checks for Microsoft apps without opening the window. The
  menu reopens with the result. If blocked apps have come back, **Remove
  Them…** opens the window and asks you to confirm.
- **Open MicroslopSweeper**, **The Worst Offenders**, or **Quit
  MicroslopSweeper** (Cmd+Q).

While the icon is shown, closing the window leaves MicroslopSweeper running in
the menu bar, not the Dock. To remove the icon, turn off **Show in menu bar**
in the window. If **Dismiss Microsoft notifications** is on, the icon stays,
because that needs the app running.

Only the copy installed in Applications shows the icon. A copy opened from
the disk image (for example, to update) doesn't.

### Dismissing Microsoft notifications

When Microsoft apps install themselves, macOS shows alerts like *"Spotlight
Importer Extension Added"* or *"Background Items Added"* that stay until you
close them. Turn on **Dismiss Microsoft notifications** to have MicroslopSweeper
close them for you.

- **It needs Accessibility permission.** macOS has no official way for one app
  to remove another app's notifications, so MicroslopSweeper reads the alerts
  on screen and clicks their Close button for you. The first time, click
  **Allow…** and turn on MicroslopSweeper in **System Settings > Privacy &
  Security > Accessibility**.
- **It keeps MicroslopSweeper running.** While it's on, MicroslopSweeper stays
  in the menu bar when you close its window, and it opens at login. macOS may
  ask you to allow it in **Login Items & Extensions**. Turn the option off to
  stop opening at login.
- **It only closes Microsoft alerts about installing.** An alert is closed
  only if it mentions Microsoft and is either a macOS alert about something
  being added or allowed to run in the background, or comes from one of the
  apps you're removing (Edge, Word, Excel, PowerPoint, Outlook, OneNote,
  Copilot) or Microsoft AutoUpdate. Teams, OneDrive and Defender alerts, and
  emails or messages that just mention Microsoft, are left alone.
- **It looks for English text.** If your Mac isn't set to English, it may not
  recognize the alerts.
- **It doesn't read or keep your other notifications.** It looks at each alert
  only long enough to decide whether to close it, and the menu bar menu shows
  only the most recent Microsoft alert it closed.

If you rebuild the app yourself, macOS may treat the new build as a different
app. If notifications stop being dismissed, turn MicroslopSweeper off and on
again in Accessibility settings.

### If installing gets stuck

- **The window says "Working…" and nothing happens.** The password box may
  be behind another window. Look for it, or click **Cancel** (it appears after
  a few seconds) and try again.
- **"macOS blocked the change (App Management)".** Turn on MicroslopSweeper
  in **System Settings > Privacy & Security > App Management**, then click
  **Try Again**.
- **Any other message** says which file or folder is the problem. To finish
  installing from Terminal instead:
  ```bash
  sudo chown -R root:wheel /Applications/MicroslopSweeper.app
  sudo chmod -R go-w /Applications/MicroslopSweeper.app
  ```

### If macOS blocks a removal

macOS may stop apps being deleted ("Operation not permitted"). If that
happens, the app shows a button that opens **System Settings > Privacy &
Security > App Management**. Turn on **MicroslopSweeper** there, then click
**Remove** again.

Don't add `/bin/bash` (or any other shell) to App Management. That would let
*every* script on your Mac change or delete apps, not just this one.

The catch is that the background job runs on its own, without App Management
permission. If macOS blocks it from deleting an app, that app stays until you
click **Remove** yourself. When you scan, MicroslopSweeper tells you if any
blocked apps are back.

## How it works

| Part | Location | Role |
|---|---|---|
| App | `/Applications/MicroslopSweeper.app` | Scanning, choices, the interface |
| `helper.sh` | inside the app | Run as root through the password prompt. Installs the files below, runs a removal, and turns the background job on or off |
| `remove-ms-apps.sh` | `/Library/Application Support/MicroslopSweeper/` | Does the removing. Run by the helper and by the background job |
| `targets.txt`, `settings.conf` | `/Library/Application Support/MicroslopSweeper/` | Your block list (bundle IDs) and options |
| Background job | `/Library/LaunchDaemons/com.local.remove-ms-apps.plist` | Runs the script at startup, on changes to `/Applications`, and every 5 minutes |
| Log | `/var/log/remove-ms-apps.log` | Everything that was removed or failed |

To check the status from Terminal without changing anything:

```bash
sudo "/Library/Application Support/MicroslopSweeper/remove-ms-apps.sh" --check
```

## Security

The removal script runs as root, so it's written to be careful about what it
deletes and where it runs from:

- **Nothing it runs can be changed without your password.** The background
  job's script and settings live in a folder owned by root that only root can
  write to. When you finish installing, the app becomes owned by root. Until
  then, it refuses to run its helper, because the helper, or the folders it's
  in, could be changed by another user or program.
- **Deletion never follows links.** Before deleting, the script moves into
  the app's folder, checks that it's the real folder and not a link to
  somewhere else, then deletes the app by name. If the folder is swapped for
  a link afterwards, the deletion can't be redirected. Apps that are
  themselves links are skipped.
- **The block list only accepts Microsoft bundle IDs.** Each entry must start
  with `com.microsoft.` and contain only letters, digits, dots and dashes,
  with at most one `*` at the end. Anything else is ignored and logged, so a
  bad entry can never match other apps.
- **Installer records are cleared exactly.** The script asks macOS which
  installer receipts own each app (`pkgutil --file-info`) and forgets only
  those Microsoft receipts. It never matches receipts by partial name.

## Uninstall

Any of these:

- **From the disk image:** open **Uninstall MicroslopSweeper**, click
  **Uninstall**, and enter your password.
- **From the app:** choose **MicroslopSweeper > Uninstall MicroslopSweeper…**
  (also in the **Sweep** menu). The app removes everything, including itself,
  then quits.
- **From Terminal:**
  ```bash
  ./uninstall.sh              # lists what will be removed, then asks
  ./uninstall.sh --yes        # no question
  ./uninstall.sh --keep-log   # keep /var/log/remove-ms-apps.log
  ```

All three run the same script, `uninstall.sh`.
They remove the background job, the scripts and your settings, the log,
the Accessibility permission, login item and alert history, every copy of the app in `/Applications` and `~/Applications`, and turn
Microsoft AutoUpdate back on. They also clean up the older **App Sweeper**
version and the original `install.sh` scripts.

The uninstaller only deletes apps whose bundle ID is MicroslopSweeper's (or
App Sweeper's), and never follows links.

**It doesn't reinstall Microsoft apps that were removed.** Download those
from Microsoft if you want them back.

## Project layout

```
Sources/     SwiftUI app: MicroslopSweeperApp, SweeperModel, Views, MenuBar,
             NotificationSweeper, and Offenders{Data,Charts,View} for
             The Worst Offenders
Resources/   helper.sh, remove-ms-apps.sh, launchd plist, logo, icon sets,
             Uninstaller.applescript (the disk image's uninstaller),
             disk image window background
tools/       make_icon.py, make_dmg_background.py and make_menubar_icon.py,
             which draw the app and uninstaller icons, the disk image
             background and the menu bar icon (need Pillow or cairocffi)
Info.plist   App bundle metadata
build.sh     Builds the app and disk image; optionally signs, notarizes, installs
uninstall.sh Removes MicroslopSweeper (also inside the app and the uninstaller)
```

## License

Copyright (C) 2026 the MicroslopSweeper contributors.

This program is free software: you can redistribute it and/or modify it under
the terms of the GNU General Public License as published by the Free Software
Foundation, either version 3 of the License, or (at your option) any later
version. See [LICENSE](LICENSE).

This program is distributed in the hope that it will be useful, but WITHOUT
ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
FOR A PARTICULAR PURPOSE.

MicroslopSweeper is not affiliated with or endorsed by Microsoft. Microsoft,
Microsoft Edge, Microsoft 365, Word, Excel, PowerPoint, Outlook, OneNote and
Copilot are trademarks of the Microsoft group of companies.
