![Cloud Offline](docs/preview.png)

# Cloud Offline

A Mac app that shows which Dropbox and Google Drive files are downloaded to your Mac (available offline), how much disk space they take, and lets you switch them to online-only or download them.

## Download

**[Download the latest Cloud Offline (DMG)](https://github.com/michaeldolejs/cloud-offline/releases/latest)**, open it and drag Cloud Offline into Applications. Requires macOS 14 or later, Apple Silicon or Intel.

Cloud Offline isn't signed with an Apple Developer ID, so macOS blocks the first launch. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

When a new version comes out, Cloud Offline tells you and offers the download.

## Build from source

- Source: `app/CloudOffline.swift`, `app/SelfUpdate.swift`
- Build: `app/build.sh` (builds into `app/build/` and installs into `~/Applications`)
- On a second Mac: double-click `app/build/Install.command`; after that the app updates itself.
- Offline vs. online is detected from the macOS `SF_DATALESS` file flag.

Older web version (Python server): `server.py`, `index.html`, `Cloud Offline.command`.

## Contact

Questions or problems: [michael.dolejs@me.com](mailto:michael.dolejs@me.com)
