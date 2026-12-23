#!/bin/zsh
# Builds "build/Archiver.app". Publishes nothing. UNIVERSAL=1 includes Intel Macs.
# TEST=1 builds "build/test/Archiver Test.app" with its own ID, so a test never meets the real app or its settings.
set -e -o pipefail
cd "$(dirname "$0")"
VERSION=0.4.0 BUILD=4
# Its own scratch folder, so it can run next to `swift test`.
FLAGS=(-c release --product ArchiverApp --scratch-path .build/app)
[[ -n "$UNIVERSAL" ]] && FLAGS+=(--arch arm64 --arch x86_64)
swift build "${FLAGS[@]}"
BIN=$(swift build "${FLAGS[@]}" --show-bin-path)
NAME="Archiver" ID=io.github.axialforge.archiver APP="${OUT:-build}/Archiver.app"
[[ -n "$TEST" ]] && NAME="Archiver Test" ID=$ID.test APP="build/test/Archiver Test.app"
# Never pull the app out from under someone who is using it.
pgrep -f "$PWD/$APP/Contents/MacOS" >/dev/null && { echo "$NAME is running from $APP. Quit it first."; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ArchiverApp" "$APP/Contents/MacOS/Archiver"
# The debug symbols name every source file with its full path, which has the builder's user name in it.
strip -S "$APP/Contents/MacOS/Archiver"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The licenses of everything inside. The app shows this file from its Help menu.
{ echo "Archiver\n"; cat LICENSE; echo "\n\nSQLCipher\n"; cat Sources/CSQLCipher/LICENSE.md; echo "\n\nCredits\n"; cat THIRD-PARTY.md; } > "$APP/Contents/Resources/Licenses.txt"
BACKUP="Only for the encrypted backup of your archives, in the place you choose."
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>Archiver</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 AxialForge</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSContactsUsageDescription</key><string>Shows names instead of phone numbers, and keeps an encrypted history of your contacts if you set that up. Contacts is never changed, and nothing is sent anywhere.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Keeps an encrypted history of your events if you set that up. Archiver only reads your calendars. Nothing in them is changed, and nothing is sent anywhere.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Keeps an encrypted history of your reminders if you set that up. Archiver only reads them. Nothing in them is changed, and nothing is sent anywhere.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>$BACKUP</string>
  <key>NSNetworkVolumesUsageDescription</key><string>$BACKUP</string>
  <key>NSFileProviderDomainUsageDescription</key><string>$BACKUP</string>
  <key>NSDocumentsFolderUsageDescription</key><string>$BACKUP</string>
  <key>NSDesktopFolderUsageDescription</key><string>$BACKUP</string>
  <key>NSDownloadsFolderUsageDescription</key><string>$BACKUP</string>
</dict></plist>
PLIST
# Always the same identity: macOS ties Full Disk Access and the Keychain items to it.
SIGN=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')
[[ -z "$SIGN" ]] && echo "No Developer ID found: signing ad hoc. Full Disk Access must be granted again after every build."
# Notarizing needs a timestamp from Apple.
STAMP=(); [[ -n "$UNIVERSAL" ]] && STAMP=(--timestamp)
codesign --force "${STAMP[@]}" --options runtime --entitlements Config/App.entitlements --sign "${SIGN:--}" "$APP"
echo "Built $APP"
