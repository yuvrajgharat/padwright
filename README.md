# Padwright

Turns the edges and corners of a Mac trackpad into sliders and shortcuts. Free and open source, for macOS 14 or later.

![The Padwright settings screen](docs/settings.png)

- Slide an edge for volume, brightness, clipboard history, app switching, tabs, window layouts and more
- Double-tap corners, tap with three or four fingers, or rest one finger and tap beside it
- Different gestures for each app and website
- Ignores palms, and pauses while you type
- Sets the volume and brightness of one external monitor directly, on Apple silicon
- No account, no analytics, and no network code

## Install

You need Xcode or Apple's free Command Line Tools (`xcode-select --install`).

Download or clone this repository, then run this in its folder:

```
bash make-installer.sh
```

Open `build/Padwright Installer.pkg`, then allow Padwright under System Settings > Privacy & Security > Accessibility.
The app is not signed with an Apple developer certificate. Updating asks for the permission again, because macOS ties it to the exact build.

## Try these first

| Gesture | Default action |
|---|---|
| Slide on the right edge | Volume |
| Slide on the left edge | Brightness |
| Slide on the top edge | Clipboard history, lift to paste |
| Slide on the bottom edge | Switch app, or tabs in browsers |
| Double tap top left, top right | Play or pause, mute |
| Tap with three fingers | Middle click |

Start right at the edge and move along it. Add a second finger, or hold Shift and Option, for fine control. A third finger cancels.
Window layouts, plain-text paste, four-finger taps and rest-and-tap are off until you choose them in Settings.

If macOS already uses a three-finger tap for Look Up, turn one of the two off.

## Permissions

- Accessibility: hold the pointer still, press keys and move windows. Padwright does not listen to the keyboard; it only asks macOS how long ago a key was pressed.
- Automation, asked once per browser: read the front tab's address for website profiles. Declining only turns those off.
- Newer macOS versions may also ask about reading the clipboard.

## Layout

- `Sources/Core`: gesture engine, settings, clipboard history. No Mac frameworks, covered by `Tests/main.swift`.
- `Sources/App`: trackpad reading, system controls, on-screen display, menu bar.
- `Resources/settings.html`: the settings screen.
- Settings are stored in `~/Library/Application Support/Padwright/config.json`. Clipboard history is never written to disk.

## Known limits

- Trackpad, brightness and keyboard light control use private Apple frameworks. A macOS update can break them.
- Video position presses the arrow keys, so it moves in the player's own steps.
- Website profiles work in Safari, Chrome, Edge, Brave and Arc, not Firefox.
- With one external monitor on Apple silicon, brightness and sound level are set in the monitor itself. With two or more, brightness is dimmed in software and monitor sound can't be adjusted.
- Shortcut keys assume a US key layout.

## Troubleshooting

`/Applications/Padwright.app/Contents/MacOS/Padwright --diagnose` prints what your Mac supports.

## License

[MIT](LICENSE)
