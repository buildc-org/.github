#!/bin/bash
set -euo pipefail

: "${HARDENING_BASE:?claims: HARDENING_BASE is unset}"

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

manifests="$(grep -rlE '^[[:space:]]*satisfies' --include=component.kdl "$components_dir" || [ "$?" = 1 ])"
claiming="$(sed "s|^$components_dir/||;s|/component\.kdl$||" <<< "$manifests" | sort)"
measured=""
[ -z "${HARDENING:-}" ] || measured="$("$tools/hardening-set.sh" "$HARDENING_BASE" | sort)"
stray="$(comm -23 <(printf '%s\n' "$claiming") <(printf '%s\n' "$measured"))"
for name in $claiming; do
    manifest="$components_dir/${name}/component.kdl"
    # The hardening leg scans a CentOS Stream image. A component is never measured if the CentOS Stream base provides none of its target names.
    if grep -q '^targets ' "$manifest" && ! grep -qE '^targets .*"(lineage/fedora|distro/centos)"' "$manifest"; then
        stray="${stray:+${stray}$'\n'}${name}"
    fi
done
if [ -n "$stray" ]; then
    sort -u <<< "$stray"
    echo "::error::the components listed above declare satisfies and the hardening leg does not measure them. Add each one to the hardening input or remove its satisfies claim."
    exit 1
fi
