#!/bin/bash
# Usage: hardening-set.sh <base image>
# Prints the compliance components and the HARDENING components with every component that they require.
set -euo pipefail

: "${HARDENING:?hardening-set: HARDENING is unset}"

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

read -ra named <<< "$HARDENING"
compliance="$(find "$components_dir/compliance" -mindepth 2 -name component.kdl -printf '%h\n' | sed "s|^$components_dir/||")"
mapfile -t names < <(printf '%s\n' "${named[@]}" "$compliance" | sort -u)
closure "$1" "${names[@]}"
