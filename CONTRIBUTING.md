# Contributing

## Build (macOS)

```bash
./scripts/bundle.sh
open Zinc.app
```

If `.build` is corrupt or flaky under Documents, use a clean path:

```bash
BUILD_PATH=/tmp/zinc-build ./scripts/bundle.sh
open Zinc.app
```

For a compile-only check without bundling:

```bash
swift build --build-path /tmp/zinc-build
```

## Test

```bash
swift test --build-path /tmp/zinc-build
```

## Signing

`scripts/bundle.sh` codesigns the app with entitlements from `Resources/Zinc.entitlements`.

- Prefers an **Apple Development** identity (stable CDHash so Accessibility grants stick across rebuilds)
- Falls back to **Developer ID Application**, then ad-hoc (`-s -`) if none are found
- Override with `CODE_SIGN_IDENTITY="Apple Development: Your Name (TEAMID)"`
- Local builds strip iCloud entitlements unless you set `PROVISIONING_PROFILE_PATH` to a provisioning profile (otherwise launchd may refuse to open the app)

After bundling, `scripts/verify-release.sh` checks that Apple Events entitlement is present. For a browser URL smoke check:

```bash
VERIFY_BROWSER_CAPTURE=1 ./scripts/bundle.sh
```

## Versioning

- Marketing version: edit [`VERSION`](VERSION) only (single source for the Mac app)
- Build number: set `BUILD_NUMBER` in CI; defaults to `1` locally
- Record user-facing changes in [`CHANGELOG.md`](CHANGELOG.md)
- For the iOS app, keep Xcode `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` aligned with `VERSION` / `BUILD_NUMBER`

## iOS

Open `Apps/ZincMobile/ZincMobile.xcodeproj` in Xcode, select your team, and run on a device or simulator. CloudKit setup is documented in the README.
