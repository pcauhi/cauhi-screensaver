# Cauhi screen saver

A macOS screen saver with the binary background from [cauhi.com](https://cauhi.com):
ones and zeros light up as "worms" crawl a grid like circuit traces, then fade
out behind them. It follows your Mac's Light and Dark appearance.

![The screen saver fading from Light to Dark](docs/media/light-to-dark.gif)

| Light | Dark |
| --- | --- |
| ![Light look](docs/media/light.png) | ![Dark look](docs/media/dark.png) |

[Video of the switch (MP4)](docs/media/light-to-dark.mp4)

Current version: 1.2.1.

## Requirements

- macOS 14 (Sonoma) or later
- A Mac with Apple silicon (M1 or newer). Intel Macs are not supported.

## Install

1. Download [Cauhi-screensaver.zip](https://github.com/pcauhi/cauhi-screensaver/releases/latest/download/Cauhi-screensaver.zip).
2. Unzip it.
3. Double-click `Cauhi.saver` and let System Settings install it.
4. Open **System Settings > Screen Saver** and choose **Cauhi** (under **Other**).

The download is signed with a Developer ID (NUNO LABS PTY LTD) and notarized by
Apple.

## Options

Click **Options** next to the screen saver in System Settings.

| Option | Choices |
| --- | --- |
| Look | Automatic (follows Light / Dark, the default); Night; Night, softer; Light |
| Speed | Slower (0.6x), As on the site (1x), Faster (1.5x) |

## Uninstall

Choose another screen saver, then remove the file:

```sh
rm -rf ~/Library/Screen\ Savers/Cauhi.saver
```

If you installed it for all users, it is in `/Library/Screen Savers` instead.

## Troubleshooting

**You still see an old version after updating.** Check that there is only one
copy: look in both `~/Library/Screen Savers` and `/Library/Screen Savers`. Then
run `killall legacyScreenSaver` so macOS loads the new one.

**The screen stays empty.** The saver's log says why:

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "com.cauhi.screensaver"' --style compact
```

## How it works

- `CauhiSaverView` is a `ScreenSaverView` backed by a `CAMetalLayer`. macOS
  creates one per display, so every screen runs its own field.
- Each frame the CPU advances the field (`Shared/DigitField.swift`) and writes
  4 bytes per cell into a buffer. The GPU draws one full-screen triangle: the
  background, the glow, and the digit for the cell under each pixel.
- The two digits are drawn once into a small texture from JetBrains Mono.
- It draws at up to 60 fps at the screen's full resolution, and stops drawing
  when macOS says the screen saver is ending.
- The Metal shader ships as source and is compiled at start, so building does
  not need Xcode's optional Metal toolchain.
- In Automatic it reads the system appearance itself, listens for changes and
  checks every 2 seconds, then fades between the looks over 1.2 s.
- It makes no network connections.

## Build from source

You need an Apple silicon Mac and Xcode. No developer account or signing
certificate is needed: the project signs locally ("Sign to Run Locally").

```sh
git clone https://github.com/pcauhi/cauhi-screensaver.git
cd cauhi-screensaver
xcodebuild -project CauhiScreenSaver.xcodeproj -scheme Cauhi -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Cauhi.saver   # installs it
```

`project.yml` is the source of the Xcode project. After editing it, run
`xcodegen generate` ([XcodeGen](https://github.com/yonaskolb/XcodeGen)).

### Preview without installing

The `CauhiSaverPreview` scheme builds an app that runs the same view in a window
or renders it offscreen:

```sh
xcodebuild -project CauhiScreenSaver.xcodeproj -scheme CauhiSaverPreview -configuration Release -derivedDataPath build build
P=build/Build/Products/Release/CauhiSaverPreview.app/Contents/MacOS/CauhiSaverPreview
$P --fullscreen                                           # watch it
CAUHI_LOOK=2 $P --fullscreen                              # force a look (0 night, 1 softer, 2 light, 3 automatic)
CAUHI_APPEARANCE=light $P --export frames --seconds 2     # PNG frames, as if the Mac were in Light mode
$P --export frames --seconds 4 --switch-at 1              # flip Light / Dark at 1 s to see the fade
$P --options-png options.png                              # picture of the Options sheet
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Security reports: [SECURITY.md](SECURITY.md).

## Licence

The code is under the [MIT licence](LICENSE). The Cauhi name and logo and the
bundled JetBrains Mono font are not covered by it: see [NOTICE.md](NOTICE.md).
