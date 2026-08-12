#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
APP_DIR="${PROJECT_DIR}/build/Horse Runner.app"
HORSES_DIR="${PROJECT_DIR}/Assets/horses"

horse_count=0
default_count=0

for horse_dir in "${HORSES_DIR}"/*; do
    [[ -d "${horse_dir}" ]] || continue
    horse_count=$((horse_count + 1))

    manifest="${horse_dir}/horse.json"
    if [[ ! -f "${manifest}" ]]; then
        echo "Expected ${manifest}." >&2
        exit 1
    fi

    /usr/bin/plutil -convert xml1 -o /dev/null "${manifest}"
    schema_version=$(/usr/bin/plutil -extract schemaVersion raw -o - "${manifest}")
    horse_id=$(/usr/bin/plutil -extract id raw -o - "${manifest}")
    display_name=$(/usr/bin/plutil -extract displayName raw -o - "${manifest}")
    folder_name="${horse_dir:t}"

    if [[ "${schema_version}" != "1" ]]; then
        echo "Expected schemaVersion 1 for ${folder_name}; found ${schema_version}." >&2
        exit 1
    fi
    if [[ "${horse_id}" != "${folder_name}" ]]; then
        echo "Horse id ${horse_id} must match folder name ${folder_name}." >&2
        exit 1
    fi
    if ! print -r -- "${horse_id}" | /usr/bin/grep -Eq '^[a-z0-9][a-z0-9-]*$'; then
        echo "Horse id ${horse_id} must use lowercase letters, numbers, or hyphens." >&2
        exit 1
    fi
    if [[ -z "${display_name//[[:space:]]/}" ]]; then
        echo "Horse ${horse_id} needs a displayName." >&2
        exit 1
    fi

    if /usr/bin/plutil -extract isDefault raw -o - "${manifest}" >/dev/null 2>&1; then
        is_default=$(/usr/bin/plutil -extract isDefault raw -o - "${manifest}")
        if [[ "${is_default}" == "true" ]]; then
            default_count=$((default_count + 1))
        fi
    fi

    for state in idle idle_left run run_left pet pet_left eat eat_left sleep sleep_left; do
        frame_dir="${horse_dir}/frames/${state}"
        if [[ ! -d "${frame_dir}" ]]; then
            echo "Expected frame directory ${frame_dir}." >&2
            exit 1
        fi
        frame_count=$(find "${frame_dir}" -type f -name '*.png' | wc -l | tr -d ' ')
        if [[ "${frame_count}" -lt 4 ]]; then
            echo "Expected at least 4 frames for ${horse_id}/${state}; found ${frame_count}." >&2
            exit 1
        fi
    done
done

if [[ "${horse_count}" -eq 0 ]]; then
    echo "Expected at least one horse in ${HORSES_DIR}." >&2
    exit 1
fi
if [[ "${default_count}" -gt 1 ]]; then
    echo "Only one horse can have isDefault set to true." >&2
    exit 1
fi

if [[ ! -f "${PROJECT_DIR}/Resources/AppIcon.icns" ]]; then
    echo "Expected Resources/AppIcon.icns." >&2
    exit 1
fi

/usr/bin/plutil -lint "${PROJECT_DIR}/Resources/Info.plist"
"${SCRIPT_DIR}/build.sh"
/usr/bin/codesign --verify --deep --strict "${APP_DIR}"
/usr/bin/plutil -lint "${APP_DIR}/Contents/Info.plist"

APP_BINARY="${APP_DIR}/Contents/MacOS/HorseRunner"
for arch in arm64 x86_64; do
    /usr/bin/lipo "${APP_BINARY}" -verify_arch "${arch}"
done

echo "Horse Runner checks passed."
