# macOS desktop preview

The macOS app is the same Flutter client as the Windows desktop app, with
the desktop layout (session sidebar, conversation pane, navigation rail).
It connects to SocketAgent servers on other computers. There is no
SocketAgent server for macOS, so it never looks for a local server.

## Build

On a Mac with Flutter, Xcode and CocoaPods:

```sh
sh scripts/build-macos.sh
```

That builds `build/macos/Build/Products/Release/SocketAgent.app` (Apple
silicon and Intel) and `build/macos/SocketAgent-<version>-macos.dmg`.
Every macOS build needs `--dart-define=SOCKETAGENT_DISTRIBUTION=macos`;
without it the app stops at startup with a StateError that says so.

Without a Mac, the `macOS desktop` GitHub Actions workflow builds the
same DMG on a GitHub Mac runner and keeps it as a workflow artifact. It
runs on pushes to `macos-desktop`, on pull requests that touch the app,
and by hand from the Actions tab. It never publishes a release.

## Install

Open the DMG and drag SocketAgent to Applications. The build is ad-hoc
signed, not notarized, so the first launch needs right-click (or
Control-click) > Open > Open. If macOS still refuses ("damaged"), run:

```sh
xattr -dr com.apple.quarantine /Applications/SocketAgent.app
```

## How it differs from Windows

- Native macOS title bar and window buttons; no custom title bar.
- The red close button hides the window, like the Windows tray. The app
  keeps its connections and notifications. Click the Dock icon to bring it
  back; Cmd+Q quits.
- No local server discovery, no "start with Windows", no automatic updates.
- Not sandboxed (direct download, not the Mac App Store). The app asks for
  microphone, camera, speech recognition and local network access the
  first time it needs each.
- Credentials are kept in the login keychain. Ad-hoc signing has no
  keychain access group, so the data-protection keychain is not used.
- Rendering uses Skia, not Impeller (`FLTEnableImpeller` is false in
  `macos/Runner/Info.plist`). Impeller garbled text and left QR codes
  blank on an Intel Mac (UHD 630 / Radeon Pro 5500M).
- The app declares `com.apple.security.files.user-selected.read-write`
  although it is not sandboxed: file_picker refuses to show a dialog
  without it, which broke Open QR image and every other file picker.
- Push notifications are off; completion notifications work while the app
  is running.

## Future work

- Developer ID signing and notarization, so the first launch needs no
  right-click.
- Automatic updates (for example Sparkle).
- Menu bar icon.
