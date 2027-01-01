#!/bin/bash
set -euo pipefail
shopt -s nullglob

: "${NAMES:?component-tests: NAMES is unset}"

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

folders=()
while read -r name; do
    [ ! -f "$components_dir/$name/component.kdl" ] || folders+=("$components_dir/$name")
done < <(sort -u "$NAMES" "$NAMES".[0-9]*)
if [ "${#folders[@]}" -eq 0 ]; then
    echo "no local components in this leg"
    exit 0
fi
found="$(find "${folders[@]}" -name 'test_*.py' -type f -exec dirname {} \; | sort -u)"
while read -r dir; do
    [ -z "$dir" ] || python3 -m unittest discover -s "$dir" -v
done <<< "$found"
