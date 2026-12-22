#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export PATH="$DEVELOPER_DIR/usr/bin:/usr/bin:/bin"
if [[ ! -x "$DEVELOPER_DIR/usr/bin/swiftc" ]]; then
  echo 'Install the Command Line Tools with xcode-select --install.' >&2
  exit 1
fi
SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
export SDKROOT
shasum -a 256 -c Packaging/intents.sha256 || {
  echo 'Stale App Intents metadata. Maintainers should run scripts/update-intent-metadata.sh.' >&2
  exit 1
}

out="$PWD/DerivedData/CLT"
mkdir -p "$out"
stage=$(mktemp -d "$out/build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Einen Moment.app"
widget="$app/Contents/PlugIns/EinenMomentWidgets.appex"
version=$(awk '$1 == "MARKETING_VERSION" {print $3}' Version.xcconfig)
build=$(awk '$1 == "CURRENT_PROJECT_VERSION" {print $3}' Version.xcconfig)
flags=(-swift-version 6 -O -target arm64-apple-macos15.0 -sdk "$SDKROOT"
       -module-cache-path "$out/cache")
shared=(EinenMoment/AudioDevices.swift EinenMoment/AudioFavorites.swift EinenMomentWidgets/EinenMomentIntents.swift)

prepare_bundle() {
  local bundle="$1" module="$2" name="$3" suffix="$4" type="$5"
  local plist="$bundle/Contents/Info.plist"
  mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
  cp -R "Packaging/$module" "$bundle/Contents/Resources/Metadata.appintents"
  if [[ $type == APPL ]]; then
    plutil -create xml1 "$plist"
    plutil -insert LSUIElement -bool YES "$plist"
    plutil -insert CFBundleIconFile -string AppIcon "$plist"
  else
    cp EinenMomentWidgets/Info.plist "$plist"
  fi
  plutil -insert CFBundleIdentifier -string "dev.einenmoment.AudioSwitcher$suffix" "$plist"
  plutil -insert CFBundleName -string "$name" "$plist"
  plutil -insert CFBundleExecutable -string "$name" "$plist"
  plutil -insert CFBundlePackageType -string "$type" "$plist"
  plutil -insert CFBundleVersion -string "$build" "$plist"
  plutil -insert CFBundleShortVersionString -string "$version" "$plist"
  plutil -insert CFBundleDevelopmentRegion -string en "$plist"
  plutil -insert CFBundleInfoDictionaryVersion -string 6.0 "$plist"
  plutil -insert CFBundleSupportedPlatforms -json '["MacOSX"]' "$plist"
  plutil -insert LSMinimumSystemVersion -string 15.0 "$plist"
}

prepare_bundle "$app" Einen_Moment 'Einen Moment' '' APPL
prepare_bundle "$widget" EinenMomentWidgets EinenMomentWidgets .AudioOutputWidget 'XPC!'
icons="$stage/AppIcon.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
  src=EinenMoment/Assets.xcassets/AppIcon.appiconset
  cp "$src/icon-$size.png" "$icons/icon_${size}x$size.png"
  cp "$src/icon-$((size * 2)).png" "$icons/icon_${size}x$size@2x.png"
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"

# App Intents metadata encodes these exact Swift module names.
swiftc "${flags[@]}" -module-name Einen_Moment "${shared[@]}" \
  EinenMoment/EinenMomentApp.swift EinenMoment/AudioController.swift EinenMoment/FnShortcuts.swift \
  -o "$app/Contents/MacOS/Einen Moment"
swiftc "${flags[@]}" -module-name EinenMomentWidgets "${shared[@]}" \
  -application-extension -Xlinker -e -Xlinker _NSExtensionMain \
  EinenMomentWidgets/EinenMomentWidgets.swift -o "$widget/Contents/MacOS/EinenMomentWidgets"

entitlements="$stage/widget.plist"
plutil -create xml1 "$entitlements"
plutil -insert com\\.apple\\.security\\.app-sandbox -bool YES "$entitlements"
codesign --force --sign - --entitlements "$entitlements" "$widget"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
rm -rf "$out/Einen Moment.app"
mv "$app" "$out/"
echo "Built $out/Einen Moment.app"
