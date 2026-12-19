#!/bin/zsh
# Builds "Cloud Offline.app" into build/ and installs it into ~/Applications.
# build/ syncs through Dropbox: on any Mac double-click build/Install.command once,
# after that the installed app updates itself whenever a newer build lands here.
set -e
cd "$(dirname "$0")"
BUILD=$(date +%Y%m%d%H%M%S)   # build number = timestamp, so the other Mac sees which build is newer
APP="build/Cloud Offline.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/tmp
swiftc -O -target arm64-apple-macos14.0 -swift-version 5 -parse-as-library CloudOffline.swift SelfUpdate.swift -o "$APP/Contents/MacOS/CloudOffline"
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
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict></plist>
PLIST
rm -rf build/tmp
xattr -cr "$APP"
codesign --force --deep -s - "$APP"
cp Install.command build/ && chmod +x build/Install.command
# transition: older installed builds on other Macs still look for the old installer name
cp Install.command build/Nainstalovat.command && chmod +x build/Nainstalovat.command
zsh build/Install.command
