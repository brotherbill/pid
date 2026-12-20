#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd -- "$script_dir/.." && pwd)"
log="$(mktemp)"
trap 'rm -f "$log"' EXIT

cd "$repo"

echo "Building PiD..."
dart app/tool/build.dart linux release 2>&1 | tee "$log"

app="$(sed -n 's/^Build workspace: //p' "$log" | tail -n 1)"
exe="$(sed -n 's/^Expected executable: //p' "$log" | tail -n 1)"

if [[ -z "$app" || ! -d "$app" ]]; then
    echo "ERROR: Build workspace path is missing or invalid: $app" >&2
    exit 1
fi
if [[ -z "$exe" || ! -f "$exe" || ! -x "$exe" ]]; then
    echo "ERROR: Build executable path is missing or invalid: $exe" >&2
    exit 1
fi

target="$(cd -- "$app/.." && pwd)"
for dir in chapter dev; do
    source="$repo/$dir"
    destination="$target/$dir"
    if [[ ! -d "$source" ]]; then
        echo "ERROR: Missing repository directory: $source" >&2
        exit 1
    fi
    if [[ -e "$destination" || -L "$destination" ]]; then
        continue
    fi
    ln -s "$(realpath --relative-to="$target" "$source")" "$destination"
done

echo "Launching PiD: $exe"
cd "$app"
exec "$exe"
