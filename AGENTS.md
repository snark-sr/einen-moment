# Working on Einen Moment

## Project layout

- [EinenMoment/](EinenMoment/) contains the SwiftUI menu bar app, the Core Audio service, and the Fn shortcut handler. [AudioController.swift](EinenMoment/AudioController.swift) coordinates device changes, preferences, shortcuts, and widget reloads.
- [EinenMomentWidgets/](EinenMomentWidgets/) contains the WidgetKit extension and its App Intents. Xcode embeds the extension in the app.
- The app and widget use [AudioDevices.swift](EinenMoment/AudioDevices.swift) to enumerate and switch devices. Reuse that service for changes to audio switching. The two targets share the hotkey and pin model in [AudioFavorites.swift](EinenMoment/AudioFavorites.swift) and the widget intent definitions in [EinenMomentIntents.swift](EinenMomentWidgets/EinenMomentIntents.swift).

The project targets Apple silicon and macOS 15 or later. Check API availability against that deployment target when adding platform APIs.

## Build and check

Run from the repository root with Xcode selected as the active developer directory.

```sh
xcodebuild -project EinenMoment.xcodeproj -scheme EinenMoment \
  -configuration Debug -destination 'generic/platform=macOS' \
  -derivedDataPath DerivedData build
git diff --check
```

The app and its embedded widget build together. When adding Swift files, update both the Xcode targets and [scripts/build-clt.sh](scripts/build-clt.sh). Run `./scripts/build-clt.sh` to check the standalone build. For widget hotkeys and pins, build using the [local signing setup](README.md#enable-hotkeys-and-pins-in-widgets). Verify that the app and embedded extension have the same `com.apple.security.application-groups` value using `codesign -d --entitlements - --xml` on each bundle.

- Verify automatic assignments on a fresh install and upgrade in an isolated profile. Old favorites are replaced and pins survive. Clear all assignments, relaunch and connect another device to check that no keys are filled.
- Switch devices and compare the highlighted icon with **System Settings → Sound**. Check hover and keyboard focus, persistent labels and pins, and alphabetical menu order. Assign more than five devices by sharing keys.
- Disconnect a device with a key or pin. Check its disabled selection below connected devices, clear its key and verify other keys stay unchanged. Reconnect a pinned device and check that its lock resumes.
- Check both widgets at Small, Medium and Large sizes. Check that connected devices appear in hotkey groups followed by unassigned devices. The current device has a leading bar and takes the last row if otherwise hidden. A connected pin should appear alone with a leading pin icon, no bar, hotkey or overflow count. Disconnect it to restore the normal list, reconnect it to restore the single row, then unpin it to verify the hotkey returns. Check switching and refresh after quitting the menu bar app.
- Enable Fn shortcuts and grant Accessibility access. With another app focused, test both directions including **Fn+0**, rapid presses, wraparound, manual selection, disconnected members and pin locking. Check that plain digits and keys without eligible targets pass through. Restore the original audio devices after testing.

Keep personal signing teams, provisioning profiles, credentials, Xcode user state, and build products out of commits. The project's `Signing.local.xcconfig` and `DerivedData/` are ignored.

### Refresh desktop widgets after a Debug build

If the desktop still shows an old widget layout, quit Einen Moment and run `./scripts/refresh-debug-widgets.sh` in Terminal. It builds the Debug app in `DerivedData/`, re-registers the embedded extension for both widgets, opens the rebuilt app, and prints registered copies so you can check their paths. If an existing desktop widget still shows the old layout, remove it and add it again after the rebuilt app opens.

The app and widget share their version settings in [Version.xcconfig](Version.xcconfig). The refresh script builds both bundles with the next integer build number and saves it to `CURRENT_PROJECT_VERSION` after the build succeeds. Future Xcode builds use that number. Increment it before distributing a build if the release needs a new build number.
