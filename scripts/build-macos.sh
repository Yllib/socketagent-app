#!/bin/sh
# Builds the macOS desktop app and wraps it in a DMG. Run on a Mac with
# Flutter, Xcode and CocoaPods. The app is ad-hoc signed, not notarized:
# the first launch needs right-click > Open (see docs/macos-desktop.md).
set -eu
cd "$(dirname "$0")/.."

flutter pub get
flutter build macos --release --dart-define=SOCKETAGENT_DISTRIBUTION=macos

app=build/macos/Build/Products/Release/SocketAgent.app
version=$(sed -n 's/^version: \([^+]*\).*/\1/p' pubspec.yaml)
out=build/macos/SocketAgent-$version-macos.dmg

stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
rm -f "$out"
hdiutil create -volname "SocketAgent" -srcfolder "$stage" -ov -format UDZO "$out"
rm -rf "$stage"
shasum -a 256 "$out"
