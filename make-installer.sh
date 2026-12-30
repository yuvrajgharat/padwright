#!/bin/bash
# Checks and builds Padwright, then makes "build/Padwright Installer.pkg". Needs Xcode or its Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/root/Padwright.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -O -swift-version 5 Sources/Core/*.swift Tests/main.swift -o build/tests && ./build/tests
for a in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -O -target $a-apple-macos14.0 Sources/Core/*.swift Sources/App/*.swift -o build/Padwright-$a
done
lipo -create build/Padwright-arm64 build/Padwright-x86_64 -output "$APP/Contents/MacOS/Padwright"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/settings.html Resources/icon.icns "$APP/Contents/Resources/"
xattr -cr "$APP"
codesign --force --sign - "$APP"
chmod +x Installer/scripts/*
pkgbuild --root build/root --component-plist Installer/components.plist --scripts Installer/scripts \
  --identifier local.padwright.app --version 2.0 --install-location /Applications build/app.pkg
productbuild --distribution Installer/distribution.xml --resources Installer --package-path build "build/Padwright Installer.pkg"
echo "Made: $PWD/build/Padwright Installer.pkg"
