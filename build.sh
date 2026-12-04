#!/bin/bash
set -e
cd "$(dirname "$0")"
if [[ ! -f AppIcon.icns ]]; then
  echo "Building AppIcon.icns with iconutil…"
  ./make_icns.sh
fi
rm -rf DuckBuddy.app
mkdir -p DuckBuddy.app/Contents/MacOS DuckBuddy.app/Contents/Resources/sounds
swiftc -O -swift-version 5 main.swift -o DuckBuddy.app/Contents/MacOS/DuckBuddy
cp Info.plist DuckBuddy.app/Contents/
cp duck-motion.png duck-anim.png DuckBuddy.app/Contents/Resources/
cp menubar-icons/iconD.png menubar-icons/iconD@2x.png DuckBuddy.app/Contents/Resources/
cp sounds/*.wav DuckBuddy.app/Contents/Resources/sounds/
cp AppIcon.icns DuckBuddy.app/Contents/Resources/
cp ATTRIBUTION.md LICENSE DuckBuddy.app/Contents/Resources/
codesign --force --sign - DuckBuddy.app
echo "Built: $(pwd)/DuckBuddy.app"
