![Cloud Offline](docs/preview.png)

# Cloud Offline

A Mac app that shows which Dropbox and Google Drive files are downloaded to your Mac (available offline), how much disk space they take, and lets you switch them to online-only or download them.

- Source: `app/CloudOffline.swift`, `app/SelfUpdate.swift`
- Build: `app/build.sh` (builds into `app/build/` and installs into `~/Applications`)
- On a second Mac: double-click `app/build/Nainstalovat.command`; after that the app updates itself.
- Offline vs. online is detected from the macOS `SF_DATALESS` file flag.

Older web version (Python server): `server.py`, `index.html`, `Cloud Offline.command`.
