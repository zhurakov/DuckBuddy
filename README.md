# DuckBuddy

Desktop pet for macOS — a rubber duck that waddles along the bottom of the screen and along the top edges of windows.

## Build

On a Mac:

    ./make_icns.sh    # once, if AppIcon.icns is missing
    ./build.sh
    ./make_dmg.sh     # optional installer image

The app is a menu-bar (LSUIElement) process named `DuckBuddy`, bundle id `com.zhurakov.duckbuddy`. It can run at the same time as RobotBuddy.

    ./DuckBuddy.app/Contents/MacOS/DuckBuddy --selftest

## Attribution

Ducky 3D model by Martin Woodward (octoprints), CC BY-NC 4.0, modified.

See `ATTRIBUTION.md` and `LICENSE`. Commercial use of the model is not allowed.
License: https://creativecommons.org/licenses/by-nc/4.0/
