# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Marketing version is defined once in [`VERSION`](VERSION). `scripts/bundle.sh` stamps it into the Mac app’s `Info.plist`; set `BUILD_NUMBER` in CI for the build number (`CFBundleVersion`).

## [Unreleased]

## [1.0.0] - 2026-08-10

### Added

- macOS menu bar app: double-tap Shift capture, Option+Shift+V clip panel, Markdown vault, and optional iCloud sync
- iOS companion app for browsing synced clips
