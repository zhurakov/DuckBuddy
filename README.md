<p align="center">
  <img src="AppIcon.iconset/icon_128x128@2x.png" width="112" height="112" alt="DuckBuddy app icon">
</p>

<h1 align="center">DuckBuddy</h1>

<p align="center">A little rubber duck for your Mac desktop.</p>
<p align="center"><a href="https://github.com/zhurakov/DuckBuddy/releases/latest/download/DuckBuddy.dmg"><strong>Download for macOS</strong></a></p>
<p align="center">macOS 14 or later · Apple silicon and Intel</p>

<p align="center">
  <a href="https://github.com/zhurakov/DuckBuddy/releases/download/v1.0.0/DuckBuddy-demo.mp4"><img src="docs/demo.jpg" width="800" alt="DuckBuddy walking on a window edge"></a><br>
  <a href="https://github.com/zhurakov/DuckBuddy/releases/download/v1.0.0/DuckBuddy-demo.mp4">Watch the 13-second demo</a>
</p>

DuckBuddy is a native macOS desktop pet that waddles along your screen and the edges of your windows, hops between surfaces, and reacts to your mouse. It lives in the menu bar and stays out of your way.

## Features

- A duck that walks, jumps, peeks from the screen edges, and rests on window tops.
- Click to make it dance and quack, or pick it up, drag, and toss it with gravity and physics.
- Original sound effects for quacks, squeaks, and landings; mute or pause from the menu bar.
- No Screen Recording or Accessibility permissions; no network requests or analytics during normal operation.

## Installation

1. Download [DuckBuddy.dmg](https://github.com/zhurakov/DuckBuddy/releases/latest/download/DuckBuddy.dmg) and open it.
2. Drag DuckBuddy into Applications and open it.
3. Use the duck icon in the menu bar to pause, mute, view the license, or quit.

DuckBuddy is ad-hoc signed, not notarized. If Gatekeeper blocks a downloaded copy, verify that it came from this repository before using **System Settings → Privacy & Security → Open Anyway**.

## Build from source

Requires macOS 14 or later and the Xcode Command Line Tools.

```sh
git clone https://github.com/zhurakov/DuckBuddy.git
cd DuckBuddy
./build.sh
open DuckBuddy.app
```

The build is universal (Apple silicon and Intel). Test the built app's physics with:

```sh
DuckBuddy.app/Contents/MacOS/DuckBuddy --selftest
```

Optional diagnostic logging is enabled only with `--debug`.

## License and credits

DuckBuddy is a free, noncommercial project. The Ducky 3D model by Martin Woodward ([octoprints](https://github.com/martinwoodward/octoprints/tree/main/models/ducky)) is used and modified under [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/). Commercial use of the model and derived artwork is not permitted. DuckBuddy is not affiliated with GitHub.

See [ATTRIBUTION.md](ATTRIBUTION.md) and [LICENSE](LICENSE).
