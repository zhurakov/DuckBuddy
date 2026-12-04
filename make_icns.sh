#!/bin/bash
set -e
cd "$(dirname "$0")"
if [[ ! -d AppIcon.iconset ]]; then
  echo "AppIcon.iconset missing" >&2
  exit 1
fi
iconutil -c icns AppIcon.iconset -o AppIcon.icns
ls -lh AppIcon.icns
