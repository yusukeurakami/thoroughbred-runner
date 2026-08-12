#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
BUILD_DIR="${PROJECT_DIR}/build"
APP_DIR="${BUILD_DIR}/Horse Runner.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
MODULE_CACHE_DIR="${BUILD_DIR}/module-cache"
ARCH_BIN_DIR="${BUILD_DIR}/arch-binaries"
ARCHS=(arm64 x86_64)

rm -rf "${APP_DIR}" "${MODULE_CACHE_DIR}" "${ARCH_BIN_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${ARCH_BIN_DIR}"

for arch in "${ARCHS[@]}"; do
    mkdir -p "${MODULE_CACHE_DIR}/${arch}"

    /usr/bin/xcrun swiftc \
        -O \
        -target "${arch}-apple-macos13.0" \
        -module-cache-path "${MODULE_CACHE_DIR}/${arch}" \
        "${PROJECT_DIR}/Sources/HorseRunner/main.swift" \
        -o "${ARCH_BIN_DIR}/HorseRunner-${arch}" \
        -framework AppKit \
        -framework ApplicationServices \
        -framework Carbon \
        -framework IOKit \
        -framework ServiceManagement
done

/usr/bin/lipo -create \
    "${ARCH_BIN_DIR}/HorseRunner-arm64" \
    "${ARCH_BIN_DIR}/HorseRunner-x86_64" \
    -output "${MACOS_DIR}/HorseRunner"

/usr/bin/rsync \
    -a \
    --exclude='.DS_Store' \
    --exclude='._*' \
    "${PROJECT_DIR}/Assets/horses/" \
    "${RESOURCES_DIR}/horses/"
/usr/bin/ditto "${PROJECT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
/usr/bin/ditto "${PROJECT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

/usr/bin/codesign \
    --force \
    --deep \
    --sign - \
    --identifier com.openai.horserunner \
    "${APP_DIR}"

echo "Built universal app: ${APP_DIR}"
