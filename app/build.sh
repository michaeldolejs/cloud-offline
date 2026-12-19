#!/bin/zsh
# Builds "Cloud Offline.app" into build/ and installs it into ~/Applications.
# build/ syncs through Dropbox: on any Mac double-click build/Install.command once,
# after that the installed app updates itself whenever a newer build lands here.
# Release mode (GitHub Actions): RELEASE_VERSION=1.2 GITHUB_REPO=owner/repo ./build.sh
#   builds a universal app and packs build/Cloud-Offline-<version>.dmg; installs nothing.
set -e
cd "$(dirname "$0")"
BUILD=$(date +%Y%m%d%H%M%S)   # build number = timestamp, so the other Mac sees which build is newer
VERSION="${RELEASE_VERSION:-1.0}"
APP="build/Cloud Offline.app"
SOURCES=(CloudOffline.swift SelfUpdate.swift ReleaseCheck.swift)
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/tmp
if [[ -n "$RELEASE_VERSION" ]]; then
  for ARCH in arm64 x86_64; do
    swiftc -O -target $ARCH-apple-macos14.0 -swift-version 5 -parse-as-library $SOURCES -o build/tmp/$ARCH
  done
  lipo -create build/tmp/arm64 build/tmp/x86_64 -output "$APP/Contents/MacOS/CloudOffline"
else
  swiftc -O -target arm64-apple-macos14.0 -swift-version 5 -parse-as-library $SOURCES -o "$APP/Contents/MacOS/CloudOffline"
fi
swiftc -O -target arm64-apple-macos14.0 make-icon.swift -o build/tmp/make-icon
build/tmp/make-icon build/tmp/AppIcon.iconset
iconutil -c icns build/tmp/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string></array>
  <key>CFBundleName</key><string>Cloud Offline</string>
  <key>CFBundleDisplayName</key><string>Cloud Offline</string>
  <key>CFBundleIdentifier</key><string>local.michael.cloudoffline</string>
  <key>CFBundleExecutable</key><string>CloudOffline</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict></plist>
PLIST
rm -rf build/tmp
if [[ -n "$RELEASE_VERSION" ]]; then
  # A downloaded copy checks GitHub for new versions instead of Dropbox.
  /usr/libexec/PlistBuddy -c "Add :GitHubRepo string ${GITHUB_REPO:-michaeldolejs/cloud-offline}" "$APP/Contents/Info.plist"
fi
xattr -cr "$APP"
codesign --force --deep -s - "$APP"
if [[ -n "$RELEASE_VERSION" ]]; then
  STAGE=$(mktemp -d)
  cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Cloud Offline" -srcfolder "$STAGE" -ov -format UDZO "build/Cloud-Offline-$VERSION.dmg"
  rm -rf "$STAGE"
  echo "Done: app/build/Cloud-Offline-$VERSION.dmg"
  exit 0
fi
cp Install.command build/ && chmod +x build/Install.command
# transition: older installed builds on other Macs still look for the old installer name
cp Install.command build/Nainstalovat.command && chmod +x build/Nainstalovat.command
zsh build/Install.command
