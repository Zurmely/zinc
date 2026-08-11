# Zinc

A native macOS menu bar app for saving text selections with context. Double-tap **Shift** to save, then **Option+Shift+V** to browse, search, and copy your saved clips.

## Features

- **Double-tap Shift** — captures the current text selection from any app
- **Rich content capture** — reads HTML, RTF, and images from the pasteboard and converts them to Markdown
- **Markdown vault** — each capture is saved as a `.md` file under `~/Zinc/YYYY-MM/DD/App/timestamp.md`
- **Context capture** — saves the source app name; for supported browsers also captures page URL and title (Safari, Safari Technology Preview, Chrome and channels, Brave, Vivaldi, Opera, Chromium, Arc, Dia, Edge, Orion; not Firefox)
- **Option+Shift+V** — opens a Spotlight-style floating panel to browse saved clips (configurable in Settings)
- **Search** — filter clips by text, app name, or URL
- **Multi-select** — Space / Cmd+Click to toggle rows, Shift+Click or Shift+↑/↓ for ranges; copy multiple clips as newline-joined plain text
- **Persistent storage** — clips saved to `~/Library/Application Support/Zinc/clips.json`
- **Deep links** — `zinc://clip/<uuid>` opens the panel with that clip selected
- **Spotlight** — clips are indexed in Core Spotlight (password-manager / excluded sources are skipped)
- **Optional iCloud sync** — opt-in from Settings; syncs clip text and metadata to Zinc on iPhone and iPad (Markdown vault stays local on Mac)

## Requirements

- macOS 14.0 or later
- Swift 5.9+ tools (`Package.swift` declares `// swift-tools-version: 5.9`; Command Line Tools or Xcode)
- iOS 17.0+ and Xcode for the mobile app
- Apple Developer account for CloudKit sync (both Mac and iOS targets)

## Build & Run

`scripts/bundle.sh` builds a release binary and assembles a signed `Zinc.app` in the **repository root** (gitignored). Intermediate SPM artifacts go under `.build` by default, or under whatever you set with `BUILD_PATH`.

```bash
# Recommended: keep the SPM build tree out of Documents (avoids build.db I/O issues)
BUILD_PATH=/tmp/zinc-build ./scripts/bundle.sh
open Zinc.app
```

Plain local build (uses `$ROOT/.build`):

```bash
./scripts/bundle.sh
open Zinc.app
```

Always launch the app bundle (`open Zinc.app`), not the raw binary under `.build` / `BUILD_PATH` — Accessibility TCC is tied to the signed app identity.

If no Apple Development (or Developer ID) signing identity is available, the script falls back to **ad-hoc** signing and prints a loud warning: Accessibility must be re-granted after every rebuild because the CDHash changes.

Notarized releases, Sparkle updates, and Developer ID distribution are not part of this repo yet (see ZINC-048).

## Permissions

Zinc needs two macOS permissions to work fully:

### Accessibility (required)

Required for the double-Shift shortcut and selection capture.

1. Launch Zinc
2. When prompted, click **Open System Settings**
3. Enable **Zinc** under Privacy & Security → Accessibility

You can also open this from the menu bar icon → **Open Accessibility Settings**.

### Automation (optional, for browser URLs)

The first time you save a selection from a supported browser, macOS will ask for Automation permission so Zinc can read the current page URL and title. Zinc ships with the `com.apple.security.automation.apple-events` entitlement so Automation can work in hardened-runtime signed builds; without that entitlement (or without granting Automation), captures still save text but omit page URL/title.

## Usage

| Action | Shortcut |
|--------|----------|
| Save selection | Double-tap Shift |
| Open clip panel | Option+Shift+V (default; configurable) |
| Navigate list | ↑ / ↓ |
| Extend selection | Shift+↑ / Shift+↓ or Shift+Click |
| Toggle selection | Space or Cmd+Click |
| Expand / collapse detail | Tab |
| Copy | Return or Cmd+C |
| Delete | Cmd+Delete |
| Open clip from save HUD | Cmd+Click the HUD |
| Close panel | Esc |

In-app footer hints mirror these shortcuts.

## Menu Bar

Click the clipboard icon in the menu bar for:

- Show Saved Clips
- Settings…
- Open Zinc Folder
- Choose Zinc Folder…
- Open Accessibility Settings
- Clear All Clips (destructive; confirmation required)
- Quit Zinc

### Double-Shift Settings

Open **Settings…** to tune false-positive filters without disabling Zinc in design apps:

- **Ignore Shift while a mouse button is held** — skips Shift+drag resize/scale
- **Require short Shift taps** — longer holds (e.g. constrain proportions) do not arm capture
- **Excluded Apps** — disable double-Shift per app; the panel hotkey still works

### Save Confirmation Settings

- **Show save confirmation** — toggle the HUD pill independently of sound
- **Play sound on save** — mute Tink without hiding the HUD
- **Position** — choose a screen corner for the pill
- **Duration** — how long an expanded confirmation stays visible
- Reduce Motion uses a cross-fade instead of the width-expand animation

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

Remote `http(s)` images referenced in captured HTML are **not** downloaded unless you enable **Download remote images** in Settings → Export. When enabled, Zinc fetches them with a short timeout and falls back to the original URL on failure.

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
- Browser URL/title capture requires a supported browser, the Apple Events entitlement, and per-browser Automation approval; Firefox is not supported (no scriptable tab API)
- Selection capture synthesizes Cmd+C; your clipboard is restored after each save
- Concealed, transient, and auto-generated pasteboard content is never saved; password-manager apps are always refused
- Remote image download is opt-in; timeouts leave the original URL in the Markdown
- iCloud sync requires a paid Apple Developer account and CloudKit container setup
- The iOS app syncs clip metadata only (no Markdown vault or images on phone)
- Ad-hoc signed local builds invalidate Accessibility TCC on every rebuild
- There is no notarized/distributable release or auto-update mechanism yet

## Troubleshooting

| Symptom | What to check |
|---------|----------------|
| Double-Shift does nothing | Accessibility toggle for Zinc; after an ad-hoc rebuild, remove and re-add Zinc in System Settings |
| Panel hotkey does nothing | Another app may own the shortcut — change it in Settings |
| Browser captures miss URL/title | Grant Automation for that browser; confirm the browser is in the supported list |
| Nothing useful in Console | Enable **Write debug log to disk** under Settings → Diagnostics |

Debug log path (always used for browser Automation context lines; broader app logs when Diagnostics is enabled):

```
~/Library/Application Support/Zinc/debug.log
```

When filing a bug, attach that file if it exists.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for build, test, and signing setup. Notable changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

Zinc is released under the [MIT License](LICENSE).
