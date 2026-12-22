<img src="EinenMoment/Assets.xcassets/AppIcon.appiconset/icon-128.png" width="80" alt="">

# Einen Moment

Switch your Mac’s default audio input and output from the menu bar, desktop widgets, or global Fn shortcuts. Pin a device to keep it selected when another app changes the default.

Einen Moment runs on **Apple silicon Macs with macOS 15 or later**. Building it requires Swift 6 and the macOS 15 SDK or newer.

## Quick start

From the repository root, build and launch with Apple’s standalone Command Line Tools. If needed, install them with `xcode-select --install`.

```sh
./scripts/build-clt.sh
open "DerivedData/CLT/Einen Moment.app"
```

With full Xcode, open [EinenMoment.xcodeproj](EinenMoment.xcodeproj), select **EinenMoment → My Mac**, and press **⌘R**.

Click the speaker in the menu bar, choose **Output** or **Input**, then click a device. A circle behind its icon marks the current default. Turn on **Open at Login** to launch the app when you sign in.

Both builds support device switching from widgets. To share pins and hotkeys with widgets, follow the [Xcode signing steps](#enable-hotkeys-and-pins-in-widgets).

## Install with Homebrew

The Homebrew cask builds Einen Moment locally with Apple’s standalone Command Line Tools and installs it in `/Applications` so macOS can discover the desktop widgets. Use a current version of Homebrew.

If you installed the old formula, quit Einen Moment and run `brew uninstall --formula einen-moment` first. The formula and cask both provide the `einen-moment` command.

```sh
brew tap einen-moment/apps https://github.com/snark-sr/einen-moment.git
brew install --cask einen-moment/apps/einen-moment
einen-moment
```

If Homebrew requests trust, review [the cask](Casks/einen-moment.rb) and the [build script](scripts/build-clt.sh). Run `brew trust --cask einen-moment/apps/einen-moment` and retry the install if you trust the source.

The app and widget are signed ad hoc. The build needs no Apple account or full Xcode. Launch the app once before adding widgets. Gallery previews show sample devices and Fn labels. The installed Homebrew widgets can’t read your saved hotkeys or pins. To show those on the desktop, use the [signed Xcode build](#enable-hotkeys-and-pins-in-widgets).

Quit the app before `brew upgrade --cask einen-moment`, then run `einen-moment` again. macOS may ask for Accessibility access again after an upgrade. To remove the app, run `brew uninstall --cask einen-moment`.

## Pins

Hover over a device or focus its controls with the keyboard, then click the pin. You can pin one output and one input. Click the filled pin to release it, or pin another device to replace it.

While the app is running, it restores a connected pin whenever the default changes. If a pinned device disconnects, you can switch freely until it reconnects. Disconnected devices with pins or hotkeys stay at the bottom of the menu so you can edit them.

## Fn shortcuts

On first launch, Einen Moment assigns the first five devices in each alphabetical list.

| Devices | Keys |
| --- | --- |
| Outputs | Fn+1 through Fn+5 |
| Inputs | Fn+6, Fn+7, Fn+8, Fn+9, Fn+0 |

Hover over a row or focus it with the keyboard. Click the keyboard icon or Fn label to choose a key or **Clear**. New devices leave your assignments unchanged. Upgrading from the old favorites system replaces favorites with the initial assignments and keeps pins.

Assign a key to several devices to cycle through them in assignment order, skipping disconnected devices. If the current device is outside the group, the first press selects the first connected member. A connected pin prevents switching away.

To use the keys while another app has focus, enable **Fn shortcuts**. Allow **Einen Moment** in **System Settings → Privacy & Security → Accessibility**, then click **Retry Shortcuts** if prompted. The app must be running. Assignments stay visible when shortcuts are off.

## Privacy

The app stores preferences on your Mac. When Fn shortcuts are enabled, it checks keyboard events for eligible Fn and number combinations. It does not record keystrokes, capture audio, or send device information over the network.

## Desktop widgets

After launching the app, Control-click the desktop and choose **Edit Widgets → Einen Moment**. Add **Audio Output**, **Audio Input**, or both in Small, Medium, or Large. Click a device to switch or use the refresh button to update the list. Both actions work after you quit the menu bar app.

Widgets show connected devices. A vertical bar marks the current default, which takes the last visible row if it would otherwise be hidden. With sharing enabled, hotkey groups appear in key order, followed by unassigned devices alphabetically. A connected pin appears alone with a pin icon.

### Enable hotkeys and pins in widgets

The default local build supports hotkeys and pins in the menu bar and device switching in widgets. To share hotkeys and pin status with widgets and prevent a widget from switching away from a connected pin, sign both targets with the same Apple Development identity. A free Xcode Personal Team can create an identity for local testing.

1. In **Xcode → Settings → Accounts**, sign in with your Apple Account. Select your team, open **Manage Certificates**, and create an **Apple Development** certificate.
2. Open that certificate in Keychain Access and copy the **Organizational Unit** from its subject. This is the Team ID.
3. Create `Signing.local.xcconfig` next to `Version.xcconfig` with these settings. The file is ignored by Git.

   ```xcconfig
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   CODE_SIGN_STYLE = Manual
   CODE_SIGN_IDENTITY = Apple Development
   FAVORITES_CODE_SIGN_ENTITLEMENTS = Favorites.entitlements
   ```

4. Build and run the app again. It publishes saved hotkeys and pins to the App Group. If an installed widget still uses an older build, follow the [widget refresh steps](AGENTS.md#refresh-desktop-widgets-after-a-debug-build).

## Maintaining the Homebrew build

To test a committed checkout locally, use `brew tap einen-moment/apps "file://$PWD"` from the repository root with no existing tap of that name. The cask builds the tap’s committed `main` branch. For each release, update the cask version to match `MARKETING_VERSION.CURRENT_PROJECT_VERSION` in `Version.xcconfig`. Publish the cask and sources together on `main`.

Xcode generates separate App Intents metadata for the app and extension. After editing `EinenMomentWidgets/EinenMomentIntents.swift` or changing the module names, run `./scripts/update-intent-metadata.sh` with full Xcode and commit the updated files in `Packaging/`. The standalone build verifies the intent source checksum before packaging.

For a desktop check, use a profile without another registered copy of the app. Add both widgets, switch devices and refresh with the app running and again after quitting it. Compare each selection with System Settings → Sound and restore the original devices.

## Contributing

Issues and pull requests are welcome. For bugs, include your macOS version, the steps to reproduce the issue, and whether it occurs in the menu bar, the widget, or both. See [AGENTS.md](AGENTS.md) for the project layout and verification steps.

## License

Einen Moment is available under the [MIT License](LICENSE).
