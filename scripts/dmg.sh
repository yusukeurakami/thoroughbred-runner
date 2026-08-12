#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
BUILD_DIR="${PROJECT_DIR}/build"
APP_DIR="${BUILD_DIR}/Horse Runner.app"
VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "${PROJECT_DIR}/Resources/Info.plist")"
DMG_PATH="${BUILD_DIR}/Horse Runner-${VERSION}-universal.dmg"
STAGING_DIR="$(/usr/bin/mktemp -d "${BUILD_DIR}/dmg-staging.XXXXXX")"

cleanup() {
    rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

"${SCRIPT_DIR}/build.sh"
/usr/bin/codesign --verify --deep --strict "${APP_DIR}"
/usr/bin/lipo "${APP_DIR}/Contents/MacOS/HorseRunner" -verify_arch arm64 x86_64

/usr/bin/ditto "${APP_DIR}" "${STAGING_DIR}/Horse Runner.app"
/bin/ln -s /Applications "${STAGING_DIR}/Applications"

/usr/bin/hdiutil create \
    -volname "Horse Runner" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

/usr/bin/hdiutil verify "${DMG_PATH}"

echo "Created ${DMG_PATH}"
