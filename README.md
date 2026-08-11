# Zinc

A native macOS menu bar app for saving text selections with context. Double-tap **Shift** to save, then **Option+Shift+V** to browse, search, and copy your saved clips.

## Features

- **Double-tap Shift** — captures the current text selection from any app
- **Rich content capture** — reads HTML, RTF, and images from the pasteboard and converts them to Markdown
- **Markdown vault** — each capture is saved as a `.md` file under `~/Zinc/YYYY-MM/DD/App/timestamp.md`
- **Context capture** — saves the source app name; for Safari, Chrome, Arc, and Edge also captures page URL and title
- **Option+Shift+V** — opens a Spotlight-style floating panel to browse saved clips
- **Search** — filter clips by text, app name, or URL
- **Multi-select** — Space to toggle selection, copy multiple clips as newline-joined plain text
- **Persistent storage** — clips saved to `~/Library/Application Support/Zinc/clips.json`
- **Deep links** — `zinc://clip/<uuid>` opens the panel with that clip selected
- **Spotlight** — clips are indexed in Core Spotlight (password-manager / excluded sources are skipped)
- **Optional iCloud sync** — opt-in from Settings; syncs clip text and metadata to Zinc on iPhone and iPad (Markdown vault stays local on Mac)

## Requirements

- macOS 14.0 or later
- Swift 6.x (Command Line Tools or Xcode)
- iOS 17.0+ and Xcode for the mobile app
- Apple Developer account for CloudKit sync (both Mac and iOS targets)

## Build & Run

```bash
./scripts/bundle.sh
open Zinc.app
```

If the local `.build` directory gets corrupted, use a clean build path:

```bash
BUILD_PATH=/tmp/zinc-build ./scripts/bundle.sh
open Zinc.app
```

## Permissions

Zinc needs two macOS permissions to work fully:

### Accessibility (required)

Required for the double-Shift shortcut and selection capture.

1. Launch Zinc
2. When prompted, click **Open System Settings**
3. Enable **Zinc** under Privacy & Security → Accessibility

You can also open this from the menu bar icon → **Open Accessibility Settings**.

### Automation (optional, for browser URLs)

The first time you save a selection from Safari, Chrome, Arc, or Edge, macOS will ask for Automation permission so Zinc can read the current page URL and title.

## Usage

| Action | Shortcut |
|--------|----------|
| Save selection | Double-tap Shift |
| Open clip panel | Option+Shift+V |
| Navigate list | ↑ / ↓ |
| Toggle selection | Space |
| Copy | Return or Cmd+C |
| Delete | Delete |
| Close panel | Esc |

## Menu Bar

Click the clipboard icon in the menu bar for:

- Show Saved Clips
- Settings…
- Open Zinc Folder
- Choose Zinc Folder…
- Clear All Clips
- Open Accessibility Settings
- Quit Zinc

### Double-Shift Settings

Open **Settings…** to tune false-positive filters without disabling Zinc in design apps:

- **Ignore Shift while a mouse button is held** — skips Shift+drag resize/scale
- **Require short Shift taps** — longer holds (e.g. constrain proportions) do not arm capture
- **Excluded Apps** — disable double-Shift per app; Option+Shift+V still works

## Markdown Vault

Each capture is exported in the background to a Markdown file with YAML front matter:

```
~/Zinc/
  2026-08/
    02/
      Safari/
        2026-08-02_23-42-07.md
        2026-08-02_23-42-07-assets/
          image-1.png
```

The vault location defaults to `~/Zinc` and can be changed from the menu bar. Images from rich selections are saved as sidecar files and linked relatively in the Markdown.

## Optional iCloud Sync

iCloud sync is **off by default**. Local `clips.json` and the Markdown vault continue to work without an Apple ID or network access.

### Enable on Mac

1. Open **Settings…** from the menu bar
2. Under **iCloud**, turn on **Sync clips with iCloud**
3. Sign in to iCloud on your Mac if prompted

Only clip text and metadata sync. Markdown vault files and assets remain on your Mac.

### Zinc Mobile (iOS)

The iOS companion app lives in `Apps/ZincMobile/`. Open `ZincMobile.xcodeproj` in Xcode, select your team, and run on a device or simulator.

- Browse, search, copy, and delete synced clips
- Uses the same iCloud container as the Mac app (`iCloud.com.zurmely.zinc`)
- Keeps a local cache for offline viewing after the first sync

### CloudKit setup (Developer)

Both targets need the same CloudKit container:

1. In [Apple Developer](https://developer.apple.com/account/resources/identifiers/list), ensure bundle IDs exist:
   - `com.zurmely.zinc` (macOS)
   - `com.zurmely.zinc.ios` (iOS)
2. Enable **iCloud** capability with CloudKit for both
3. Create container `iCloud.com.zurmely.zinc` and attach it to both App IDs
4. Sign the Mac app with entitlements (`Resources/Zinc.entitlements`) — `bundle.sh` passes them to `codesign` when present
5. Use the same iCloud account on Mac and iPhone for private database sync


## Privacy

Zinc refuses to capture secrets and ephemeral clipboard content:

- Pasteboard items marked `org.nspasteboard.ConcealedType` (used by password managers)
- Pasteboard items marked `org.nspasteboard.TransientType` or `org.nspasteboard.AutoGeneratedType`
- Content from well-known password manager apps (1Password, Bitwarden, LastPass, Dashlane, Keychain Access, Passwords, KeePassXC, and others), even if removed from the editable Excluded Apps list

These protections apply at capture time so refused content is never written to `clips.json` or the Markdown vault.

## Deep Links & Spotlight

Open a specific clip from another app or script:

```bash
open "zinc://clip/<uuid>"
```

Spotlight results for indexed clips also open Zinc on that clip. Indexing skips clips from built-in password-manager exclusions (`CaptureExclusions`); concealed pasteboard content is never stored in the first place (`PasteboardPrivacy`).

### Deferred: App Intents / Shortcuts

Full Shortcuts actions (“Save Selection”, “Search Clips”, “Get Latest Clip”) are deferred. Zinc is an SPM + `bundle.sh` app without Xcode’s App Intents metadata pipeline (`appintentsmetadataprocessor`), so intents would compile but not reliably appear in Shortcuts until the app is packaged with that tooling.

## Known Limitations

- Double-Shift detection requires Accessibility permission
- Browser URL capture requires per-browser Automation approval
- Selection capture synthesizes Cmd+C; your clipboard is restored after each save
- Concealed, transient, and auto-generated pasteboard content is never saved
- Remote image downloads use a short timeout and fall back to the original URL on failure
- iCloud sync requires a paid Apple Developer account and CloudKit container setup
- The iOS app syncs clip metadata only (no Markdown vault or images on phone)
- App Intents / Shortcuts actions are not shipped yet (see above)
