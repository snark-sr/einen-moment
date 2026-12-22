#!/bin/bash
# Maintainer only. The standalone toolchain lacks appintentsmetadataprocessor.
set -euo pipefail
cd "$(dirname "$0")/.."
build=DerivedData/MetadataBuild
xcodebuild -project EinenMoment.xcodeproj -scheme EinenMoment -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$build" CODE_SIGNING_ALLOWED=NO build
app="$build/Build/Products/Release/Einen Moment.app"
widget="$app/Contents/PlugIns/EinenMomentWidgets.appex"
for module in Einen_Moment EinenMomentWidgets; do
  bundle="$app"
  if [[ $module == EinenMomentWidgets ]]; then bundle="$widget"; fi
  mkdir -p "Packaging/$module"
  cp "$bundle/Contents/Resources/Metadata.appintents/"{extract.actionsdata,version.json} "Packaging/$module/"
done
shasum -a 256 EinenMomentWidgets/EinenMomentIntents.swift > Packaging/intents.sha256
