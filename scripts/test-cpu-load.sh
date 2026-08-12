#!/bin/zsh
set -u
unsetopt bg_nice

duration="${1:-15}"
if [[ ! "${duration}" =~ '^[0-9]+$' ]] || (( duration < 1 || duration > 300 )); then
    echo "Usage: $0 [duration in seconds, 1-300]" >&2
    exit 2
fi

worker_pids=()

cleanup() {
    if (( ${#worker_pids[@]} > 0 )); then
        kill "${worker_pids[@]}" 2>/dev/null || true
        wait "${worker_pids[@]}" 2>/dev/null || true
        worker_pids=()
    fi
}

trap cleanup EXIT
trap 'exit 130' INT TERM

logical_cpus=$(/usr/bin/getconf _NPROCESSORS_ONLN 2>/dev/null || true)
if [[ ! "${logical_cpus}" =~ '^[0-9]+$' ]] || (( logical_cpus < 1 )); then
    logical_cpus=1
fi
echo "Loading ${logical_cpus} logical CPU cores for ${duration} seconds…"
echo "Press Control-C to stop early."

for ((index = 0; index < logical_cpus; index++)); do
    /usr/bin/yes >/dev/null &
    worker_pids+=($!)
done

/bin/sleep "${duration}"
echo "CPU test finished."
