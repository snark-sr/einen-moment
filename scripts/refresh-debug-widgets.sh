#!/bin/bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
derived_data="$repo_root/DerivedData"
app="$derived_data/Build/Products/Debug/Einen Moment.app"
widget="$app/Contents/PlugIns/EinenMomentWidgets.appex"
version_config="$repo_root/Version.xcconfig"
refresh_lock="$derived_data/refresh-debug-widgets.lock"

mkdir -p "$derived_data"
if ! mkdir "$refresh_lock"; then
  printf 'Could not acquire the Debug widget refresh lock.\n' >&2
  exit 1
fi
trap 'rmdir "$refresh_lock"' EXIT

base_build="$(awk '$1 == "CURRENT_PROJECT_VERSION" && $2 == "=" { print $3 }' "$version_config")"
if [[ ! "$base_build" =~ ^[1-9][0-9]*$ ]]; then
  printf 'Expected a positive integer CURRENT_PROJECT_VERSION in Version.xcconfig.\n' >&2
  exit 1
fi

debug_build="$((base_build + 1))"
printf 'Building Debug app and widget with build number %s\n' "$debug_build"

xcodebuild -project "$repo_root/EinenMoment.xcodeproj" -scheme EinenMoment \
  -configuration Debug -destination 'generic/platform=macOS' \
  -derivedDataPath "$derived_data" CURRENT_PROJECT_VERSION="$debug_build" build

sed -i '' -E "s/^([[:space:]]*CURRENT_PROJECT_VERSION[[:space:]]*=[[:space:]]*)$base_build([[:space:]]|$)/\1$debug_build\2/" "$version_config"
widget_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$widget/Contents/Info.plist")"

/usr/bin/pluginkit -r "$widget" ||
  printf 'Could not remove the previous registration. Trying to register the new build.\n' >&2
/usr/bin/pluginkit -a "$widget"
/usr/bin/open "$app"
/usr/bin/pluginkit -m -A -D -vv -i "$widget_id"
