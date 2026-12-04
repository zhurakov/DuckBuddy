#!/bin/bash
# Pack DuckBuddy.app into a shareable .dmg (app + Applications symlink).
# Does not modify main.swift or other sources. Rebuilds only if the app
# is missing or its ad-hoc signature does not verify.
set -euo pipefail

cd "$(dirname "$0")"

APP="DuckBuddy.app"
DMG="DuckBuddy.dmg"
VOLNAME="DuckBuddy"
RW_DMG=""
STAGE=""
MOUNT=""
LAYOUT_OK=0

cleanup() {
  if [[ -n "${MOUNT}" && -d "${MOUNT}" ]]; then
    hdiutil detach "${MOUNT}" -quiet 2>/dev/null || hdiutil detach "${MOUNT}" -force -quiet 2>/dev/null || true
  fi
  if [[ -n "${RW_DMG}" && -f "${RW_DMG}" ]]; then
    rm -f "${RW_DMG}"
  fi
  if [[ -n "${STAGE}" && -d "${STAGE}" ]]; then
    rm -rf "${STAGE}"
  fi
}
trap cleanup EXIT

if [[ ! -d "${APP}" ]] || ! codesign --verify "${APP}" >/dev/null 2>&1; then
  echo "App missing or signature invalid — rebuilding with ./build.sh"
  ./build.sh
fi

echo "Verifying ad-hoc signature..."
codesign --verify --verbose "${APP}"
codesign -dv --verbose=2 "${APP}" 2>&1 | grep -E 'Signature=|Identifier=|Format=' || true

echo "Checking bundle for leftover files..."
JUNK=$(find "${APP}" \( -name '*.bak' -o -name '*.bak[0-9]*' -o -name '*~' -o -name '*.swp' -o -name '.DS_Store' -o -name '._*' -o -name '.git' -o -name 'testtools' \) -print || true)
if [[ -n "${JUNK}" ]]; then
  echo "Error: unexpected files inside ${APP}:" >&2
  echo "${JUNK}" >&2
  exit 1
fi
echo "Bundle looks clean."

STAGE="$(mktemp -d -t duckbuddy-dmg)"
# ditto preserves the code signature better than cp -R
ditto "${APP}" "${STAGE}/${APP}"
ln -s /Applications "${STAGE}/Applications"
cp -f ATTRIBUTION.md "${STAGE}/ATTRIBUTION.md"
cp -f LICENSE "${STAGE}/LICENSE"

if ! codesign --verify "${STAGE}/${APP}" >/dev/null 2>&1; then
  echo "Error: signature broke while copying the app into the staging folder." >&2
  exit 1
fi

if [[ -d "/Volumes/${VOLNAME}" ]]; then
  echo "Detaching leftover /Volumes/${VOLNAME}..."
  hdiutil detach "/Volumes/${VOLNAME}" -quiet 2>/dev/null || hdiutil detach "/Volumes/${VOLNAME}" -force -quiet 2>/dev/null || true
fi

RW_DMG="$(mktemp -t duckbuddy-rw).dmg"
echo "Creating read-write image..."
hdiutil create \
  -volname "${VOLNAME}" \
  -srcfolder "${STAGE}" \
  -ov \
  -format UDRW \
  -fs HFS+ \
  "${RW_DMG}" >/dev/null

ATTACH_OUT="$(hdiutil attach -readwrite -noverify -nobrowse "${RW_DMG}")"
MOUNT="$(printf '%s\n' "${ATTACH_OUT}" | sed -n 's/.*\(\/Volumes\/.*\)$/\1/p' | tail -1)"
if [[ -z "${MOUNT}" || ! -d "${MOUNT}" ]]; then
  echo "Error: could not mount the temporary image." >&2
  echo "${ATTACH_OUT}" >&2
  exit 1
fi

# Try a Finder icon layout (app on the left, Applications on the right).
# If Automation permission is missing or Finder hangs, skip and keep a plain dmg.
echo "Trying Finder window layout..."
set +e
osascript <<APPLESCRIPT &
tell application "Finder"
  tell disk "${VOLNAME}"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {360, 140, 960, 540}
    set theViewOptions to the icon view options of container window
    set arrangement of theViewOptions to not arranged
    set icon size of theViewOptions to 128
    set position of item "${APP}" of container window to {160, 200}
    set position of item "Applications" of container window to {440, 200}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
OSASCRIPT_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  if ! kill -0 "${OSASCRIPT_PID}" 2>/dev/null; then
    wait "${OSASCRIPT_PID}"
    if [[ $? -eq 0 ]]; then
      LAYOUT_OK=1
    fi
    break
  fi
  sleep 1
done
if kill -0 "${OSASCRIPT_PID}" 2>/dev/null; then
  echo "Finder layout timed out (likely needs Automation permission). Continuing without it."
  kill "${OSASCRIPT_PID}" 2>/dev/null || true
  wait "${OSASCRIPT_PID}" 2>/dev/null || true
fi
set -e

# Give Finder a moment to flush .DS_Store before detaching.
if [[ "${LAYOUT_OK}" -eq 1 ]]; then
  echo "Finder layout applied."
  sleep 2
  sync
else
  echo "Using a plain dmg without a custom window layout."
fi

# Volume icon = app icon. Set AFTER the Finder layout: Finder drops .VolumeIcon.icns/the flag while arranging.
if [[ -f AppIcon.icns ]]; then
  cp -f AppIcon.icns "${MOUNT}/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then SetFile -a C "${MOUNT}" || true
  else xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "${MOUNT}" || true; fi
fi

sync
hdiutil detach "${MOUNT}" -quiet || hdiutil detach "${MOUNT}" -force
MOUNT=""

echo "Compressing to ${DMG}..."
# Write to a temp file first so a failed convert cannot leave a half-written dmg.
OUT_TMP="$(mktemp -t duckbuddy-udzo).dmg"
hdiutil convert "${RW_DMG}" -format UDZO -imagekey zlib-level=9 -ov -o "${OUT_TMP}" >/dev/null
mv -f "${OUT_TMP}" "${DMG}"
rm -f "${RW_DMG}"
RW_DMG=""

echo "Created: $(pwd)/${DMG}"
ls -lh "${DMG}"
if [[ "${LAYOUT_OK}" -eq 1 ]]; then
  echo "Window layout: yes (DuckBuddy.app left, Applications right)"
echo "Also in the dmg: ATTRIBUTION.md and LICENSE"
else
  echo "Window layout: no"
fi
